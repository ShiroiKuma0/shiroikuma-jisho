// Real letters and icons for the tests that draw a dialog, and the pictures
// of it. Pictures are written only where PREVIEW_DIR names a directory.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The family [loadPreviewFonts] loads the letters as.
const String previewFont = 'Preview';

final String? _to = Platform.environment['PREVIEW_DIR'];

/// Load the fonts, where the machine has them.
Future<void> loadPreviewFonts() async {
  Future<void> load(String family, String path) async {
    final file = File(path);
    if (!file.existsSync()) return;
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    await loader.load();
  }

  final sdk = Platform.environment['FLUTTER_ROOT'];
  await load(
    'MaterialIcons',
    '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  // The letters a test has by itself are squares, twice as wide as real ones.
  await load(
    previewFont,
    Platform.environment['PREVIEW_FONT'] ??
        '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  );
}

/// Write what the screen shows as `<name>.png`.
Future<void> previewShot(WidgetTester tester, String name) async {
  if (_to == null) return;
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_to/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    image.dispose();
  });
}
