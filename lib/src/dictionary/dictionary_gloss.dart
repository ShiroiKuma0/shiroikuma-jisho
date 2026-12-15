import 'dart:convert';

import 'package:isar_community/isar.dart';
import 'package:shiroikumanojisho/dictionary.dart';

part 'dictionary_gloss.g.dart';

/// The English glosses of one [DictionaryEntry], indexed by word so a Latin
/// query can find Japanese headwords by meaning ("eat" → 食べる).
///
/// Definitions are stored compressed and as structured-content JSON, so they
/// cannot be searched in place. This collection is derived from them: it is
/// built once per dictionary used for Japanese: during its import (Yomitan
/// format), or by [buildGlossIndexHelper] when the user indexes an already
/// installed dictionary from its menu. It is not part of the export bundle.
/// A row with [entryId] == [markerEntryId] records that a dictionary is
/// fully indexed under [indexVersion]; only such dictionaries are searched.
@Collection()
class DictionaryGloss {
  /// Construct a row.
  DictionaryGloss({
    required this.entryId,
    required this.dictionaryId,
    required this.words,
    required this.glosses,
    this.id,
  });

  /// [entryId] of a dictionary's "indexed" marker row.
  static const int markerEntryId = -1;

  /// Bumped when extraction or normalisation changes, so existing indexes
  /// are rebuilt. Stored in the marker row's [glosses].
  static const String indexVersion = 'v2';

  /// Identifier for database purposes.
  Id? id;

  /// The [DictionaryEntry] these glosses belong to.
  @Index()
  final int entryId;

  /// The owning dictionary, for scoping searches and deleting.
  @Index()
  final int dictionaryId;

  /// Every distinct normalised word across [glosses]. Each element is
  /// indexed, so `wordsElementEqualTo` finds candidate entries.
  @Index(type: IndexType.value)
  final List<String> words;

  /// Normalised glosses as `<sense index>\t<text>`, in dictionary order.
  /// The sense index lets "first meaning" outrank "fifth meaning".
  final List<String> glosses;

  /// Most glosses kept per entry; long entries add noise, not matches.
  static const int maximumGlosses = 40;

  /// Words dropped at the start of a gloss or query: "to eat" and "eat"
  /// should match, as should "a dog" and "dog".
  static const Set<String> _leadingWords = {'to', 'a', 'an', 'the'};

  /// Lower-case [text], drop parenthesised and bracketed asides, keep only
  /// letters, digits and apostrophes, and strip a leading article or the
  /// infinitive "to".
  static String normalise(String text) {
    String s = text.toLowerCase();
    // Innermost first, until none are left: "dog (Canis (lupus)
    // familiaris)" must lose the whole aside, not leave "familiaris".
    final aside = RegExp(r'\([^()]*\)|\[[^\[\]]*\]|\{[^{}]*\}');
    String previous;
    do {
      previous = s;
      s = s.replaceAll(aside, ' ');
    } while (s != previous);
    s = s.replaceAll(RegExp(r"[^\p{L}\p{N}']+", unicode: true), ' ').trim();
    List<String> words = s.split(' ').where((w) => w.isNotEmpty).toList();
    while (words.length > 1 && _leadingWords.contains(words.first)) {
      words.removeAt(0);
    }
    return words.join(' ');
  }

  /// The words of an already [normalise]d string.
  static List<String> tokens(String normalised) =>
      normalised.split(' ').where((w) => w.isNotEmpty).toList();

  /// Whether [text] reads as a Latin-script gloss rather than Japanese,
  /// Chinese or Cyrillic: at least two Latin letters, no CJK or kana, and
  /// mostly Latin among its letters.
  static bool isLatinGloss(String text) {
    int latin = 0;
    int other = 0;
    for (final int c in text.runes) {
      if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
        latin++;
      } else if (c >= 0x2E80) {
        return false;
      } else if (c >= 0xC0 && c <= 0x24F) {
        latin++;
      } else if (c >= 0x370 && c < 0x2000) {
        other++;
      }
    }
    return latin >= 2 && latin >= other * 4;
  }

  /// Pull `(sense index, gloss)` pairs out of an entry's stored
  /// [definitions] (the decoded form of `compressedDefinitions`), where
  /// structured content is kept as a JSON string.
  static List<(int, String)> extractGlosses(List<String> definitions) {
    final collector = _GlossCollector();
    for (final String definition in definitions) {
      final String trimmed = definition.trimLeft();
      if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
        Object? node;
        try {
          node = jsonDecode(trimmed);
        } catch (_) {
          node = null;
        }
        if (node != null) {
          collector.structured(node);
          continue;
        }
      }
      collector.plain(definition);
    }
    return collector.out;
  }

  /// The beginning of an entry's stored [definitions] as one line of
  /// plain text, in whatever language they are written — for a list that
  /// shows a word with a hint of its meaning.
  static String firstText(List<String> definitions, {int length = 80}) {
    for (final String definition in definitions) {
      final String trimmed = definition.trimLeft();
      String text = definition;
      if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
        try {
          text = _flatten(jsonDecode(trimmed));
        } catch (_) {
          text = definition;
        }
      }
      text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isNotEmpty) {
        final runes = text.runes;
        return runes.length > length
            ? String.fromCharCodes(runes.take(length))
            : text;
      }
    }
    return '';
  }

  /// The same, straight from a Yomitan term-bank row's glossary array
  /// (strings, `{type: text}` and `{type: structured-content}` objects),
  /// so an import indexes without encoding and re-parsing.
  static List<(int, String)> extractGlossesFromYomichan(List<dynamic> raw) {
    final collector = _GlossCollector();
    for (final definition in raw) {
      if (definition is String) {
        collector.plain(definition);
      } else if (definition is Map) {
        switch (definition['type']) {
          case 'text':
            collector.plain('${definition['text'] ?? ''}');
          case 'structured-content':
            collector.structured(definition['content']);
          default:
            collector.sense++;
        }
      }
    }
    return collector.out;
  }

  static String _flatten(Object? node) {
    if (node is String) return node;
    if (node is List) return node.map(_flatten).join();
    if (node is Map) return _flatten(node['content']);
    return '';
  }

  /// Build the row for one entry from its stored [definitions], or null
  /// when it has no Latin glosses.
  static DictionaryGloss? forEntry({
    required int entryId,
    required int dictionaryId,
    required List<String> definitions,
  }) =>
      forGlosses(
        entryId: entryId,
        dictionaryId: dictionaryId,
        glosses: extractGlosses(definitions),
      );

  /// Build the row for one entry from extracted [glosses], or null when
  /// none of them is a Latin gloss.
  static DictionaryGloss? forGlosses({
    required int entryId,
    required int dictionaryId,
    required List<(int, String)> glosses,
  }) {
    final kept = <String>[];
    final words = <String>{};

    for (final (int sense, String text) in glosses) {
      if (kept.length >= maximumGlosses) break;
      if (!isLatinGloss(text)) continue;
      final normalised = normalise(text);
      if (normalised.isEmpty) continue;
      kept.add('$sense\t$normalised');
      words.addAll(tokens(normalised));
    }

    if (kept.isEmpty) return null;
    return DictionaryGloss(
      entryId: entryId,
      dictionaryId: dictionaryId,
      words: words.toList(),
      glosses: kept,
    );
  }

  /// The marker row recording that [dictionaryId] is indexed under the
  /// current [indexVersion].
  static DictionaryGloss marker(int dictionaryId) => DictionaryGloss(
        entryId: markerEntryId,
        dictionaryId: dictionaryId,
        words: const [],
        glosses: const [indexVersion],
      );

  /// Ids of the dictionaries indexed under the current [indexVersion].
  /// Rows of any other dictionary — partial, stale or from an older
  /// version — are never searched.
  static Set<int> indexedDictionaryIds(Isar isar) => isar.dictionaryGloss
      .where()
      .entryIdEqualTo(markerEntryId)
      .findAllSync()
      .where((m) => m.glosses.contains(indexVersion))
      .map((m) => m.dictionaryId)
      .toSet();

  /// Whether English search applies to [dictionary]: it exists only for
  /// Japanese, so only dictionaries used for Japanese are indexed.
  static bool isForJapanese(Dictionary dictionary) =>
      dictionary.primaryLanguage.isNotEmpty
          ? dictionary.primaryLanguage == 'ja'
          : !dictionary.hiddenLanguages.contains('ja');
}

/// Accumulates `(sense, gloss)` pairs across one entry's definitions.
class _GlossCollector {
  final List<(int, String)> out = [];
  int sense = 0;

  /// A plain-text definition: one sense, split on `;`, read only when it
  /// is wholly Latin script. Japanese–English dictionaries such as
  /// 新和英大辞典 write running text mixing Japanese and English: split on
  /// ";", a fragment like "dog" out of 狙う's "shadow; follow; tail; dog"
  /// became an exact match and outranked 犬.
  void plain(String definition) {
    if (DictionaryGloss.isLatinGloss(definition)) {
      for (final String part in definition.split(';')) {
        final text = part.trim();
        if (text.isNotEmpty) {
          out.add((sense, text));
        }
      }
    }
    sense++;
  }

  /// Structured content: only `data: {content: glossary}` lists are read,
  /// each `li` one gloss and each list one sense, so examples, notes and
  /// references never become matches.
  void structured(Object? node) {
    if (node is List) {
      for (final child in node) {
        structured(child);
      }
    } else if (node is Map) {
      final data = node['data'];
      if (data is Map && data['content'] == 'glossary') {
        final items = node['content'];
        for (final item in items is List ? items : [items]) {
          final text = DictionaryGloss._flatten(item).trim();
          if (text.isNotEmpty) {
            out.add((sense, text));
          }
        }
        sense++;
      } else {
        structured(node['content']);
      }
    }
  }
}

/// An English meaning query with its operators: plain words must all
/// occur, a quoted phrase must occur as written, a word ending in `*` is
/// the beginning of a word, and a word with `-` before it must not occur.
class GlossQuery {
  GlossQuery._({
    required this.words,
    required this.prefixes,
    required this.phrases,
    required this.excluded,
    required this.plainText,
  });

  /// Read [raw] as typed.
  factory GlossQuery.parse(String raw) {
    final words = <String>[];
    final prefixes = <String>[];
    final phrases = <String>[];
    final excluded = <String>[];
    final token = RegExp(
      "[\"“]([^\"”]+)[\"”]|((?<![\\p{L}\\p{N}'])-)?([\\p{L}\\p{N}']+)(\\*?)",
      unicode: true,
    );
    for (final m in token.allMatches(raw.toLowerCase())) {
      final String? phrase = m.group(1);
      if (phrase != null) {
        final String text = DictionaryGloss.tokens(
          DictionaryGloss.normalise(phrase),
        ).join(' ');
        if (text.isNotEmpty) phrases.add(text);
        continue;
      }
      final String word = m.group(3)!;
      if (m.group(2) == '-') {
        excluded.add(word);
      } else if (m.group(4) == '*') {
        prefixes.add(word);
      } else {
        words.add(word);
      }
    }
    final String plain = DictionaryGloss.normalise(words.join(' '));
    return GlossQuery._(
      words: DictionaryGloss.tokens(plain),
      prefixes: prefixes,
      phrases: phrases,
      excluded: excluded,
      plainText: plain,
    );
  }

  /// Words that must all occur.
  final List<String> words;

  /// Beginnings of words that must occur.
  final List<String> prefixes;

  /// Phrases that must occur as written.
  final List<String> phrases;

  /// Words that must not occur.
  final List<String> excluded;

  /// The plain words as one normalised text.
  final String plainText;

  /// Whether the query uses an operator at all.
  bool get hasOperators =>
      prefixes.isNotEmpty || phrases.isNotEmpty || excluded.isNotEmpty;

  /// Whether the query asks for anything.
  bool get isEmpty => words.isEmpty && prefixes.isEmpty && phrases.isEmpty;

  static final RegExp _operatorQuery = RegExp(
    "^[A-Za-z\"“”' \\-*]+\$",
  );
  static final RegExp _operator = RegExp('["“”*]|(^|\\s)-[A-Za-z]');

  /// Whether [query] is Latin text that uses a meaning operator.
  static bool looksLikeOperators(String query) =>
      _operatorQuery.hasMatch(query) && _operator.hasMatch(query);

  /// Every word the index must hold for a row to be a candidate.
  Iterable<String> get requiredWords sync* {
    yield* words;
    for (final phrase in phrases) {
      yield* DictionaryGloss.tokens(phrase);
    }
  }

  /// Whether the index words [rowWords] of an entry can match.
  bool admits(List<String> rowWords) {
    if (excluded.any(rowWords.contains)) return false;
    if (!requiredWords.every(rowWords.contains)) return false;
    for (final prefix in prefixes) {
      if (!rowWords.any((w) => w.startsWith(prefix))) return false;
    }
    return true;
  }

  /// Whether one normalised gloss [text] matches everything asked for.
  bool matchesGloss(String text) {
    final tokens = DictionaryGloss.tokens(text);
    if (!words.every(tokens.contains)) return false;
    for (final prefix in prefixes) {
      if (!tokens.any((w) => w.startsWith(prefix))) return false;
    }
    final String padded = ' ${tokens.join(' ')} ';
    for (final phrase in phrases) {
      if (!padded.contains(' $phrase ')) return false;
    }
    return true;
  }
}
