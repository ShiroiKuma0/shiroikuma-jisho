import 'dart:io';
import 'dart:isolate';

import 'package:intl/intl.dart' as intl;
import 'package:isar_community/isar.dart';
import 'package:path/path.dart' as path;
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';

/// How the dictionary page's query is matched against headwords and
/// readings.
enum DictionarySearchMode {
  /// The ordinary search: exact, deinflected and prefix matches; typed
  /// wildcards describe the whole word.
  auto,

  /// The query is the whole headword or reading, nothing derived.
  exact,

  /// The headword or reading begins with the query.
  prefix,

  /// The headword or reading ends with the query.
  suffix,

  /// The headword or reading contains the query.
  contains,

  /// The query is a regular expression found in the headword or reading.
  regex,

  /// The query is a set of kanji; headwords written with kanji of the
  /// set only, in any order, are found — those using most of it first.
  kanjiSet,
}

/// Every distinct headword and reading of the installed dictionaries, as
/// one newline-separated text the search worker scans.
///
/// A suffix, an infix or a regular expression cannot use the database's
/// term index, and a scan of its 9.7 million rows takes far too long.
/// The distinct strings are a small fraction of that, and one pass over
/// them in memory takes a fraction of a second. The matching strings are
/// then fetched through the ordinary term and reading indexes.
///
/// The text is derived data: a file beside the database, written by
/// [buildTermPatternIndexHelper] behind a progress dialog and rebuilt
/// when the set of dictionaries changes. It is not part of the export.
/// For a worker isolate: the headwords and readings containing a term,
/// shortest first. [arguments] are the database directory, the term and
/// the most to return. Reads the list file in that isolate, so the
/// screen does not wait for it.
List<String> findTermsContaining((String, String, int) arguments) {
  final index = TermPatternIndex.load(arguments.$1);
  if (index == null) return const [];
  return index.find(DictionarySearchMode.contains, [
    arguments.$2,
  ], limit: arguments.$3);
}

class TermPatternIndex {
  /// An index over [terms]; empty strings and strings with a line break
  /// are left out.
  TermPatternIndex.fromTerms(Iterable<String> terms) : _text = _join(terms);

  TermPatternIndex._(this._text);

  /// Every string between line breaks, with one before the first and one
  /// after the last, so that a whole string is found as `\nstring\n`.
  final String _text;

  static String _join(Iterable<String> terms) {
    final buffer = StringBuffer('\n');
    for (final term in terms) {
      if (term.isEmpty || term.contains('\n')) continue;
      buffer
        ..write(term)
        ..write('\n');
    }
    return buffer.toString();
  }

  /// The index file in the database directory [directory].
  static File fileIn(String directory) =>
      File(path.join(directory, 'term_pattern_index_v1.txt'));

  /// The file holding the signature the index was built for.
  static File signatureFileIn(String directory) =>
      File(path.join(directory, 'term_pattern_index_v1.sig'));

  /// What the index depends on: the installed [dictionaries].
  static String signatureOf(Iterable<Dictionary> dictionaries) {
    final parts = [for (final d in dictionaries) '${d.id}/${d.name}']..sort();
    return parts.join('\n');
  }

  /// Whether the index in [directory] was built for [signature].
  static bool isCurrent(String directory, String signature) {
    try {
      final sig = signatureFileIn(directory);
      return fileIn(directory).existsSync() &&
          sig.existsSync() &&
          sig.readAsStringSync() == signature;
    } catch (_) {
      return false;
    }
  }

  static TermPatternIndex? _cached;
  static DateTime? _cachedModified;
  static int? _cachedLength;

  /// The index of [directory], read once per isolate and again when the
  /// file has been rebuilt; null when there is none.
  static TermPatternIndex? load(String directory) {
    final file = fileIn(directory);
    final FileStat stat;
    try {
      stat = file.statSync();
    } catch (_) {
      return null;
    }
    if (stat.type == FileSystemEntityType.notFound) return null;
    if (_cached != null &&
        _cachedModified == stat.modified &&
        _cachedLength == stat.size) {
      return _cached;
    }
    try {
      _cached = TermPatternIndex._(file.readAsStringSync());
      _cachedModified = stat.modified;
      _cachedLength = stat.size;
      return _cached;
    } catch (_) {
      return null;
    }
  }

  /// The sign for one kanji in a wildcard pattern.
  static const String anyKanjiSign = '#';

  /// The sign for one kana in a wildcard pattern.
  static const String anyKanaSign = '@';

  static const String _kanjiClass = r'[㐀-䶿一-鿿豈-﫿々〆]';
  static const String _kanaClass = r'[ぁ-ゖゝ-ゟァ-ヿ]';

  static final RegExp _wildcards = RegExp(r'[*?#@＊？＃＠※]');

  /// Whether [query] carries a wildcard or a character-class sign.
  static bool hasWildcards(String query) => _wildcards.hasMatch(query);

  static final RegExp _regexSpecial = RegExp(r'[.*+?^${}()|[\]\\/]');

  /// The body of the regular expression a wildcard [pattern] stands for:
  /// `*` any run of characters, `?` one character, `#` one kanji, `@` one
  /// kana; the full-width forms and ※ count the same.
  static String wildcardBody(String pattern) {
    final buffer = StringBuffer();
    for (final rune in pattern.runes) {
      final char = String.fromCharCode(rune);
      switch (char) {
        case '*' || '＊' || '※':
          buffer.write(r'[^\n]*');
        case '?' || '？':
          buffer.write(r'[^\n]');
        case '#' || '＃':
          buffer.write(_kanjiClass);
        case '@' || '＠':
          buffer.write(_kanaClass);
        default:
          buffer.write(_regexSpecial.hasMatch(char) ? '\\$char' : char);
      }
    }
    return buffer.toString();
  }

  /// The expression for [query] under [mode], or null when a regex
  /// [query] is not a valid expression.
  static RegExp? compile(DictionarySearchMode mode, String query) {
    if (mode == DictionarySearchMode.regex) {
      final String source = _keepNegatedClassesInLine(query);
      try {
        return RegExp(source, multiLine: true, unicode: true);
      } on FormatException {
        try {
          return RegExp(source, multiLine: true);
        } on FormatException {
          return null;
        }
      }
    }
    if (mode == DictionarySearchMode.kanjiSet) {
      final String set = kanjiOf(query).map(_escapeInClass).join();
      if (set.isEmpty) return null;
      // At least one kanji of the set, and nothing but the set and kana.
      return RegExp(
        '^(?=[^\\n]*[$set])[$set\\u3041-\\u3096\\u30A1-\\u30FFー々]+\$',
        multiLine: true,
      );
    }
    final body = wildcardBody(query);
    return RegExp(switch (mode) {
      DictionarySearchMode.prefix => '^$body',
      DictionarySearchMode.suffix => '$body\$',
      DictionarySearchMode.contains => body,
      _ => '^$body\$',
    }, multiLine: true);
  }

  static final RegExp _kanji = RegExp(
    r'[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]',
  );

  /// The distinct kanji of [text], in order.
  static List<String> kanjiOf(String text) =>
      _kanji.allMatches(text).map((m) => m[0]!).toSet().toList();

  static String _escapeInClass(String char) =>
      const {'\\', ']', '^', '-'}.contains(char) ? '\\$char' : char;

  /// [expression] with every negated class `[^…]` also excluding the
  /// line break, so that it stays within one string of the list.
  static String _keepNegatedClassesInLine(String expression) {
    final buffer = StringBuffer();
    bool escaped = false;
    for (int i = 0; i < expression.length; i++) {
      final String char = expression[i];
      buffer.write(char);
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == '[' &&
          i + 1 < expression.length &&
          expression[i + 1] == '^') {
        buffer.write(r'^\n');
        i++;
      }
    }
    return buffer.toString();
  }

  /// No more matches than this are collected before the shortest are
  /// chosen; a pattern that matches everything stops here.
  static const int _collectLimit = 60000;

  /// The headwords and readings that match one of [queries] under
  /// [mode], shortest first, at most [limit].
  ///
  /// [queries] are spellings of one query (hiragana and katakana); in
  /// regex mode there is one.
  List<String> find(
    DictionarySearchMode mode,
    List<String> queries, {
    int limit = 1500,
  }) {
    final found = <String>{};
    for (final query in queries) {
      if (query.isEmpty) continue;
      if (mode != DictionarySearchMode.regex &&
          mode != DictionarySearchMode.kanjiSet &&
          !hasWildcards(query)) {
        _findLiteral(mode, query, found);
      } else {
        final expression = compile(mode, query);
        if (expression != null) _findExpression(expression, found);
      }
    }
    if (mode == DictionarySearchMode.kanjiSet) {
      // Those written with most of the set first, then the shortest.
      final set = queries.expand(kanjiOf).toSet();
      int used(String s) => kanjiOf(s).where(set.contains).length;
      final uses = {for (final s in found) s: used(s)};
      final ranked = found.toList()
        ..sort((a, b) {
          final byUse = uses[b]!.compareTo(uses[a]!);
          if (byUse != 0) return byUse;
          final byLength = a.length.compareTo(b.length);
          return byLength != 0 ? byLength : a.compareTo(b);
        });
      return ranked.length > limit ? ranked.sublist(0, limit) : ranked;
    }
    final list = found.toList()
      ..sort((a, b) {
        final byLength = a.length.compareTo(b.length);
        return byLength != 0 ? byLength : a.compareTo(b);
      });
    return list.length > limit ? list.sublist(0, limit) : list;
  }

  void _findLiteral(
    DictionarySearchMode mode,
    String query,
    Set<String> found,
  ) {
    final String needle = switch (mode) {
      DictionarySearchMode.prefix => '\n$query',
      DictionarySearchMode.suffix => '$query\n',
      DictionarySearchMode.contains => query,
      _ => '\n$query\n',
    };
    int from = 0;
    while (found.length < _collectLimit) {
      final int at = _text.indexOf(needle, from);
      if (at < 0) break;
      // A needle that begins with the line break sits one past it.
      final int inside = needle.startsWith('\n') ? at + 1 : at;
      final int start = _text.lastIndexOf('\n', inside - 1) + 1;
      final int end = _text.indexOf('\n', inside);
      if (end < 0) break;
      if (end > start) found.add(_text.substring(start, end));
      // The closing line break opens the next string.
      from = end;
    }
  }

  void _findExpression(RegExp expression, Set<String> found) {
    int lastStart = -1;
    for (final match in expression.allMatches(_text)) {
      if (found.length >= _collectLimit) break;
      if (match.end == match.start) continue;
      final int start = _text.lastIndexOf('\n', match.start) + 1;
      if (start == lastStart) continue;
      final int end = _text.indexOf('\n', match.start);
      if (end < 0) continue;
      if (match.end > end || match.start < start) {
        // The match ran over a line break (a class such as \W takes
        // one) and may have swallowed strings that match alone: try
        // each string it covered.
        int lineStart = start;
        while (lineStart < match.end && lineStart < _text.length) {
          final int lineEnd = _text.indexOf('\n', lineStart);
          if (lineEnd < 0) break;
          if (lineEnd > lineStart) {
            final String line = _text.substring(lineStart, lineEnd);
            if (expression.hasMatch(line)) found.add(line);
          }
          lineStart = lineEnd + 1;
        }
        continue;
      }
      lastStart = start;
      if (end > start) found.add(_text.substring(start, end));
    }
  }
}

/// Parameters for [buildTermPatternIndexHelper].
class TermPatternIndexParams extends IsolateParams {
  /// Build the index for the dictionaries that give [signature].
  TermPatternIndexParams({
    required this.signature,
    required this.progressLabel,
    required super.sendPort,
    required super.directoryPath,
  });

  /// See [TermPatternIndex.signatureOf].
  final String signature;

  /// The progress text; `{done}` and `{total}` are filled in.
  final String progressLabel;
}

/// Top-level helper invoked through `compute()`: write the pattern index
/// of every installed dictionary. Started from the dictionary page when a
/// pattern search needs it and run behind a progress dialog. Returns the
/// number of distinct strings.
Future<int> buildTermPatternIndexHelper(TermPatternIndexParams params) async {
  final Isar isar =
      Isar.getInstance() ??
      await Isar.open(
        globalSchemas,
        directory: params.directoryPath,
        maxSizeMiB: 8192,
      );

  final SendPort port = params.sendPort;
  final format = intl.NumberFormat.decimalPattern();
  final int total = isar.dictionaryEntrys.countSync();
  void report(int done) => port.send(
    params.progressLabel
        .replaceAll('{done}', format.format(done))
        .replaceAll('{total}', format.format(total)),
  );

  const int chunk = 100000;
  final seen = <String>{};
  int last = Isar.minId;
  int done = 0;
  report(0);
  while (true) {
    final List<int> ids = isar.dictionaryEntrys
        .where()
        .idGreaterThan(last)
        .limit(chunk)
        .idProperty()
        .findAllSync();
    if (ids.isEmpty) break;
    final int first = ids.first;
    last = ids.last;
    for (final String term
        in isar.dictionaryEntrys
            .where()
            .idBetween(first, last)
            .termProperty()
            .findAllSync()) {
      if (term.isNotEmpty && !term.contains('\n')) seen.add(term);
    }
    for (final String reading
        in isar.dictionaryEntrys
            .where()
            .idBetween(first, last)
            .readingProperty()
            .findAllSync()) {
      if (reading.isNotEmpty && !reading.contains('\n')) seen.add(reading);
    }
    done += ids.length;
    report(done);
  }

  final File file = TermPatternIndex.fileIn(params.directoryPath);
  final File temporary = File('${file.path}.tmp');
  final sink = temporary.openSync(mode: FileMode.write);
  try {
    final buffer = StringBuffer('\n');
    int buffered = 0;
    for (final String term in seen) {
      buffer
        ..write(term)
        ..write('\n');
      if (++buffered == 50000) {
        sink.writeStringSync(buffer.toString());
        buffer.clear();
        buffered = 0;
      }
    }
    sink.writeStringSync(buffer.toString());
  } finally {
    sink.closeSync();
  }
  temporary.renameSync(file.path);
  TermPatternIndex.signatureFileIn(
    params.directoryPath,
  ).writeAsStringSync(params.signature);
  return seen.length;
}
