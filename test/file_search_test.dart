// The rules by which the file dialog reads names and searches them.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:shiroikumanojisho/src/utils/misc/file_search.dart';
import 'package:shiroikumanojisho/src/utils/misc/tag_names.dart';

void main() {
  const name = 'Sumō no rekishi (Kita) -- [06][277] (2018~2020) 相撲 歴史_古代.pdf';
  final list = TagList.parse('* 科目\n- 相撲 :: Sumō sumo\n- 歴史 :: history\n');
  bool finds(String q, {String of = name, bool regex = false}) =>
      TagQuery.parse(q, regex: regex, list: list).matches(NameFacts(of));

  test('folding drops Latin marks and keeps those of Kana', () {
    expect(Tags.fold('Sumō ŘÍJEN'), 'sumo rijen');
    expect(Tags.fold('が'), 'が');
    expect(Tags.fold('か\u3099'), 'が');
    expect(Tags.fold('o\u0304'), 'o');
  });

  test('a name is taken apart', () {
    final parts = TagName.split(name);
    expect(parts.base, 'Sumō no rekishi (Kita)');
    expect(parts.tags, ['[06][277]', '(2018~2020)', '相撲', '歴史_古代']);
    expect(parts.extension, '.pdf');
    expect(TagName.split('a v1.2').extension, '');
    expect(TagName.split('a.tar.gz').extension, '.tar.gz');
  });

  test('queries', () {
    expect(finds('sumo no'), isTrue);
    expect(finds('sumo --'), isTrue);
    expect(finds('-- sumo'), isTrue);
    expect(finds('-- [06]'), isFalse);
    expect(finds('-- [06][277]'), isTrue);
    expect(finds('-- 2019'), isTrue);
    expect(finds('-- 2021'), isFalse);
    expect(finds('-- 歴史'), isTrue);
    expect(finds('-- 古代'), isFalse);
    expect(finds('-- 相撲 -history'), isFalse);
    expect(finds('-- 柔道|相撲'), isTrue);
    expect(finds('--', of: 'plain.pdf'), isFalse);
    expect(finds(r'\.PDF$', regex: true), isTrue);
    expect(TagQuery.parse('(', regex: true, list: list).error, isNotNull);
  });

  test('each word counts once for a name', () {
    final counts = TagCounts()..add(TagName.split('x -- a_b a_c.txt'));
    expect(counts.words, {'a_b': 1, 'a': 1, 'a_c': 1});
  });

  test('the text of the search', () {
    expect(SearchText.toTags('sumo'), 'sumo -- ');
    expect(SearchText.toName('sumo -- 相撲 '), 'sumo');
    expect(SearchText.completed('x -- 相', '相撲'), 'x -- 相撲 ');
    expect(SearchText.completed('--', '相撲'), '-- 相撲 ');
    expect(SearchText.toggled('-- sumo 歴史 ', '相撲', list), '-- 歴史 ');
    expect(SearchText.toggled('a', '相撲', list), 'a -- 相撲 ');
  });

  test('paths, sizes and the used directories', () {
    expect(
      typedPath(' /sdcard/tmp/ ', '/storage/emulated/0'),
      '/storage/emulated/0/tmp',
    );
    expect(typedPath('tmp', '/x'), isNull);
    expect(shortSize(1205862), '1.15 MB');
    expect(usedDirectories(['/a', '/b'], '/b'), ['/b', '/a']);
  });

  test('a tree is searched with all below it', () async {
    final root = Directory.systemTemp.createTempSync('file_search');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory('${root.path}/b/c').createSync(recursive: true);
    Directory('${root.path}/.h').createSync();
    for (final f in ['Sumō.txt', 'b/sumo -- 相撲.pdf', 'b/c/x.txt', '.h/sumo']) {
      File('${root.path}/$f').writeAsStringSync('x');
    }
    final search = FileSearch(root.path, hidden: false);
    addTearDown(search.dispose);
    await search
        .look(const SearchSpec('sumo'), list, FileOrder.name)
        .timeout(const Duration(seconds: 20));
    final found = search.found!;
    expect(found.done, isTrue);
    expect([for (final (dir, _) in found.groups) dir], ['', 'b']);
    expect(found.groups.last.$2.single.path, 'b/sumo -- 相撲.pdf');
    expect((found.count, found.total), (2, 5));
    expect(found.kinds[FileKind.documents], 2);
    expect(search.all.words, [('相撲', 1)]);
    final here = await listDirectory(root.path);
    expect(sortedEntries(here!, FileOrder.name).first.directory, isTrue);
    expect(await listDirectory('${root.path}/none'), isNull);
  });
}
