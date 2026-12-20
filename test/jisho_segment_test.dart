import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/src/utils/misc/jisho_segment.dart';

/// A small dictionary: (term, reading), in dictionary order.
const _dictionary = <(String, String)>[
  ('破綻', 'はたん'),
  ('懸念', 'けねん'),
  ('先', 'せん'),
  ('先', 'さき'),
  ('破', 'は'),
  ('融資', 'ゆうし'),
  ('融資管理', 'ゆうしかんり'),
  ('管理', 'かんり'),
  ('管理部', 'かんりぶ'),
  ('部', 'ぶ'),
  ('気をつける', 'きをつける'),
  ('気', 'き'),
  ('を', ''),
  ('食べる', 'たべる'),
  ('の', ''),
];

List<(String, String)> _entries(String form, bool byReading) => [
      for (final e in _dictionary)
        if (byReading ? e.$2 == form : e.$1 == form) e,
    ];

List<Map<String, Object?>> _cut(String text, String reading,
        {List<Object> keep = const []}) =>
    JishoSegment.cutWith(_entries, [(text, reading)], keep: keep).single;

void main() {
  test('a compound nobody has is cut into dictionary words', () {
    final s = _cut('破綻懸念先', 'ハタンケネンサキ');
    expect(s.map((e) => e['surface']), ['破綻', '懸念', '先']);
    expect(s.map((e) => e['reading']), ['ハタン', 'ケネン', 'サキ']);
    expect(s.map((e) => e['source']), everyElement('dictionary'));
    expect(s.map((e) => e['found']), everyElement(true));
  });

  test('without a reading, each piece takes its first reading', () {
    final s = _cut('破綻懸念先', '');
    expect(s.map((e) => e['reading']), ['はたん', 'けねん', 'せん']);
  });

  test('a keep term wins over a longer dictionary word', () {
    final s = _cut('融資管理部', 'ユウシカンリブ', keep: ['融資']);
    expect(s.map((e) => e['surface']), ['融資', '管理部']);
    expect(s.map((e) => e['source']), ['keep', 'dictionary']);
    expect(s.first['longer'], ['融資管理']);
    expect(s.map((e) => e['reading']), ['ユウシ', 'カンリブ']);
  });

  test('without keep the longest word wins', () {
    final s = _cut('融資管理部', 'ユウシカンリブ');
    expect(s.map((e) => e['surface']), ['融資管理', '部']);
    expect(s.first.containsKey('longer'), isFalse);
  });

  test('a keep term matches inflected', () {
    final s = _cut('気をつけて', '', keep: ['気をつける']);
    expect(s.single['surface'], '気をつけて');
    expect(s.single['base'], '気をつける');
    expect(s.single['source'], 'keep');
    expect(s.single['reading'], 'きをつけて');
    expect(s.single['base_reading'], 'きをつける');
  });

  test('an inflected dictionary word keeps its base', () {
    final s = _cut('食べた', 'タベタ');
    expect(s.single['base'], '食べる');
    expect(s.single['reading'], 'タベタ');
    expect(s.single['base_reading'], 'タベル');
  });

  test('a whole headword stays one piece', () {
    expect(_cut('管理部', '').single['surface'], '管理部');
  });

  test('a run nothing knows becomes one none segment', () {
    final s = _cut('鬱鬯の先', 'ウツチョウノサキ');
    expect(s.map((e) => e['surface']), ['鬱鬯', 'の', '先']);
    expect(s.first['source'], 'none');
    expect(s.first['found'], isFalse);
    expect(s.map((e) => e['reading']), ['ウツチョウ', 'ノ', 'サキ']);
  });
}
