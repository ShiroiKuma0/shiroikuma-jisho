import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/language.dart';

void main() {
  final index = TermPatternIndex.fromTerms([
    '人工',
    '人工的',
    '人造',
    '人造人間',
    '不自然',
    '自然',
    '天然',
    '的',
    '目的',
    '科学的',
    '人々',
    '時々',
    'じんこう',
    'しぜん',
    'ふしぜん',
    'コーヒー',
    'こうひい',
    '一石二鳥',
    '自然科学',
    '',
    'bad\nline',
  ]);

  List<String> find(DictionarySearchMode mode, String query) =>
      index.find(mode, patternQuerySpellings(mode, query));

  test('exact finds the string alone', () {
    expect(find(DictionarySearchMode.exact, '自然'), ['自然']);
    expect(find(DictionarySearchMode.exact, '然'), isEmpty);
    expect(find(DictionarySearchMode.exact, '的'), ['的']);
  });

  test('prefix, suffix and contains, shortest first', () {
    expect(find(DictionarySearchMode.prefix, '人工'), ['人工', '人工的']);
    expect(find(DictionarySearchMode.suffix, '的'), ['的', '目的', '人工的', '科学的']);
    expect(find(DictionarySearchMode.contains, '自然'), ['自然', '不自然', '自然科学']);
    expect(find(DictionarySearchMode.suffix, '然'), ['天然', '自然', '不自然']);
  });

  test('the first and the last string are reachable', () {
    expect(find(DictionarySearchMode.prefix, '人'), contains('人工'));
    expect(find(DictionarySearchMode.suffix, '科学'), ['自然科学']);
    expect(find(DictionarySearchMode.contains, 'bad'), isEmpty);
  });

  test('wildcards and character classes describe the whole word in auto', () {
    expect(find(DictionarySearchMode.auto, '人?的'), ['人工的']);
    expect(find(DictionarySearchMode.auto, '*的'), ['的', '目的', '人工的', '科学的']);
    expect(find(DictionarySearchMode.auto, '#々'), ['人々', '時々']);
    expect(find(DictionarySearchMode.auto, '@@@'), ['しぜん']);
    expect(find(DictionarySearchMode.auto, '＃＃'), containsAll(['人工', '自然']));
    expect(find(DictionarySearchMode.auto, '人※'), contains('人造人間'));
  });

  test('a class inside another mode', () {
    expect(find(DictionarySearchMode.suffix, '#的'), ['目的', '人工的', '科学的']);
    expect(find(DictionarySearchMode.prefix, '不#'), ['不自然']);
  });

  test('romaji is read as kana, kana in both scripts', () {
    expect(find(DictionarySearchMode.exact, 'shizen'), ['しぜん']);
    expect(find(DictionarySearchMode.suffix, 'zen'), ['しぜん', 'ふしぜん']);
    expect(find(DictionarySearchMode.exact, 'こーひー'), ['コーヒー']);
    expect(find(DictionarySearchMode.prefix, 'コウ'), ['こうひい']);
    expect(find(DictionarySearchMode.suffix, '*zen'), ['しぜん', 'ふしぜん']);
  });

  test('regular expressions', () {
    expect(find(DictionarySearchMode.regex, r'^人.的$'), ['人工的']);
    expect(find(DictionarySearchMode.regex, r'(.)\1'), isEmpty);
    expect(find(DictionarySearchMode.regex, r'^(人).\1'), ['人造人間']);
    expect(find(DictionarySearchMode.regex, r'^\p{Script=Han}{4}$'), [
      '一石二鳥',
      '人造人間',
      '自然科学',
    ]);
    expect(find(DictionarySearchMode.regex, '自然|天然'), hasLength(4));
    // A class that could take a line break does not join two strings.
    expect(find(DictionarySearchMode.regex, r'工[^x]人'), isEmpty);
    expect(find(DictionarySearchMode.regex, r'^[^的]+的$'), hasLength(3));
    // \W takes a line break; the strings it ran over are tried alone.
    expect(find(DictionarySearchMode.regex, r'^\W+的$'), hasLength(3));
    expect(find(DictionarySearchMode.regex, r'工\W人'), isEmpty);
  });

  test('an invalid expression compiles to null and finds nothing', () {
    expect(TermPatternIndex.compile(DictionarySearchMode.regex, '(人'), isNull);
    expect(find(DictionarySearchMode.regex, '(人'), isEmpty);
    expect(
      TermPatternIndex.compile(DictionarySearchMode.regex, '人.'),
      isNotNull,
    );
  });

  test('regex signs in a literal query are literal', () {
    final odd = TermPatternIndex.fromTerms(['a.b', 'axb', '(笑)', '笑']);
    expect(odd.find(DictionarySearchMode.contains, ['.']), ['a.b']);
    expect(odd.find(DictionarySearchMode.suffix, ['(笑)']), ['(笑)']);
    expect(odd.find(DictionarySearchMode.auto, ['a.?']), ['a.b']);
    expect(odd.find(DictionarySearchMode.auto, ['a.']), isEmpty);
    expect(odd.find(DictionarySearchMode.auto, ['a?b']), ['a.b', 'axb']);
  });

  test('the limit keeps the shortest', () {
    expect(index.find(DictionarySearchMode.suffix, ['的'], limit: 2), [
      '的',
      '目的',
    ]);
  });

  test('kanji set: only kanji of the set, most of it first', () {
    expect(find(DictionarySearchMode.kanjiSet, '然自不'), [
      '不自然',
      '天然'.isEmpty ? '' : '自然',
    ]);
    expect(
      find(DictionarySearchMode.kanjiSet, '間人造'),
      ['人造人間', '人造', '人々'],
    );
    expect(find(DictionarySearchMode.kanjiSet, 'かな'), isEmpty);
  });

  test('kanji and reading are split', () {
    expect(splitKanjiAndReading('然 ぜん'), ('然', 'ぜん'));
    expect(splitKanjiAndReading('人　zou'), ('人', 'ぞう'));
    expect(splitKanjiAndReading('*然 ゼン'), ('*然', 'ぜん'));
    expect(splitKanjiAndReading('しぜん ぜん'), isNull);
    expect(splitKanjiAndReading('然'), isNull);
    expect(splitKanjiAndReading('然 dog'), isNull);
  });
}
