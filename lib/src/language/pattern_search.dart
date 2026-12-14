import 'package:isar_community/isar.dart';
import 'package:kana_kit/kana_kit.dart';
import 'package:shiroikumanojisho/dictionary.dart';

/// The spellings a pattern [query] is searched in. A literal or wildcard
/// query in rōmaji is read as kana, and kana is searched as hiragana and
/// as katakana: readings are stored in hiragana, loanword headwords in
/// katakana. A regular expression is taken as written.
List<String> patternQuerySpellings(DictionarySearchMode mode, String query) {
  if (mode == DictionarySearchMode.regex ||
      mode == DictionarySearchMode.kanjiSet) {
    return [query];
  }
  const kanaKit = KanaKit();
  // The signs of a pattern are not letters of the query.
  final signs = RegExp(r'[*?#@＊？＃＠※]');
  final String letters = query.replaceAll(signs, '');
  if (letters.isEmpty) return [query];

  String convert(String Function(String) kana) => query.splitMapJoin(
    signs,
    onMatch: (m) => m[0]!,
    onNonMatch: (text) => text.isEmpty ? text : kana(text),
  );

  if (RegExp(r'^[A-Za-z\-]+$').hasMatch(letters)) {
    final String hiragana = convert((s) => kanaKit.toHiragana(s.toLowerCase()));
    if (kanaKit.isKana(hiragana.replaceAll(signs, ''))) {
      return {
        hiragana,
        convert((s) => kanaKit.toKatakana(s.toLowerCase())),
      }.toList();
    }
    return [query];
  }
  if (kanaKit.isKana(letters)) {
    return {
      query,
      convert(kanaKit.toHiragana),
      convert(kanaKit.toKatakana),
    }.toList();
  }
  return [query];
}

/// Search headwords and readings by pattern: the strings of [index] that
/// match [query] under [mode] are fetched through the term and reading
/// indexes, restricted to [scope], grouped by headword and reading, and
/// ordered by frequency, then popularity, then length.
SearchResultData? runPatternSearch({
  required Isar database,
  required TermPatternIndex index,
  required DictionarySearchMode mode,
  required String query,
  required List<int> scope,
  required int maxGroups,
}) {
  // "然 ぜん": a part of the headword and, after a space, a part of its
  // reading — for a word of which one kanji and the sound are known.
  String termPart = query;
  String? readingPart;
  DictionarySearchMode termMode = mode;
  final split = splitKanjiAndReading(query);
  if (split != null &&
      mode != DictionarySearchMode.regex &&
      mode != DictionarySearchMode.kanjiSet) {
    termPart = split.$1;
    readingPart = split.$2;
    if (mode == DictionarySearchMode.auto &&
        !TermPatternIndex.hasWildcards(termPart)) {
      termMode = DictionarySearchMode.contains;
    }
  }

  final List<String> matches = index.find(
    termMode,
    patternQuerySpellings(termMode, termPart),
    limit: readingPart != null || mode == DictionarySearchMode.kanjiSet
        ? 6000
        : 1500,
  );
  if (matches.isEmpty) return null;

  // Enough entries to rank well; a short kana ending matches thousands
  // of readings with many homophones each.
  const int entryBudget = 6000;
  final scopeSet = scope.toSet();
  final groupEntries = <String, List<DictionaryEntry>>{};
  final seenIds = <int>{};
  int collected = 0;

  void take(Iterable<DictionaryEntry> entries) {
    for (final entry in entries) {
      if (!scopeSet.contains(entry.dictionaryId)) continue;
      if (readingPart != null && !entry.reading.contains(readingPart)) {
        continue;
      }
      if (!seenIds.add(entry.id!)) continue;
      groupEntries
          .putIfAbsent('${entry.term}\u0001${entry.reading}', () => [])
          .add(entry);
      collected++;
    }
  }

  for (final String match in matches) {
    if (collected >= entryBudget) break;
    take(database.dictionaryEntrys.where().termEqualTo(match).findAllSync());
    // A set of kanji and a part of the headword describe the headword;
    // a reading written the same way is not meant.
    if (readingPart == null && mode != DictionarySearchMode.kanjiSet) {
      take(
        database.dictionaryEntrys.where().readingEqualTo(match).findAllSync(),
      );
    }
  }
  if (groupEntries.isEmpty) return null;

  // One batched query for every headword's frequency rows.
  final terms = groupEntries.values.map((e) => e.first.term).toSet().toList();
  final best = <String, double>{};
  const int batch = 500;
  for (int start = 0; start < terms.length; start += batch) {
    final part = terms.sublist(start, (start + batch).clamp(0, terms.length));
    for (final DictionaryFrequency row
        in database.dictionaryFrequencys
            .where()
            .anyOf<String, String>(part, (q, term) => q.termEqualTo(term))
            .findAllSync()) {
      final exact = '${row.term}\u0001${row.reading}';
      final any = '${row.term}\u0001';
      for (final key in row.reading.isEmpty ? [any] : [exact]) {
        final previous = best[key];
        if (previous == null || row.value < previous) best[key] = row.value;
      }
    }
  }
  double frequency(String key) {
    final entry = groupEntries[key]!.first;
    final exact = best[key];
    final any = best['${entry.term}\u0001'];
    if (exact == null) return any ?? double.infinity;
    if (any == null) return exact;
    return exact < any ? exact : any;
  }

  double popularity(String key) =>
      groupEntries[key]!.fold<double>(0, (sum, e) => sum + e.popularity);

  final Set<String> kanjiSet = mode == DictionarySearchMode.kanjiSet
      ? TermPatternIndex.kanjiOf(query).toSet()
      : const {};
  final setUses = <String, int>{};
  int setUse(String key) => setUses.putIfAbsent(
    key,
    () => TermPatternIndex.kanjiOf(
      groupEntries[key]!.first.term,
    ).where(kanjiSet.contains).length,
  );

  final frequencies = {
    for (final key in groupEntries.keys) key: frequency(key),
  };
  final popularities = {
    for (final key in groupEntries.keys) key: popularity(key),
  };
  final keys = groupEntries.keys.toList()
    ..sort((a, b) {
      if (mode == DictionarySearchMode.kanjiSet) {
        final byUse = setUse(b).compareTo(setUse(a));
        if (byUse != 0) return byUse;
      }
      final fa = frequencies[a]!;
      final fb = frequencies[b]!;
      if (fa != fb) return fa.compareTo(fb);
      final pa = popularities[a]!;
      final pb = popularities[b]!;
      if (pa != pb) return pb.compareTo(pa);
      final byLength = a.length.compareTo(b.length);
      return byLength != 0 ? byLength : a.compareTo(b);
    });

  final builder = SearchResultBuilder(searchTerm: query, maxGroups: maxGroups);
  for (final key in keys.take(maxGroups)) {
    builder.addEntries(groupEntries[key]!);
  }
  builder.recordMatchLength(query.length);
  return builder.buildFromOrderedGroups(database, builder.rawGroups());
}

/// A query of two parts — one with a kanji, then a space, then kana or
/// rōmaji — as (part of the headword, part of the reading in hiragana);
/// null for any other query.
(String, String)? splitKanjiAndReading(String query) {
  final parts = query.trim().split(RegExp(r'[\s\u3000]+'));
  if (parts.length != 2) return null;
  if (TermPatternIndex.kanjiOf(parts[0]).isEmpty) return null;
  const kanaKit = KanaKit();
  String reading = parts[1];
  if (RegExp(r'^[A-Za-z\-]+$').hasMatch(reading)) {
    reading = kanaKit.toHiragana(reading.toLowerCase());
  }
  if (!kanaKit.isKana(reading)) return null;
  return (parts[0], kanaKit.toHiragana(reading));
}
