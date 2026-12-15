// The kanji finder's filters, against a handful of real KANJIDIC rows.

import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/dictionary.dart';

DictionaryKanji row(
  String character,
  List<String> on,
  List<String> kun,
  List<String> meanings,
  Map<String, String> stats, {
  int dictionaryId = 1,
}) => DictionaryKanji(
  character: character,
  dictionaryId: dictionaryId,
  onyomi: on,
  kunyomi: kun,
  meanings: meanings,
  tags: const [],
  statKeys: stats.keys.toList(),
  statValues: stats.values.toList(),
);

void main() {
  final radicals = KanjiIndex.parseRadicals(
    '{"亻":[2,"休体化仏"],"木":[4,"休体林本"],"匕":[2,"化"],"厶":[2,"仏"]}',
  );
  final index = KanjiIndex.build(radicals, [
    row(
      '休',
      ['キュウ'],
      ['やす.む', 'やす.まる'],
      ['rest', 'day off'],
      {
        'strokes': '6',
        'grade': '1',
        'jlpt': '4',
        'freq': '642',
        'skip': '1-2-4',
      },
    ),
    row(
      '体',
      ['タイ', 'テイ'],
      ['からだ', 'かたち'],
      ['body', 'substance'],
      {
        'strokes': '7',
        'grade': '2',
        'jlpt': '3',
        'freq': '88',
        'skip': '1-2-5',
      },
    ),
    row(
      '化',
      ['カ', 'ケ'],
      ['ば.ける', 'ふ.ける'],
      ['change', 'take the form of'],
      {
        'strokes': '4',
        'grade': '3',
        'jlpt': '2',
        'freq': '89',
        'skip': '1-2-2',
      },
    ),
    row(
      '林',
      ['リン'],
      ['はやし'],
      ['grove', 'forest'],
      {
        'strokes': '8',
        'grade': '1',
        'jlpt': '2',
        'freq': '656',
        'skip': '1-4-4',
      },
    ),
    row(
      '仏',
      ['ブツ', 'フツ'],
      ['ほとけ'],
      ['Buddha', 'France'],
      {
        'strokes': '4',
        'grade': '5',
        'jlpt': '1',
        'freq': '1002',
        'skip': '1-2-2',
      },
    ),
    row(
      '亘',
      ['コウ'],
      ['わた.る'],
      ['span', 'request'],
      {'strokes': '6', 'grade': '9', 'skip': '4-6-1'},
    ),
    // A second dictionary's row for the same kanji never wins.
    row('休', ['X'], [], ['other'], {'strokes': '99'}, dictionaryId: 2),
  ]);

  List<String> find(void Function(KanjiFilter) set) {
    final filter = KanjiFilter();
    set(filter);
    return [for (final k in index.search(filter)) k.character];
  }

  test('no filter lists every kanji, most frequent first', () {
    // 本 comes from the radical table alone, 亘 has no frequency.
    expect(find((_) {}), ['体', '化', '休', '林', '仏', '亘', '本']);
    expect(index.hasDictionary, isTrue);
    expect(index['休']!.strokes, 6);
  });

  test('radicals combine', () {
    expect(find((f) => f.radicals.add('亻')), ['体', '化', '休', '仏']);
    expect(find((f) => f.radicals.addAll(['亻', '木'])), ['体', '休']);
  });

  test('strokes, grade and JLPT', () {
    expect(
      find(
        (f) => f
          ..strokesMin = 4
          ..strokesMax = 6,
      ),
      ['化', '休', '仏', '亘'],
    );
    expect(find((f) => f.grades.add(1)), ['休', '林']);
    expect(find((f) => f.grades.addAll([9, 10])), ['亘']);
    expect(find((f) => f.jlpt.add(2)), ['化', '林']);
  });

  test('reading in kana, katakana and romaji, with and without okurigana', () {
    expect(find((f) => f.reading = 'きゅう'), ['休']);
    expect(find((f) => f.reading = 'キュウ'), ['休']);
    expect(find((f) => f.reading = 'kyuu'), ['休']);
    expect(find((f) => f.reading = 'やすむ'), ['休']);
    expect(find((f) => f.reading = 'やす'), ['休']);
    expect(find((f) => f.reading = 'か'), ['化']);
  });

  test('the one search field: kana, Latin, SKIP, expressions', () {
    expect(KanjiQuery.kindOf('やす'), KanjiQueryKind.reading);
    expect(KanjiQuery.kindOf('キュウ'), KanjiQueryKind.reading);
    expect(KanjiQuery.kindOf('rest'), KanjiQueryKind.meaning);
    expect(KanjiQuery.kindOf('1-2'), KanjiQueryKind.skip);
    expect(KanjiQuery.kindOf('1-'), KanjiQueryKind.skip);
    expect(KanjiQuery.kindOf('/^きゅ/'), KanjiQueryKind.reading);
    expect(KanjiQuery.kindOf('/^rest/'), KanjiQueryKind.meaning);
    expect(KanjiQuery.kindOf('  '), isNull);
    expect(find((f) => f.query = 'やす'), ['休']);
    expect(find((f) => f.query = 'rest'), ['休']);
    expect(find((f) => f.query = '1-2-2'), ['化', '仏']);
    expect(find((f) => f.query = '/^きゅ/'), ['休']);
    // The field and the panels combine.
    expect(
      find(
        (f) => f
          ..query = 'for'
          ..grades.add(1),
      ),
      ['林'],
    );
    expect(KanjiQuery.isInvalid('/(rest'), isTrue);
    expect(find((f) => f.query = '/(rest').length, 7);
  });

  test('none as a state, and frequency bands', () {
    // 亘 has no JLPT level; 本 has no data at all.
    expect(find((f) => f.jlpt.add(0)), ['亘', '本']);
    expect(find((f) => f.grades.add(0)), ['本']);
    expect(find((f) => f.bands.add(0)), ['体', '化']);
    expect(find((f) => f.bands.add(1)), ['休', '林']);
    expect(find((f) => f.bands.add(-1)), ['亘', '本']);
  });

  test('meaning by exact words and phrases', () {
    expect(find((f) => f.meaning = '"for"'), isEmpty);
    expect(find((f) => f.meaning = '"form"'), ['化']);
    expect(find((f) => f.meaning = '“form”'), ['化']);
    expect(find((f) => f.meaning = '"day off"'), ['休']);
    expect(find((f) => f.meaning = '"off day"'), isEmpty);
    // A quotation mark still open is a plain word.
    expect(find((f) => f.meaning = '"res'), ['休']);
  });

  test('meaning by regular expression, on each meaning, ignoring case', () {
    expect(find((f) => f.meaning = r'/^rest$/'), ['休']);
    expect(find((f) => f.meaning = '/^REST'), ['休']);
    expect(find((f) => f.meaning = '/est/'), ['休', '林', '亘']);
    expect(find((f) => f.meaning = '/^off/'), isEmpty);
    expect(find((f) => f.meaning = '/^rest|body/'), ['体', '休']);
    // An unfinished expression does not narrow the result.
    expect(KanjiPattern.isInvalid('/(rest', reading: false), isTrue);
    expect(find((f) => f.meaning = '/(rest').length, 7);
    expect(find((f) => f.meaning = '/').length, 7);
  });

  test('reading by regular expression, in hiragana', () {
    expect(find((f) => f.reading = '/^きゅ/'), ['休']);
    expect(find((f) => f.reading = '/^キュ/'), ['休']);
    expect(find((f) => f.reading = r'/^やす$/'), ['休']);
    expect(find((f) => f.reading = r'/まる$'), ['休']);
    expect(KanjiPattern.isInvalid('/[きゅ', reading: true), isTrue);
  });

  test('meaning by word beginnings, all words required', () {
    expect(find((f) => f.meaning = 'for'), ['化', '林']);
    expect(find((f) => f.meaning = 'take form'), ['化']);
    expect(find((f) => f.meaning = 'est'), isEmpty);
  });

  test('SKIP by its beginning; filters combine', () {
    expect(find((f) => f.skip = '1-2'), ['体', '化', '休', '仏']);
    expect(find((f) => f.skip = '1-2-2'), ['化', '仏']);
    expect(
      find(
        (f) => f
          ..skip = '1-2'
          ..radicals.add('木')
          ..strokesMax = 6,
      ),
      ['休'],
    );
  });

  test('grouping', () {
    final all = index.search(KanjiFilter());
    final byStrokes = index.group(all, KanjiGrouping.strokes);
    expect([for (final g in byStrokes) g.$1], [4, 6, 7, 8, null]);
    expect([for (final k in byStrokes.first.$2) k.character], ['化', '仏']);
    final byJlpt = index.group(all, KanjiGrouping.jlpt);
    expect([for (final g in byJlpt) g.$1], [-4, -3, -2, -1, null]);
    final byFrequency = index.group(all, KanjiGrouping.frequency);
    expect([for (final g in byFrequency) g.$1], [0, 1, 2, null]);
  });
}
