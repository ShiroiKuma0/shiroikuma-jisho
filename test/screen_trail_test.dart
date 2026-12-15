// Back and forward through the screens of a look-up chain.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/src/utils/misc/screen_trail.dart';

Route<void> screen(String name) {
  Route<void> create() => TrailMaterialRoute<void>(
    reopen: create,
    builder: (context) => Scaffold(
      appBar: AppBar(
        title: Text('screen $name'),
        actions: const [TrailForwardButton(tooltip: 'Forward')],
      ),
    ),
  );
  return create();
}

void main() {
  testWidgets('back, forward, a new screen and closing all', (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        home: const Scaffold(body: Text('home')),
      ),
    );
    final navigator = key.currentState!;

    Future<void> open(String name) async {
      ScreenTrail.push<void>(navigator, () => screen(name));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      navigator.pop();
      await tester.pumpAndSettle();
    }

    Future<void> forward() async {
      await tester.tap(find.byIcon(Icons.arrow_forward));
      await tester.pumpAndSettle();
    }

    await open('A');
    await open('B');
    await open('C');
    expect(ScreenTrail.forwardCount.value, 0);

    await back();
    await back();
    expect(find.text('screen A'), findsOneWidget);
    expect(ScreenTrail.forwardCount.value, 2);

    // Forward reopens them in the order they were shown.
    await forward();
    expect(find.text('screen B'), findsOneWidget);
    await forward();
    expect(find.text('screen C'), findsOneWidget);
    expect(ScreenTrail.forwardCount.value, 0);

    // A new screen opened from an earlier one forgets the later ones.
    await back();
    expect(ScreenTrail.forwardCount.value, 1);
    await open('D');
    expect(ScreenTrail.forwardCount.value, 0);

    // Closing the chain lands on what opened it and remembers nothing.
    ScreenTrail.closeAll(navigator.context);
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(ScreenTrail.forwardCount.value, 0);
  });
}
