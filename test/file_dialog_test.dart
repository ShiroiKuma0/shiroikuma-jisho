// The file dialog in its three forms and sizes.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';
import 'package:shiroikumanojisho/src/utils/components/dialog_roles.dart';
import 'package:shiroikumanojisho/src/utils/components/file_dialog.dart';
import 'package:shiroikumanojisho/src/utils/components/filter_look.dart';
import 'package:shiroikumanojisho/src/utils/components/pills.dart';

import 'preview_fonts.dart';

const _yellow = Color(0xFFFFFF00);

void main() {
  late Directory root;
  late Map<String, Object> kept;
  List<String>? chosen;

  setUpAll(loadPreviewFonts);

  setUp(() {
    kept = {};
    chosen = null;
    root = Directory.systemTemp.createTempSync('file_dialog');
    for (final d in ['本', '音声', 'Sumō/2026']) {
      Directory('${root.path}/$d').createSync(recursive: true);
    }
    for (final f in [
      'Genki.epub',
      'notes.txt',
      'Sumō no rekishi, a very long name that does not fit on a single line '
          'of this list at all -- [227] (2019) 相撲 歴史.pdf',
      'Sumō/2026/sumo -- 相撲.pdf',
      'Sumō/dohyō.jpg',
      '.hidden',
      for (var i = 0; i < 40; i++) 'volume ${'$i'.padLeft(2, '0')}.zip',
    ]) {
      File('${root.path}/$f').writeAsStringSync('x' * 2000);
    }
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// Let the disk answer, and draw what it said; with [until], as long as
  /// that is not there yet.
  Future<void> settle(WidgetTester tester, [Finder? until]) async {
    for (var i = 0; i < (until == null ? 4 : 200); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (i > 2 && until != null && tester.any(until)) return;
    }
    if (until != null) expect(until, findsWidgets);
  }

  Future<void> show(
    WidgetTester tester,
    FileUse mode, {
    Size size = const Size(360, 800),
    bool several = false,
    Set<String>? endings,
    String name = '',
    double text = 1,
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = size * 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: previewFont,
          extensions: const [
            PillTheme(
              frame: _yellow,
              label: _yellow,
              background: Colors.black,
              switchOn: _yellow,
              switchOff: Color(0xFF8C8C00),
              roles: {MenuRole.delete: Color(0xFFFF2222)},
            ),
          ],
        ),
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async => chosen = await showGeneralDialog(
                context: context,
                barrierColor: Colors.transparent,
                pageBuilder: (context, _, _) => FileDialog(
                  mode: mode,
                  at: root.path,
                  volumes: [(path: root.path, label: '', primary: true)],
                  store: DialogStore(
                    read: (key) => kept[key],
                    write: kept.addAll,
                  ),
                  layout: FilterLayout(
                    read: (key) => kept['f_$key'],
                    write: (key, value) => kept['f_$key'] = value,
                  ),
                  onOpenSettings: () {},
                  what: 'A bundle to import (ZIP)',
                  several: several,
                  endings: endings,
                  name: name,
                  use: 'open',
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    // Until the disk was read, no directory can be used.
    await settle(tester);
    for (var i = 0; i < 50 && tester.any(find.text(t.fd_reading)); i++) {
      await settle(tester);
    }
  }

  /// The look for the eye: written only when asked for.
  Future<void> shot(WidgetTester tester, String name) =>
      previewShot(tester, 'file-$name');

  testWidgets('opens the files that were marked', (tester) async {
    await show(tester, FileUse.open, several: true, endings: {'zip'});
    expect(find.text(t.fd_count(directories: 3, files: 43)), findsOneWidget);
    expect(find.text('.hidden'), findsNothing);
    await tester.tap(find.text('volume 00.zip'));
    await tester.tap(find.text('Genki.epub'));
    await tester.pump();
    expect(find.text(t.fd_open_several(n: 1)), findsOneWidget);
    await shot(tester, 'open');
    await tester.tap(find.text(t.fd_mark_all));
    await tester.pump();
    await tester.tap(find.text(t.fd_open_several(n: 40)));
    await settle(tester);
    expect(chosen, hasLength(40));
    expect(kept['used'], [root.path]);
  });

  testWidgets('a directory is entered and chosen', (tester) async {
    await show(tester, FileUse.directory);
    await tester.tap(find.text('Sumō'));
    await settle(tester, find.text('2026'));
    await shot(tester, 'directory');
    await tester.tap(find.text(t.fd_use));
    await settle(tester);
    expect(chosen, ['${root.path}/Sumō']);
  });

  testWidgets('a file that is there is replaced only after a word', (
    tester,
  ) async {
    await show(tester, FileUse.save, name: 'new.txt');
    await shot(tester, 'save');
    await tester.tap(find.text('notes.txt'));
    await tester.pump();
    await tester.tap(find.text(t.fd_save));
    await settle(tester);
    expect(find.text(t.fd_replace_title), findsOneWidget);
    await shot(tester, 'replace');
    await tester.tap(find.text(t.fd_replace));
    await settle(tester);
    expect(chosen, ['${root.path}/notes.txt']);
  });

  testWidgets('the grip is pulled to the end', (tester) async {
    await show(tester, FileUse.open);
    final grip = find.byKey(const ValueKey('grip'));
    expect(grip, findsOneWidget);
    await tester.drag(grip, const Offset(0, 900));
    await tester.pump();
    expect(find.text('volume 39.zip'), findsOneWidget);
  });

  testWidgets('every look and the menus', (tester) async {
    await show(tester, FileUse.open, size: const Size(740, 800));
    for (final (i, look) in [
      t.fd_look_columns,
      t.fd_look_compact,
      t.fd_look_tiles,
      t.fd_look_large,
    ].indexed) {
      await tester.tap(find.bySemanticsLabel(t.fd_look));
      await tester.pumpAndSettle();
      if (i == 1) await shot(tester, 'menu');
      await tester.tap(find.text(look));
      await settle(tester);
      await shot(tester, 'look$i');
    }
    expect(kept['look_open'], 'large');
    await tester.tap(find.text(t.fd_internal));
    await tester.pumpAndSettle();
    await shot(tester, 'places');
    await tester.tap(find.text(t.fd_type_path));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '${root.path}/nowhere');
    await tester.pump();
    await tester.tap(find.text(t.fd_go));
    await tester.pump();
    expect(find.text(t.fd_no_path), findsOneWidget);
  });

  testWidgets('searches further down, with help and filters', (tester) async {
    await show(tester, FileUse.open);
    await tester.tap(find.bySemanticsLabel(t.fd_search_by));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'sumo');
    await settle(tester, find.text('3 / 49'));
    expect(find.text('sumo -- 相撲.pdf'), findsOneWidget);
    await shot(tester, 'search');

    await tester.tap(find.text(t.fs_tags));
    await settle(tester, find.text('2 / 49'));
    await tester.tap(find.text(t.fs_how));
    await settle(tester);
    await shot(tester, 'how');
    await tester.tap(find.text('-- [227]'));
    await settle(tester, find.text('1 / 49'));
    await tester.tap(find.text(t.fs_all_tags));
    await settle(tester);
    await shot(tester, 'tags');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text(t.fs_choose), findsNothing);

    kept['f_open'] = true;
    await tester.tap(find.text(t.fs_name));
    await tester.enterText(find.byType(TextField), 'o');
    await settle(tester, find.text(t.fs_results));
    await shot(tester, 'filters');
    await tester.tap(find.text(t.fs_regex));
    await tester.enterText(find.byType(TextField), '(');
    await settle(tester, find.textContaining('Cannot read'));
  });

  testWidgets('fits in every size', (tester) async {
    for (final (size, text) in const [
      (Size(320, 240), 1.0),
      (Size(360, 340), 1.3),
      (Size(800, 360), 1.0),
      (Size(504, 1100), 1.3),
      (Size(840, 916), 1.3),
      (Size(1060, 1100), 2.0),
    ]) {
      for (final mode in FileUse.values) {
        await show(tester, mode, size: size, several: true, text: text);
        await previewShot(tester, 'fit-${mode.name}-${size.width}-$text');
        await tester.tap(find.text(t.cancel), warnIfMissed: false);
        await settle(tester);
      }
    }
  });
}
