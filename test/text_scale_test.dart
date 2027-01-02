import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ruby_text/ruby_text.dart';
import 'package:shiroikumanojisho/src/models/ui_theme_settings.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The size on the screen of the text [text].
Size _drawn(WidgetTester tester, String text) {
  final box = tester.renderObject<RenderBox>(
    find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText() == text,
    ),
  );
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  ).size;
}

Future<void> _show(WidgetTester tester, double scale, Widget child) =>
    tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

void main() {
  test('the font size of the phone counts, and so does that of the app', () {
    const phone = TextScaler.linear(1.3);
    expect(UiThemeSettings.textScaler(phone, 100).scale(10), closeTo(13, 1e-6));
    expect(
      UiThemeSettings.textScaler(phone, 110).scale(10),
      closeTo(14.3, 1e-6),
    );
    expect(
      UiThemeSettings.textScaler(TextScaler.noScaling, 90).scale(10),
      closeTo(9, 1e-6),
    );
  });

  testWidgets('furigana and its word are scaled once', (tester) async {
    const ruby = RubyText([
      RubyTextData('辞書', ruby: 'じしょ'),
    ], style: TextStyle(fontSize: 20));
    await _show(tester, 1, ruby);
    final word = _drawn(tester, '辞書').height;
    final kana = _drawn(tester, 'じしょ').height;
    await _show(tester, 1.3, ruby);
    expect(_drawn(tester, '辞書').height / word, closeTo(1.3, 0.02));
    expect(_drawn(tester, 'じしょ').height / kana, closeTo(1.3, 0.02));
  });

  testWidgets('a pill is as high as it says', (tester) async {
    for (final scale in [1.0, 1.3, 2.0]) {
      late double says;
      await _show(
        tester,
        scale,
        Builder(
          builder: (context) {
            says = IconPill.heightFor(context, 18);
            return IconPill(
              label: 'Pill',
              icon: Icons.search,
              fontSize: 18,
              onTap: () {},
            );
          },
        ),
      );
      final high = tester.getSize(find.byType(IconPill)).height;
      expect(high, lessThanOrEqualTo(says));
      expect(high, greaterThan(says - 8));
    }
  });

  testWidgets('a running title gets the height of its text', (tester) async {
    await _show(
      tester,
      1.3,
      const SizedBox(
        width: 100,
        child: JidoujishoMarquee(
          text: 'A title that does not fit',
          style: TextStyle(fontSize: 20),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester.getSize(find.byType(JidoujishoMarquee)).height,
      greaterThanOrEqualTo(26),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
