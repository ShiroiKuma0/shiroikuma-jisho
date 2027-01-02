// The share dialog: its order, its menus, its editor and its sizes.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';
import 'package:shiroikumanojisho/src/utils/components/dialog_roles.dart';
import 'package:shiroikumanojisho/src/utils/components/share_dialog.dart';
import 'package:shiroikumanojisho/src/utils/components/share_editor.dart';
import 'package:shiroikumanojisho/src/utils/components/share_pill.dart';
import 'package:shiroikumanojisho/src/utils/misc/share_targets.dart';

import 'preview_fonts.dart';

const _yellow = Color(0xFFFFFF00);
const _channel = MethodChannel('shiroikuma.jisho/share');

void main() {
  final png = File('assets/meta/icon.png').existsSync()
      ? File('assets/meta/icon.png').readAsBytesSync()
      : base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9Q'
          'DwADhgGAWjR9awAAAABJRU5ErkJggg==',
        );
  late Map<String, Object> kept;
  late ShareTargets targets;
  late int apps;
  late Map<String, Object?>? pick;
  ShareTarget? chosen;

  setUpAll(loadPreviewFonts);

  setUp(() {
    kept = {};
    apps = 32;
    pick = null;
    chosen = null;
    targets = ShareTargets(
      DialogStore(
        read: (key) => kept[key],
        write: (values) => kept.addAll(values.cast<String, Object>()),
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _channel,
          (call) async => switch (call.method) {
            'targets' => [
              for (var i = 0; i < apps; i++)
                {
                  'key': 'app$i',
                  'label': i == 3
                      ? 'A very long name of an app that does not fit at all'
                      : 'App ${'$i'.padLeft(2, '0')}',
                  'icon': png,
                },
            ],
            'offering' => [
              {'app': 'shiroikuma.jami', 'label': '白い熊 GNU Jami'},
            ],
            'apps' => [
              {'id': 'shiroikuma.jami', 'name': '白い熊 GNU Jami'},
              {'id': 'org.example.notes', 'name': 'Notes'},
            ],
            'label' => 'App of ${(call.arguments as Map)['key']}',
            'appIcon' || 'picture' => png,
            'pick' => pick,
            _ => null,
          },
        );
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(400, 800),
    double text = 1,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: 'Preview',
          scaffoldBackgroundColor: Colors.black,
          colorScheme: const ColorScheme.dark(
            primary: _yellow,
            onSurface: _yellow,
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              side: const BorderSide(color: _yellow, width: 3),
              borderRadius: BorderRadius.circular(24),
            ),
          ),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('go'),
              onPressed: () async => chosen = await showShareDialog(
                context,
                const ShareContent(text: '相撲'),
                targets,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  List<String> shown() => [...kept['order']! as List<String>];

  test('apps that are not shown keep their place', () {
    expect(ShareTargets.merged(['a', 'b', 'c'], ['c', 'a']), ['c', 'a', 'b']);
    expect(ShareTargets.merged(['x', 'a'], ['b', 'a']), ['x', 'b', 'a']);
    expect(ShareTargets.merged([], ['b', 'a']), ['b', 'a']);
    expect(ShareTargets.moved(['a', 'b'], 'a', 'c'), ['c', 'b']);
    expect(ShareTargets.moved(['a', 'b'], null, 'b'), ['b', 'a']);
  });

  test('a direct target keeps place and edits when it changes', () {
    const one = ShareLink('app', '1', 'One', null);
    const two = ShareLink('app', '2', 'Two', null);
    expect(targets.save(null, one, const ShareEdit(name: 'Mine')), isTrue);
    expect(targets.save(null, two, null), isTrue);
    expect(targets.order, [two.key, one.key]);
    expect(targets.save(two.key, one, null), isFalse);
    const three = ShareLink('app', '3', 'Three', null);
    expect(
      targets.save(one.key, three, const ShareEdit(color: 0xFF00FF00)),
      isTrue,
    );
    expect(targets.order, [two.key, three.key]);
    expect(targets.edits.keys, [three.key]);
    expect(targets.edits[three.key]!.color, 0xFF00FF00);
    targets.remove(three);
    expect(targets.links.single.key, two.key);
    expect(targets.edits, isEmpty);
  });

  testWidgets('a tap chooses, and the picture is right', (tester) async {
    targets.storeEdit(
      'app1',
      const ShareEdit(
        name: 'Edited',
        icon: 'heart',
        color: 0xFFFF2222,
        frame: true,
        text: true,
      ),
    );
    await show(tester);
    await previewShot(tester, 'share-list');
    expect(find.text('Edited'), findsOne);
    await tester.tap(find.text('App 02'));
    await tester.pumpAndSettle();
    expect(chosen!.key, 'app2');
  });

  testWidgets('a pill held with a still finger shows its menu', (tester) async {
    await show(tester);
    await tester.longPress(find.text('App 02'));
    await tester.pumpAndSettle();
    await previewShot(tester, 'share-menu');
    await tester.tap(find.text(t.sd_to_top));
    await tester.pumpAndSettle();
    expect(shown().first, 'app2');
    await tester.longPress(find.text('App 02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_hide));
    await tester.pumpAndSettle();
    expect(find.text('App 02'), findsNothing);
    expect(targets.hidden, ['app2']);
    expect(chosen, isNull);
  });

  testWidgets('a pill held and pulled finds its place', (tester) async {
    await show(tester);
    final from = tester.getCenter(find.text('App 01'));
    final to = tester.getCenter(find.text('App 04'));
    final finger = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 700));
    await finger.moveTo(Offset.lerp(from, to, 0.5)!);
    await tester.pump(const Duration(milliseconds: 50));
    await finger.moveTo(to);
    await tester.pump(const Duration(milliseconds: 300));
    await previewShot(tester, 'share-pull');
    await finger.up();
    await tester.pumpAndSettle();
    expect(shown().take(5), ['app0', 'app2', 'app3', 'app4', 'app1']);
    expect(find.text(t.sd_edit), findsNothing);
  });

  testWidgets('pulled to the end, the list moves on', (tester) async {
    await show(tester);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('App 01')),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await finger.moveTo(const Offset(150, 765));
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(shown().indexOf('app1'), greaterThan(25));
  });

  testWidgets('the count, the end and the grip', (tester) async {
    await show(tester);
    await tester.drag(find.byKey(const ValueKey('grip')), const Offset(0, 900));
    await tester.pumpAndSettle();
    await previewShot(tester, 'share-end');
    expect(find.text('32/32'), findsOne);
    // The last pill ends above Cancel.
    expect(
      tester.getBottomLeft(find.text(t.sd_add)).dy,
      lessThan(tester.getTopLeft(find.text(t.cancel)).dy),
    );
  });

  testWidgets('the text follows the font size of the phone', (tester) async {
    await show(tester);
    final normal = tester.getSize(find.text('App 02')).height;
    await tester.pumpWidget(const SizedBox());
    await show(tester, text: 1.3);
    expect(
      tester.getSize(find.text('App 02')).height / normal,
      closeTo(1.3, 0.05),
    );
  });

  testWidgets('a short list has neither count nor grip', (tester) async {
    apps = 3;
    await show(tester);
    await previewShot(tester, 'share-short');
    expect(find.text('3/3'), findsNothing);
    expect(find.byKey(const ValueKey('grip')), findsNothing);
  });

  testWidgets('a protected contact is added through the editor', (
    tester,
  ) async {
    pick = {
      'destination': 'c1',
      'label': '母',
      'picture': png,
      'protected': true,
    };
    await show(tester);
    await tester.drag(find.byKey(const ValueKey('grip')), const Offset(0, 900));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_add));
    await tester.pumpAndSettle();
    await previewShot(tester, 'share-add');
    await tester.tap(find.text(t.sd_target_in(app: '白い熊 GNU Jami')));
    await tester.pumpAndSettle();
    expect(find.text(t.sd_protected), findsOne);
    expect(targets.links, isEmpty);
    await previewShot(tester, 'share-editor');
    await tester.enterText(find.byType(TextField), 'Mum');
    await tester.pump();
    await tester.tap(find.text(t.sd_editor_add));
    await tester.pumpAndSettle();
    expect(targets.links.single.destination, 'c1');
    expect(targets.edits.values.single.name, 'Mum');
    await tester.drag(
      find.byKey(const ValueKey('grip')),
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mum'), findsOne);
  });

  testWidgets('the editor changes icon and colour, and resets', (tester) async {
    await show(tester);
    await tester.longPress(find.text('App 02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_edit));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(shareGlyphs['bolt']!));
    await tester.pump();
    final other = find.bySemanticsLabel(t.sd_color_other);
    await tester.ensureVisible(other);
    await tester.pumpAndSettle();
    await tester.tap(other);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '#12ab34');
    await tester.pump();
    await previewShot(tester, 'share-colour');
    await tester.tap(
      find.descendant(
        of: find.byType(ShareColorDialog),
        matching: find.text(t.sd_save),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(t.sd_color_frame));
    await tester.tap(find.text(t.sd_color_frame));
    await tester.pumpAndSettle();
    await previewShot(tester, 'share-edited');
    await tester.tap(find.text(t.sd_save));
    await tester.pumpAndSettle();
    final edit = targets.edits['app2']!;
    expect((edit.icon, edit.color, edit.frame), ('bolt', 0xFF12AB34, true));

    await tester.longPress(find.text('App 02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_edit));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_reset));
    await tester.pump();
    await tester.tap(find.text(t.sd_save));
    await tester.pumpAndSettle();
    expect(targets.edits, isEmpty);
  });

  testWidgets('the icon of any app', (tester) async {
    await show(tester, size: const Size(1000, 800));
    await tester.longPress(find.text('App 02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_edit));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(t.sd_app_icon));
    await tester.tap(find.text(t.sd_app_icon));
    await tester.pumpAndSettle();
    await previewShot(tester, 'share-apps');
    await tester.tap(find.text('族'));
    await tester.pumpAndSettle();
    expect(find.text('Notes'), findsNothing);
    await tester.tap(find.text('白い熊 GNU Jami'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.sd_save));
    await tester.pumpAndSettle();
    expect(targets.edits['app2']!.ofApp, isTrue);
  });

  testWidgets('fits in every size', (tester) async {
    for (final (size, text) in const [
      (Size(320, 480), 1.0),
      (Size(360, 720), 1.0),
      (Size(360, 720), 2.0),
      (Size(700, 360), 1.0),
      (Size(1000, 1100), 1.0),
      (Size(1000, 360), 1.3),
    ]) {
      await show(tester, size: size, text: text);
      await previewShot(tester, 'share-${size.width}x${size.height}-$text');
      expect(tester.takeException(), isNull, reason: '$size $text');
      await tester.longPress(find.text('App 01'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.sd_edit));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'editor $size $text');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });
}
