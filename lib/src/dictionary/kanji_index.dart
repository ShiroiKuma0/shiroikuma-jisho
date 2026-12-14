import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:isar_community/isar.dart';
import 'package:kana_kit/kana_kit.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';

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

  /// Grades allowed (KANJIDIC numbering); empty allows all.
  final Set<int> grades = {};

  /// JLPT levels allowed; empty allows all.
  final Set<int> jlpt = {};

  /// A reading, in kana or rōmaji.
  String reading = '';

  /// A word of the meaning.
  String meaning = '';

  /// The beginning of a SKIP code.
  String skip = '';

  /// Whether no filter is set.
  bool get isEmpty =>
      radicals.isEmpty &&
      strokesMin == null &&
      strokesMax == null &&
      grades.isEmpty &&
      jlpt.isEmpty &&
      reading.isEmpty &&
      meaning.isEmpty &&
      skip.isEmpty;

  /// Remove every filter.
  void clear() {
    radicals.clear();
    strokesMin = null;
    strokesMax = null;
    grades.clear();
    jlpt.clear();
    reading = '';
    meaning = '';
    skip = '';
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

  /// The kanji passing [filter], most frequent first, then by code point.
  List<KanjiInfo> search(KanjiFilter filter) {
    Set<String>? withRadicals;
    for (final r in filter.radicals) {
      final set = radicals[r]?.$2 ?? const <String>{};
      withRadicals = withRadicals == null
          ? {...set}
          : withRadicals.intersection(set);
    }

    final reading = _foldReading(filter.reading.trim());
    final words = filter.meaning
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final skip = filter.skip.trim();

    bool readingMatches(KanjiInfo k) {
      for (final r in k.onyomi) {
        if (_foldReading(r) == reading) return true;
      }
      for (final r in k.kunyomi) {
        // あ.げる matches both あげる and its stem あ.
        if (_foldReading(r) == reading) return true;
        final dot = r.indexOf('.');
        if (dot > 0 && _foldReading(r.substring(0, dot)) == reading) {
          return true;
        }
      }
      return false;
    }

    bool meaningMatches(KanjiInfo k) {
      final text = k.meanings.join(' ; ').toLowerCase();
      final tokens = text.split(RegExp('[^a-z0-9]+'));
      return words.every((w) => tokens.any((t) => t.startsWith(w)));
    }

    final result = <KanjiInfo>[
      for (final k in kanji)
        if ((withRadicals == null || withRadicals.contains(k.character)) &&
            (filter.strokesMin == null ||
                (k.strokes != null && k.strokes! >= filter.strokesMin!)) &&
            (filter.strokesMax == null ||
                (k.strokes != null && k.strokes! <= filter.strokesMax!)) &&
            (filter.grades.isEmpty || filter.grades.contains(k.grade)) &&
            (filter.jlpt.isEmpty || filter.jlpt.contains(k.jlpt)) &&
            (reading.isEmpty || readingMatches(k)) &&
            (words.isEmpty || meaningMatches(k)) &&
            (skip.isEmpty || (k.skip != null && k.skip!.startsWith(skip))))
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
      KanjiGrouping.frequency =>
        k.frequency == null ? null : (k.frequency! - 1) ~/ 500,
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
