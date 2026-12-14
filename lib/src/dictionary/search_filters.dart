import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/pages.dart' show partOfSpeechCodes;

/// A class of words the results can be narrowed to.
enum WordClass {
  /// Nouns, pronouns and their kin.
  noun,

  /// Verbs of every conjugation.
  verb,

  /// い-adjectives.
  iAdjective,

  /// な-adjectives.
  naAdjective,

  /// Adverbs.
  adverb,

  /// Expressions and phrases.
  expression,

  /// Particles, conjunctions, interjections and the other small words.
  other,
}

/// The order of filtered results.
enum SearchSort {
  /// As the search ranked them.
  relevance,

  /// Most frequent first.
  frequency,

  /// Shortest headword first.
  length,
}

/// What the results of a dictionary search are narrowed to, chosen in
/// the filter dialog of the dictionary page. Applied to the assembled
/// headings, so it works with every search mode.
class SearchFilters {
  /// Filters; with no argument nothing is filtered.
  const SearchFilters({
    this.commonOnly = false,
    this.classes = const <WordClass>{},
    this.pitch,
    this.dictionaryId,
    this.sort = SearchSort.relevance,
  });

  /// Only words a dictionary marks as common.
  final bool commonOnly;

  /// Only words of one of these classes; empty for any.
  final Set<WordClass> classes;

  /// Only words with this pitch accent — the mora after which the pitch
  /// drops, 0 for heiban; null for any.
  final int? pitch;

  /// Only words this dictionary has; null for any.
  final int? dictionaryId;

  /// The order of the results.
  final SearchSort sort;

  /// Whether anything is narrowed or reordered.
  bool get isActive =>
      commonOnly ||
      classes.isNotEmpty ||
      pitch != null ||
      dictionaryId != null ||
      sort != SearchSort.relevance;

  /// How many filters narrow the results.
  int get count =>
      (commonOnly ? 1 : 0) +
      (classes.isNotEmpty ? 1 : 0) +
      (pitch != null ? 1 : 0) +
      (dictionaryId != null ? 1 : 0) +
      (sort != SearchSort.relevance ? 1 : 0);

  /// Distinguishes cached results of different filters.
  String get key => [
    commonOnly ? 'c' : '',
    (classes.map((c) => c.index).toList()..sort()).join('.'),
    pitch ?? '',
    dictionaryId ?? '',
    sort.index,
  ].join('|');

  /// A copy with the given fields replaced.
  SearchFilters copyWith({
    bool? commonOnly,
    Set<WordClass>? classes,
    int? Function()? pitch,
    int? Function()? dictionaryId,
    SearchSort? sort,
  }) => SearchFilters(
    commonOnly: commonOnly ?? this.commonOnly,
    classes: classes ?? this.classes,
    pitch: pitch != null ? pitch() : this.pitch,
    dictionaryId: dictionaryId != null ? dictionaryId() : this.dictionaryId,
    sort: sort ?? this.sort,
  );

  /// Tags by which dictionaries mark a common word: JMdict's priority
  /// marks and the star Jitendex draws for them.
  static const Set<String> _commonTags = {
    '★',
    '⭐',
    'P',
    'common',
    'news',
    'ichi',
    'spec',
    'gai',
    'popular',
    'news1',
    'ichi1',
    'spec1',
    'gai1',
  };

  /// Whether a heading with the tags [tagNames] of categories
  /// [tagCategories] is marked common.
  static bool isCommon(
    Iterable<String> tagNames,
    Iterable<String> tagCategories,
  ) =>
      tagNames.any(_commonTags.contains) ||
      tagCategories.any((c) => c == 'popular' || c == 'frequent');

  /// The classes the part-of-speech [codes] stand for (JMdict's codes
  /// and Jitendex's labels).
  static Set<WordClass> classesOf(Iterable<String> codes) {
    final found = <WordClass>{};
    for (final raw in codes) {
      final code = raw.toLowerCase();
      if (code.isEmpty) continue;
      if (code == 'adj-i' || code == 'adj-ix' || code == 'i-adj') {
        found.add(WordClass.iAdjective);
      } else if (code == 'adj-na' || code == 'na-adj') {
        found.add(WordClass.naAdjective);
      } else if (code == 'n' ||
          code == 'noun' ||
          code == 'pn' ||
          code.startsWith('n-') ||
          code == 'adj-no' ||
          code == 'no-adj') {
        found.add(WordClass.noun);
      } else if (RegExp(r'^v(\d|s|k|z|t|i|n|r|u)').hasMatch(code) ||
          code == 'verb' ||
          code.endsWith('-verb')) {
        found.add(WordClass.verb);
      } else if (code == 'adv' || code == 'adv-to' || code == 'adverb') {
        found.add(WordClass.adverb);
      } else if (code == 'exp' || code == 'expression') {
        found.add(WordClass.expression);
      } else if (const {
        'prt',
        'conj',
        'int',
        'aux',
        'aux-v',
        'aux-adj',
        'cop',
        'ctr',
        'pref',
        'suf',
        'num',
        'unc',
        'adj-pn',
        'adj-t',
        'adj-f',
      }.contains(code)) {
        found.add(WordClass.other);
      }
    }
    return found;
  }

  /// Whether [heading] passes every filter.
  bool matches(DictionaryHeading heading) {
    if (dictionaryId != null &&
        !heading.entries.any((e) => e.dictionaryId == dictionaryId)) {
      return false;
    }
    if (pitch != null && !heading.pitches.any((p) => p.downstep == pitch)) {
      return false;
    }
    if (commonOnly) {
      final tags = [
        ...heading.tags,
        for (final e in heading.entries) ...e.tags,
      ];
      final raw = [
        for (final e in heading.entries) ...e.headingTagsRaw.split(' '),
        for (final e in heading.entries) ...e.entryTagsRaw.split(' '),
      ];
      if (!isCommon([
        ...tags.map((t) => t.name),
        ...raw,
      ], tags.map((t) => t.category))) {
        return false;
      }
    }
    if (classes.isNotEmpty &&
        classesOf(
          partOfSpeechCodes(heading.entries),
        ).intersection(classes).isEmpty) {
      return false;
    }
    return true;
  }

  /// [headings] narrowed and ordered, at most [limit].
  List<DictionaryHeading> apply(List<DictionaryHeading> headings, int limit) {
    final kept = headings.where(matches).toList();
    double frequencyOf(DictionaryHeading h) => h.frequencies.isEmpty
        ? double.infinity
        : h.frequencies.map((f) => f.value).reduce((a, b) => a < b ? a : b);
    switch (sort) {
      case SearchSort.relevance:
        break;
      case SearchSort.frequency:
        final rank = {for (final h in kept) h: frequencyOf(h)};
        final order = {for (int i = 0; i < kept.length; i++) kept[i]: i};
        kept.sort((a, b) {
          final byFrequency = rank[a]!.compareTo(rank[b]!);
          return byFrequency != 0
              ? byFrequency
              : order[a]!.compareTo(order[b]!);
        });
      case SearchSort.length:
        final order = {for (int i = 0; i < kept.length; i++) kept[i]: i};
        kept.sort((a, b) {
          final byLength = a.term.length.compareTo(b.term.length);
          return byLength != 0 ? byLength : order[a]!.compareTo(order[b]!);
        });
    }
    return kept.length > limit ? kept.sublist(0, limit) : kept;
  }
}
