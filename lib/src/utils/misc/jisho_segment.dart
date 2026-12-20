import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:isar_community/isar.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/src/language/implementations/japanese_transformer.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The `segment` method of the sister-app lookup door: cuts a Japanese
/// text into the words this app's dictionaries actually hold, so that
/// 自由作業盤 can give every piece of a compound (破綻懸念先 → 破綻 | 懸念 | 先)
/// its own furigana and its own tap.
///
/// The rules, agreed with 自由作業盤 and confirmed by 白い熊:
///
///  1. The caller's own phrases (`keep`) come first and absolutely: every
///     occurrence is placed before the dictionary is consulted — longest
///     keep term first, then left to right, never overlapping — and a
///     keep term also matches when it is inflected (気をつける in
///     気をつけて).
///  2. Only the gaps between them are cut by the dictionary: the longest
///     prefix that is a headword (or a reading, for kana), directly or
///     after deinflection, the same scan a tap in the reader makes. A
///     dictionary word never crosses into a keep occurrence.
///  3. Characters nothing matches are merged into one segment with
///     `source: none`.
///  4. With the item's whole reading given, each segment's reading is
///     chosen so that the pieces concatenate to it (先 = サキ, not セン).
///
/// Contract: `docs/sister-app-contract-jisho-lookup.md`, section 2c.
class JishoSegment {
  JishoSegment._();

  /// The version of the `segment` answer, reported by `describe`.
  static const int segmentVersion = 1;

  /// Longest prefix the dictionary scan tries, as the search does.
  static const int _maximumWord = 20;

  /// Characters an inflection may add beyond a keep term's own length
  /// (気をつける → 気をつけなかった).
  static const int _inflectionSlack = 8;

  /// Cut every item of [request]; the answer keeps request order.
  /// Throws [FormatException] for a request this contract cannot read.
  static Map<String, Object?> segment(AppModel appModel, String request) {
    final Object? decoded = jsonDecode(request);
    if (decoded is! Map) throw const FormatException('request is not an object');
    final language = decoded['language'] ?? 'ja';
    if (language != 'ja') {
      throw FormatException('language not supported: $language');
    }
    final items = decoded['items'];
    if (items is! List) throw const FormatException('items missing');
    if (items.length > JishoLookup.maximumItems) {
      throw FormatException(
          'too many items: ${items.length} > ${JishoLookup.maximumItems}');
    }
    if (appModel.languageForCode('ja') == null) {
      throw const FormatException('japanese not installed');
    }

    // Keep terms: a plain string, or {"term", "reading"} when the caller
    // knows how its phrase is read.
    final keep = <_Keep>[];
    final keepRaw = decoded['keep'];
    if (keepRaw is List) {
      for (final k in keepRaw) {
        final term = (k is Map ? '${k['term'] ?? ''}' : '${k ?? ''}').trim();
        final reading = k is Map ? '${k['reading'] ?? ''}'.trim() : '';
        if (term.isNotEmpty && !keep.any((e) => e.term == term)) {
          keep.add(_Keep(term, reading));
        }
      }
    }

    final segmenter = _Segmenter(_databaseEntries(appModel), keep);
    final answers = <Map<String, Object?>>[];
    for (final item in items) {
      final text = item is Map ? '${item['text'] ?? ''}'.trim() : '';
      final reading = item is Map ? '${item['reading'] ?? ''}'.trim() : '';
      answers.add({
        'text': text,
        'reading': reading,
        'segments': segmenter.cut(text, reading),
      });
    }
    return {
      'lookup_version': JishoLookup.contractVersion,
      'segment_version': segmentVersion,
      'version_name': appModel.packageInfo.version,
      'items': answers,
    };
  }

  /// Cut [items] (text, reading) against [entries] instead of the
  /// database — the same rules, for tests. [entries] gives the
  /// `(term, reading)` of every entry whose headword is the form asked
  /// (or whose reading is, when `byReading`), in dictionary order.
  @visibleForTesting
  static List<List<Map<String, Object?>>> cutWith(
    EntrySource entries,
    List<(String, String)> items, {
    List<Object> keep = const [],
  }) {
    final segmenter = _Segmenter(entries, [
      for (final k in keep)
        k is (String, String) ? _Keep(k.$1, k.$2) : _Keep('$k', ''),
    ]);
    return [for (final (t, r) in items) segmenter.cut(t, r)];
  }

  /// The database as an [EntrySource]: the dictionaries used for
  /// Japanese, in the user's order.
  static EntrySource _databaseEntries(AppModel appModel) {
    final ordered = [...appModel.dictionaries]
      ..sort((a, b) => a.order.compareTo(b.order));
    final order = <int, int>{};
    for (final d in ordered) {
      if (!d.hiddenLanguages.contains('ja') &&
          (d.primaryLanguage.isEmpty || d.primaryLanguage == 'ja')) {
        order[d.id] = order.length;
      }
    }
    final scope = order.keys.toList();
    final Isar db = appModel.database;
    return (form, byReading) {
      if (scope.isEmpty) return const [];
      final List<DictionaryEntry> found = byReading
          ? db.dictionaryEntrys
              .where()
              .readingEqualTo(form)
              .filter()
              .anyOf<int, int>(scope, (q, id) => q.dictionaryIdEqualTo(id))
              .limit(40)
              .findAllSync()
          : db.dictionaryEntrys
              .where()
              .termEqualTo(form)
              .filter()
              .anyOf<int, int>(scope, (q, id) => q.dictionaryIdEqualTo(id))
              .limit(40)
              .findAllSync();
      found.sort((a, b) => (order[a.dictionaryId] ?? 1 << 30)
          .compareTo(order[b.dictionaryId] ?? 1 << 30));
      return [for (final e in found) (e.term, e.reading)];
    };
  }
}

/// Entries `(term, reading)` whose headword — or reading, when
/// `byReading` — is `form`, in the user's dictionary order.
typedef EntrySource = List<(String, String)> Function(
    String form, bool byReading);

class _Keep {
  _Keep(this.term, this.reading);

  final String term;
  final String reading;
}

/// A dictionary word found at some position: the base form it was found
/// as, and its readings in the user's dictionary order.
class _Word {
  _Word(this.base, this.readings);

  final String base;
  final List<String> readings;
}

/// One piece of a cut text, before readings are chosen.
class _Piece {
  _Piece(this.surface, this.source, {this.word, this.keep, this.longer});

  final String surface;

  /// `keep`, `dictionary` or `none`.
  final String source;
  final _Word? word;
  final _Keep? keep;

  /// For a keep piece: the longer dictionary words its place overrode.
  final List<String>? longer;

  /// Candidate readings of [surface], best first; empty when unknown.
  List<String> candidates = const [];
}

class _Segmenter {
  _Segmenter(this._entries, this.keep) {
    for (final k in keep) {
      _keepByForm.putIfAbsent(_hiragana(k.term), () => k);
    }
    _keepLimit =
        keep.fold<int>(0, (m, k) => k.term.length > m ? k.term.length : m) +
            JishoSegment._inflectionSlack;
  }

  final EntrySource _entries;
  final List<_Keep> keep;
  final Map<String, _Keep> _keepByForm = {};
  late final int _keepLimit;

  /// Memo of [_word] per prefix, shared by every item of the batch.
  final Map<String, _Word?> _words = {};

  List<Map<String, Object?>> cut(String text, String reading) {
    if (text.isEmpty) return const [];
    final List<int> chars = text.runes.toList();
    String part(int from, int to) =>
        String.fromCharCodes(chars.sublist(from, to));

    // 1. Keep occurrences, absolute: longest keep term first, then left
    // to right, never overlapping.
    final occurrences = <(int, int, _Keep)>[]; // start, end, term
    if (keep.isNotEmpty) {
      for (int start = 0; start < chars.length; start++) {
        final int last = (start + _keepLimit).clamp(0, chars.length);
        for (int end = last; end > start; end--) {
          final _Keep? k = _keepFor(part(start, end));
          if (k != null) {
            occurrences.add((start, end, k));
            break;
          }
        }
      }
      occurrences.sort((a, b) {
        final byLength = b.$3.term.length.compareTo(a.$3.term.length);
        return byLength != 0 ? byLength : a.$1.compareTo(b.$1);
      });
    }
    final List<_Keep?> owner = List.filled(chars.length, null);
    final List<int> ownerEnd = List.filled(chars.length, -1);
    for (final (start, end, k) in occurrences) {
      bool free = true;
      for (int i = start; i < end; i++) {
        if (owner[i] != null) {
          free = false;
          break;
        }
      }
      if (!free) continue;
      for (int i = start; i < end; i++) {
        owner[i] = k;
      }
      ownerEnd[start] = end;
    }

    // 2. The gaps, by the dictionary; 3. misses merged.
    final pieces = <_Piece>[];
    int missStart = -1;
    void closeMiss(int at) {
      if (missStart >= 0) {
        pieces.add(_Piece(part(missStart, at), 'none'));
        missStart = -1;
      }
    }

    int pos = 0;
    while (pos < chars.length) {
      if (ownerEnd[pos] > pos) {
        closeMiss(pos);
        final int end = ownerEnd[pos];
        pieces.add(_Piece(
          part(pos, end),
          'keep',
          keep: owner[pos],
          longer: _longer(chars, pos, end),
        ));
        pos = end;
        continue;
      }
      // The gap runs to the next keep occurrence.
      int gapEnd = pos;
      while (gapEnd < chars.length && owner[gapEnd] == null) {
        gapEnd++;
      }
      final int last = (pos + JishoSegment._maximumWord).clamp(0, gapEnd);
      _Word? found;
      int foundEnd = pos;
      for (int end = last; end > pos; end--) {
        found = _word(part(pos, end));
        if (found != null) {
          foundEnd = end;
          break;
        }
      }
      if (found == null) {
        if (missStart < 0) missStart = pos;
        pos++;
        continue;
      }
      closeMiss(pos);
      pieces.add(_Piece(part(pos, foundEnd), 'dictionary', word: found));
      pos = foundEnd;
    }
    closeMiss(chars.length);

    // 4. Readings.
    for (final piece in pieces) {
      piece.candidates = _candidates(piece);
    }
    final List<String>? aligned = _align(pieces, reading);
    final bool katakana = _isKatakana(reading);
    return [
      for (int i = 0; i < pieces.length; i++)
        _answer(
          pieces[i],
          aligned?[i] ??
              _script(pieces[i].candidates.firstOrNull ?? '', katakana),
          katakana,
        ),
    ];
  }

  Map<String, Object?> _answer(_Piece piece, String reading, bool katakana) {
    final word = piece.word;
    final String base;
    final String baseReading;
    if (word != null) {
      base = word.base;
      baseReading = _script(word.readings.firstOrNull ?? '', katakana);
    } else if (piece.keep != null) {
      base = piece.keep!.term;
      final keepWord = _word(piece.keep!.term);
      baseReading = _script(
          piece.keep!.reading.isNotEmpty
              ? piece.keep!.reading
              : keepWord?.readings.firstOrNull ?? '',
          katakana);
    } else {
      base = piece.surface;
      baseReading = reading;
    }
    return {
      'surface': piece.surface,
      'base': base,
      'reading': reading,
      'base_reading': baseReading,
      'source': piece.source,
      'found': piece.source != 'none',
      if (piece.source == 'keep') 'longer': piece.longer ?? const <String>[],
    };
  }

  /// The keep term [surface] is, as written or inflected.
  _Keep? _keepFor(String surface) {
    final direct = _keepByForm[_hiragana(surface)];
    if (direct != null) return direct;
    for (final form in JapaneseTransformer.instance.dictionaryForms(surface)) {
      final k = _keepByForm[_hiragana(form)];
      if (k != null) return k;
    }
    return null;
  }

  /// Dictionary words starting at [start] that reach past [end], longest
  /// first, by their base form.
  List<String> _longer(List<int> chars, int start, int end) {
    final result = <String>[];
    final int last = (start + JishoSegment._maximumWord).clamp(0, chars.length);
    for (int e = last; e > end; e--) {
      final w = _word(String.fromCharCodes(chars.sublist(start, e)));
      if (w != null && !result.contains(w.base)) result.add(w.base);
    }
    return result;
  }

  /// The dictionary word [surface] is — as written, or deinflected — or
  /// null. Kana also matches a reading, as the search does.
  _Word? _word(String surface) {
    if (_words.containsKey(surface)) return _words[surface];
    _Word? found = _exact(surface, surface);
    if (found == null) {
      for (final form in JapaneseTransformer.instance.dictionaryForms(surface)) {
        found = _exact(form, surface);
        if (found != null) break;
      }
    }
    _words[surface] = found;
    return found;
  }

  /// Entries whose headword (or, for kana, reading) is [form]; null if
  /// none in a dictionary used for Japanese. [surface] is what the text
  /// holds, used for the reading of an inflected or kana form.
  _Word? _exact(String form, String surface) {
    final bool kana = _isKana(form);
    final String hira = _hiragana(form);
    final entries = [
      ..._entries(form, false),
      if (hira != form) ..._entries(hira, false),
      if (kana) ..._entries(hira, true),
    ];
    if (entries.isEmpty) return null;
    final readings = <String>[];
    for (final (_, reading) in entries) {
      // A kana form is read as written, whether it matched a headword or
      // a reading.
      final r = _hiragana(reading.isEmpty || kana ? form : reading);
      if (!readings.contains(r)) readings.add(r);
    }
    return _Word(form, readings);
  }

  /// Readings [piece]'s surface may have, best first, in hiragana.
  List<String> _candidates(_Piece piece) {
    final surface = piece.surface;
    if (_isKana(surface)) return [_hiragana(surface)];
    final out = <String>[];
    void add(String r) {
      if (r.isNotEmpty && !out.contains(r)) out.add(r);
    }

    List<String> forSurface(_Word w) =>
        [for (final r in w.readings) _surfaceReading(surface, w.base, r)];
    if (piece.word != null) forSurface(piece.word!).forEach(add);
    if (piece.keep != null) {
      final k = piece.keep!;
      if (k.reading.isNotEmpty) {
        add(_surfaceReading(surface, k.term, _hiragana(k.reading)));
      }
      final w = _word(surface);
      if (w != null) forSurface(w).forEach(add);
    }
    return out;
  }

  /// The reading of [surface], an inflection of [base] read [reading]:
  /// the base's kana tail swapped for the surface's.
  static String _surfaceReading(String surface, String base, String reading) {
    if (surface == base) return reading;
    int common = 0;
    while (common < surface.length &&
        common < base.length &&
        surface[common] == base[common]) {
      common++;
    }
    final baseTail = _hiragana(base.substring(common));
    final surfaceTail = surface.substring(common);
    if (!_isKana(surfaceTail) || !reading.endsWith(baseTail)) return reading;
    return reading.substring(0, reading.length - baseTail.length) +
        _hiragana(surfaceTail);
  }

  /// Readings for [pieces] that concatenate to [reading] — each a slice
  /// of [reading] as given — or null when there is none or no such
  /// split. A piece with no known reading takes whatever the others
  /// leave (one character or more).
  static List<String>? _align(List<_Piece> pieces, String reading) {
    if (reading.isEmpty || pieces.isEmpty) return null;
    final String target = _hiragana(reading);
    final List<int> lengths = List.filled(pieces.length, 0);
    final Set<(int, int)> dead = {};

    bool walk(int i, int at) {
      if (i == pieces.length) return at == target.length;
      if (dead.contains((i, at))) return false;
      final candidates = pieces[i].candidates;
      if (candidates.isEmpty) {
        for (int n = 1; at + n <= target.length; n++) {
          lengths[i] = n;
          if (walk(i + 1, at + n)) return true;
        }
      } else {
        for (final c in candidates) {
          if (target.startsWith(c, at)) {
            lengths[i] = c.length;
            if (walk(i + 1, at + c.length)) return true;
          }
        }
      }
      dead.add((i, at));
      return false;
    }

    if (!walk(0, 0)) return null;
    final out = <String>[];
    int at = 0;
    for (final n in lengths) {
      out.add(reading.substring(at, at + n));
      at += n;
    }
    return out;
  }

  /// [hiragana] in katakana when [katakana] — the script of the item's
  /// own reading.
  static String _script(String hiragana, bool katakana) => katakana
      ? String.fromCharCodes(hiragana.runes
          .map((c) => c >= 0x3041 && c <= 0x3096 ? c + 0x60 : c))
      : hiragana;

  static String _hiragana(String text) => String.fromCharCodes(
        text.runes.map((c) => c >= 0x30A1 && c <= 0x30F6 ? c - 0x60 : c),
      );

  static bool _isKana(String text) =>
      text.isNotEmpty &&
      text.runes.every((c) =>
          (c >= 0x3041 && c <= 0x309F) || (c >= 0x30A0 && c <= 0x30FF));

  static bool _isKatakana(String text) =>
      text.isNotEmpty &&
      text.runes.any((c) => c >= 0x30A1 && c <= 0x30FA) &&
      !text.runes.any((c) => c >= 0x3041 && c <= 0x3096);
}
