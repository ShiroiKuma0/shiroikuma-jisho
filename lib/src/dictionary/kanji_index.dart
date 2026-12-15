import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:isar_community/isar.dart';
import 'package:kana_kit/kana_kit.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';

/// What was typed into the finder's reading or meaning box, taken apart.
///
/// Text beginning with a slash is a regular expression (`/water|river/`;
/// the closing slash may be left out). Otherwise a meaning is plain words
/// — each the beginning of a word of the meaning — and quoted words or
/// phrases (`"sun"`, `"day off"`), which must stand there whole; a
/// reading is matched as it is.
class KanjiPattern {
  const KanjiPattern._({
    this.expression,
    this.words = const [],
    this.phrases = const [],
    this.plain = false,
  });

  /// Take a meaning box's [text] apart. Throws a [FormatException] for
  /// an expression that is not valid (yet).
  factory KanjiPattern.meaning(String text) {
    final expression = _expressionOf(text, caseSensitive: false);
    if (expression != null) return KanjiPattern._(expression: expression);
    if (text.trim().startsWith('/')) return none;

    final words = <String>[];
    final phrases = <List<String>>[];
    for (final m in _piece.allMatches(text.toLowerCase())) {
      final quoted = m.group(1) ?? m.group(2);
      if (quoted != null) {
        final phrase = quoted
            .split(RegExp('[^a-z0-9]+'))
            .where((w) => w.isNotEmpty)
            .toList();
        if (phrase.isNotEmpty) phrases.add(phrase);
      } else {
        // A quotation mark still open is not part of the word.
        final word = m.group(3)!.replaceAll(RegExp('["“”]'), '');
        if (word.isNotEmpty) words.add(word);
      }
    }
    return KanjiPattern._(words: words, phrases: phrases);
  }

  /// Take a reading box's [text] apart. Readings are compared in
  /// hiragana, so katakana in an expression is turned into hiragana.
  /// Throws a [FormatException] for an expression that is not valid
  /// (yet).
  factory KanjiPattern.reading(String text) {
    final trimmed = text.trim();
    if (!trimmed.startsWith('/')) {
      return trimmed.isEmpty ? none : const KanjiPattern._(plain: true);
    }
    final hiragana = String.fromCharCodes([
      for (final c in trimmed.runes) c >= 0x30A1 && c <= 0x30F6 ? c - 0x60 : c,
    ]);
    final expression = _expressionOf(hiragana, caseSensitive: true);
    return expression == null ? none : KanjiPattern._(expression: expression);
  }

  /// A pattern that asks for nothing.
  static const KanjiPattern none = KanjiPattern._();

  static final RegExp _piece = RegExp(r'"([^"]*)"|“([^”]*)”|(\S+)');

  /// The expression in [text], or null when it holds none.
  static RegExp? _expressionOf(String text, {required bool caseSensitive}) {
    final trimmed = text.trim();
    if (!trimmed.startsWith('/')) return null;
    var body = trimmed.substring(1);
    if (body.endsWith('/') && !body.endsWith(r'\/')) {
      body = body.substring(0, body.length - 1);
    }
    if (body.isEmpty) return null;
    return RegExp(body, caseSensitive: caseSensitive, unicode: true);
  }

  /// Whether [text] is an expression that cannot be read (yet).
  static bool isInvalid(String text, {required bool reading}) {
    try {
      reading ? KanjiPattern.reading(text) : KanjiPattern.meaning(text);
      return false;
    } on FormatException {
      return true;
    }
  }

  /// The regular expression, when one was typed.
  final RegExp? expression;

  /// Plain words of a meaning, lower case.
  final List<String> words;

  /// Quoted words and phrases of a meaning, each as its words.
  final List<List<String>> phrases;

  /// Whether this is a reading to compare as it is.
  final bool plain;

  /// Whether the pattern asks for nothing.
  bool get isEmpty =>
      expression == null && words.isEmpty && phrases.isEmpty && !plain;
}

/// What the kanji finder knows about one kanji: the searchable fields of
/// its [DictionaryKanji] row, parsed once.
class KanjiInfo {
  /// Create the record.
  KanjiInfo({
    required this.character,
    this.strokes,
    this.grade,
    this.jlpt,
    this.frequency,
    this.skip,
    this.onyomi = const [],
    this.kunyomi = const [],
    this.meanings = const [],
  });

  /// The kanji.
  final String character;

  /// Stroke count, where a kanji dictionary gives it.
  final int? strokes;

  /// School grade as KANJIDIC numbers it: 1–6 primary school, 8 the rest
  /// of the Jōyō kanji, 9 and 10 Jinmeiyō.
  final int? grade;

  /// JLPT level (the pre-2010 levels 1–4, as KANJIDIC has them).
  final int? jlpt;

  /// Newspaper frequency rank, 1 being the most frequent.
  final int? frequency;

  /// SKIP code, e.g. 1-2-4.
  final String? skip;

  /// On'yomi, in katakana.
  final List<String> onyomi;

  /// Kun'yomi, okurigana after a dot.
  final List<String> kunyomi;

  /// Meanings, in the dictionary's language.
  final List<String> meanings;

  /// The first reading to show in a table cell.
  String get mainReading => onyomi.isNotEmpty
      ? onyomi.first
      : (kunyomi.isNotEmpty ? kunyomi.first.replaceAll('.', '') : '');

  /// The first meaning to show in a table cell.
  String get mainMeaning => meanings.isNotEmpty ? meanings.first : '';
}

/// How the kanji table is cut into groups.
enum KanjiGrouping {
  /// By stroke count.
  strokes,

  /// By school grade.
  grade,

  /// By JLPT level.
  jlpt,

  /// By frequency rank, in bands of 500.
  frequency,
}

/// The filters of the kanji finder. All of them combine.
class KanjiFilter {
  /// Parts the kanji must contain, every one of them.
  final Set<String> radicals = {};

  /// Fewest strokes, inclusive.
  int? strokesMin;

  /// Most strokes, inclusive.
  int? strokesMax;

  /// Grades allowed (KANJIDIC numbering, 0 for none); empty allows all.
  final Set<int> grades = {};

  /// JLPT levels allowed (0 for none); empty allows all.
  final Set<int> jlpt = {};

  /// Frequency bands allowed ([KanjiIndex.bandOf], -1 for none); empty
  /// allows all.
  final Set<int> bands = {};

  /// A reading, in kana or rōmaji.
  String reading = '';

  /// A word of the meaning.
  String meaning = '';

  /// The beginning of a SKIP code.
  String skip = '';

  /// What was typed in the finder's search field; read as a reading, a
  /// meaning or a SKIP code by [KanjiQuery.kindOf].
  String query = '';

  /// Whether no filter is set.
  bool get isEmpty =>
      radicals.isEmpty &&
      strokesMin == null &&
      strokesMax == null &&
      grades.isEmpty &&
      jlpt.isEmpty &&
      bands.isEmpty &&
      reading.isEmpty &&
      meaning.isEmpty &&
      skip.isEmpty &&
      query.isEmpty;

  /// Remove every filter.
  void clear() {
    radicals.clear();
    strokesMin = null;
    strokesMax = null;
    grades.clear();
    jlpt.clear();
    bands.clear();
    reading = '';
    meaning = '';
    skip = '';
    query = '';
  }

  /// A copy, to be changed without changing this one.
  KanjiFilter copy() => KanjiFilter()
    ..radicals.addAll(radicals)
    ..strokesMin = strokesMin
    ..strokesMax = strokesMax
    ..grades.addAll(grades)
    ..jlpt.addAll(jlpt)
    ..bands.addAll(bands)
    ..reading = reading
    ..meaning = meaning
    ..skip = skip
    ..query = query;
}

/// What the finder's one search field takes typed text to be.
enum KanjiQueryKind {
  /// Kana: a reading.
  reading,

  /// Latin letters: words of the meaning.
  meaning,

  /// Digits with hyphens: the beginning of a SKIP code.
  skip,
}

/// How the finder's search field reads what is typed: text with kana is a
/// reading, a digit 1–4 with hyphens and digits (1-2-4) the beginning of a
/// SKIP code, anything else words of the meaning. Text between slashes is
/// a regular expression — of a reading when it holds kana, else of a
/// meaning. Rōmaji readings are typed in the Reading panel.
class KanjiQuery {
  KanjiQuery._();

  static final RegExp _skip = RegExp(r'^[1-4](-\d*){0,2}$');

  static bool _hasKana(String text) => text.runes.any(
    (c) => (c >= 0x3041 && c <= 0x309F) || (c >= 0x30A0 && c <= 0x30FF),
  );

  /// What [text] is taken to be; null when it is empty.
  static KanjiQueryKind? kindOf(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    if (_skip.hasMatch(trimmed)) return KanjiQueryKind.skip;
    return _hasKana(trimmed) ? KanjiQueryKind.reading : KanjiQueryKind.meaning;
  }

  /// Whether [text] is an expression that cannot be read (yet).
  static bool isInvalid(String text) {
    final kind = kindOf(text);
    if (kind == null || kind == KanjiQueryKind.skip) return false;
    return KanjiPattern.isInvalid(
      text,
      reading: kind == KanjiQueryKind.reading,
    );
  }
}

/// Every kanji of the installed kanji dictionaries with its searchable
/// fields, and EDRDG's radical table. Read once per set of dictionaries
/// and kept in memory: some ten thousand small records.
class KanjiIndex {
  KanjiIndex._(this.radicals, this.kanji, {required this.hasDictionary})
    : _byCharacter = {for (final k in kanji) k.character: k};

  /// radical -> (stroke count, kanji containing it), from RADKFILE.
  final Map<String, (int, Set<String>)> radicals;

  /// Every known kanji.
  final List<KanjiInfo> kanji;

  /// Whether a kanji dictionary with stats is installed and visible.
  final bool hasDictionary;

  final Map<String, KanjiInfo> _byCharacter;

  static const KanaKit _kana = KanaKit();

  static KanjiIndex? _cached;
  static String? _cachedKey;
  static Map<String, (int, Set<String>)>? _radicalTable;

  /// RADKFILE names some parts by a kanji that contains them, because
  /// its character set lacked the part itself. They are shown as the
  /// part; the table's own name stays the key.
  static const Map<String, String> _partGlyphs = {
    '化': '亻',
    '刈': '刂',
    '忙': '忄',
    '扎': '扌',
    '汁': '氵',
    '犯': '犭',
    '艾': '艹',
    '込': '辶',
    '礼': '礻',
    '初': '衤',
    '杰': '灬',
    '疔': '疒',
    '買': '罒',
    '老': '耂',
  };

  /// How the part [radical] of the radical table is shown.
  static String partGlyph(String radical) => _partGlyphs[radical] ?? radical;

  /// The record of [character], if known.
  KanjiInfo? operator [](String character) => _byCharacter[character];

  /// Parse EDRDG's radical table from the text of the bundled asset:
  /// radical -> [stroke count, the kanji containing it as one string].
  static Map<String, (int, Set<String>)> parseRadicals(String json) => {
    for (final e in (jsonDecode(json) as Map<String, dynamic>).entries)
      e.key: (
        (e.value[0] as num).toInt(),
        (e.value[1] as String).runes.map(String.fromCharCode).toSet(),
      ),
  };

  /// Read EDRDG's radical table from the bundled asset.
  static Future<Map<String, (int, Set<String>)>> loadRadicals() async =>
      _radicalTable ??= parseRadicals(
        await rootBundle.loadString(
          'assets/language/japanese/radicals/radkfile.json',
        ),
      );

  /// Build the index from the visible kanji dictionaries of [appModel].
  static Future<KanjiIndex> load(AppModel appModel) async {
    final dictionaries = [
      for (final d in appModel.dictionaries)
        if (!d.isHidden(appModel.dictionaryLanguage)) d,
    ]..sort((a, b) => a.order.compareTo(b.order));
    final key = dictionaries.map((d) => '${d.id}:${d.order}').join(',');
    if (_cached != null && _cachedKey == key) return _cached!;

    final radicals = await loadRadicals();
    final order = {
      for (var i = 0; i < dictionaries.length; i++) dictionaries[i].id: i,
    };
    final rows = await appModel.database.dictionaryKanjis.where().findAll();
    final index = build(
      radicals,
      rows.where((r) => order.containsKey(r.dictionaryId)).toList()..sort(
        (a, b) => order[a.dictionaryId]!.compareTo(order[b.dictionaryId]!),
      ),
    );
    _cached = index;
    _cachedKey = key;
    return index;
  }

  /// Build the index from [rows], the first row of a kanji winning. Kanji
  /// that only the radical table knows are added without stats, so the
  /// radicals work without a kanji dictionary.
  static KanjiIndex build(
    Map<String, (int, Set<String>)> radicals,
    List<DictionaryKanji> rows,
  ) {
    final byCharacter = <String, KanjiInfo>{};
    var hasStats = false;
    for (final row in rows) {
      if (byCharacter.containsKey(row.character)) continue;
      final strokes = int.tryParse(row.stat('strokes') ?? '');
      if (strokes != null) hasStats = true;
      byCharacter[row.character] = KanjiInfo(
        character: row.character,
        strokes: strokes,
        grade: int.tryParse(row.stat('grade') ?? ''),
        jlpt: int.tryParse(row.stat('jlpt') ?? ''),
        frequency: int.tryParse(row.stat('freq') ?? ''),
        skip: row.stat('skip'),
        onyomi: row.onyomi.where((r) => r.isNotEmpty).toList(),
        kunyomi: row.kunyomi.where((r) => r.isNotEmpty).toList(),
        meanings: row.meanings,
      );
    }
    for (final entry in radicals.values) {
      for (final k in entry.$2) {
        byCharacter.putIfAbsent(k, () => KanjiInfo(character: k));
      }
    }
    return KanjiIndex._(
      radicals,
      byCharacter.values.toList(),
      hasDictionary: hasStats,
    );
  }

  // The marks are removed first: the kana conversion would turn a dot
  // into 。.
  static String _foldReading(String reading) => _kana.toHiragana(
    reading.toLowerCase().replaceAll(RegExp(r'[.\-\s]'), ''),
  );

  static final RegExp _notWord = RegExp('[^a-z0-9]+');

  /// Kanji per frequency band.
  static const int bandSize = 500;

  /// The frequency band of [k]: 0 for ranks 1–500, 1 for 501–1000, …;
  /// -1 without a rank.
  static int bandOf(KanjiInfo k) =>
      k.frequency == null ? -1 : (k.frequency! - 1) ~/ bandSize;

  /// Whether [phrase] stands in [tokens], word for word and in order.
  static bool _contains(List<String> tokens, List<String> phrase) {
    for (var i = 0; i + phrase.length <= tokens.length; i++) {
      var same = true;
      for (var j = 0; j < phrase.length && same; j++) {
        same = tokens[i + j] == phrase[j];
      }
      if (same) return true;
    }
    return false;
  }

  /// The kanji passing [filter], most frequent first, then by code point.
  List<KanjiInfo> search(KanjiFilter filter) {
    Set<String>? withRadicals;
    for (final r in filter.radicals) {
      final set = radicals[r]?.$2 ?? const <String>{};
      withRadicals = withRadicals == null
          ? {...set}
          : withRadicals.intersection(set);
    }

    // A filter that cannot be read yet (an unfinished expression) does
    // not narrow the result.
    final tests = <bool Function(KanjiInfo)>[];
    void addReading(String text) {
      final KanjiPattern pattern;
      try {
        pattern = KanjiPattern.reading(text);
      } on FormatException {
        return;
      }
      if (pattern.isEmpty) return;
      final folded = _foldReading(text.trim());
      final expression = pattern.expression;
      bool hit(String r) => expression == null
          ? _foldReading(r) == folded
          : expression.hasMatch(_foldReading(r));
      tests.add((k) {
        for (final r in k.onyomi) {
          if (hit(r)) return true;
        }
        for (final r in k.kunyomi) {
          // あ.げる matches both あげる and its stem あ.
          if (hit(r)) return true;
          final dot = r.indexOf('.');
          if (dot > 0 && hit(r.substring(0, dot))) return true;
        }
        return false;
      });
    }

    void addMeaning(String text) {
      final KanjiPattern pattern;
      try {
        pattern = KanjiPattern.meaning(text);
      } on FormatException {
        return;
      }
      if (pattern.isEmpty) return;
      final expression = pattern.expression;
      tests.add((k) {
        if (expression != null) return k.meanings.any(expression.hasMatch);
        final perMeaning = [
          for (final m in k.meanings)
            m.toLowerCase().split(_notWord).where((t) => t.isNotEmpty).toList(),
        ];
        return pattern.words.every(
              (w) =>
                  perMeaning.any((tokens) => tokens.any((t) => t.startsWith(w))),
            ) &&
            pattern.phrases.every(
              (phrase) => perMeaning.any((tokens) => _contains(tokens, phrase)),
            );
      });
    }

    void addSkip(String text) {
      final skip = text.trim();
      if (skip.isEmpty) return;
      tests.add((k) => k.skip != null && k.skip!.startsWith(skip));
    }

    addReading(filter.reading);
    addMeaning(filter.meaning);
    addSkip(filter.skip);
    switch (KanjiQuery.kindOf(filter.query)) {
      case KanjiQueryKind.reading:
        addReading(filter.query);
      case KanjiQueryKind.meaning:
        addMeaning(filter.query);
      case KanjiQueryKind.skip:
        addSkip(filter.query);
      case null:
        break;
    }

    final result = <KanjiInfo>[
      for (final k in kanji)
        if ((withRadicals == null || withRadicals.contains(k.character)) &&
            (filter.strokesMin == null ||
                (k.strokes != null && k.strokes! >= filter.strokesMin!)) &&
            (filter.strokesMax == null ||
                (k.strokes != null && k.strokes! <= filter.strokesMax!)) &&
            (filter.grades.isEmpty || filter.grades.contains(k.grade ?? 0)) &&
            (filter.jlpt.isEmpty || filter.jlpt.contains(k.jlpt ?? 0)) &&
            (filter.bands.isEmpty || filter.bands.contains(bandOf(k))) &&
            tests.every((test) => test(k)))
          k,
    ];
    result.sort((a, b) {
      final cmp = (a.frequency ?? 1 << 20).compareTo(b.frequency ?? 1 << 20);
      return cmp != 0 ? cmp : a.character.compareTo(b.character);
    });
    return result;
  }

  /// [found] cut into groups by [grouping], each with its sort key; kanji
  /// without the grouping's value come last under key null.
  List<(int?, List<KanjiInfo>)> group(
    List<KanjiInfo> found,
    KanjiGrouping grouping,
  ) {
    int? keyOf(KanjiInfo k) => switch (grouping) {
      KanjiGrouping.strokes => k.strokes,
      KanjiGrouping.grade => k.grade == 10 ? 9 : k.grade,
      // Level 4 is the easiest: show it first.
      KanjiGrouping.jlpt => k.jlpt == null ? null : -k.jlpt!,
      KanjiGrouping.frequency => k.frequency == null ? null : bandOf(k),
    };
    final groups = <int?, List<KanjiInfo>>{};
    for (final k in found) {
      groups.putIfAbsent(keyOf(k), () => []).add(k);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) => (a ?? 1 << 20).compareTo(b ?? 1 << 20));
    return [for (final key in keys) (key, groups[key]!)];
  }
}
