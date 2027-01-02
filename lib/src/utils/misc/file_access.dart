import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A storage of the phone.
typedef Volume = ({String path, String label, bool primary});

/// What the file field of a web page asks for: the [site] it is on, whether
/// one file (`mode` 0), several (1) or a directory (2), and what it accepts,
/// endings with their full stop and types such as `image/*`.
typedef PageRequest = ({String? site, int mode, List<String> accept});

/// The system's half of the file dialog; see `FilesBridge.java`.
abstract final class FileAccess {
  static const MethodChannel _channel = MethodChannel('shiroikuma.jisho/files');

  static Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Answer the file fields of web pages with [choose]: the full paths of the
  /// files, none when the dialog was left, null for Android's own picker.
  static void servePages(
    Future<List<String>?> Function(PageRequest asked) choose,
  ) => _channel.setMethodCallHandler((call) async {
    if (call.method != 'choose') throw MissingPluginException();
    final asked = call.arguments as Map;
    return choose((
      site: asked['site'] as String?,
      mode: asked['mode'] as int,
      accept: (asked['accept'] as List).cast<String>(),
    ));
  });

  /// Whether the app may see all files.
  static Future<bool> allowed() async => await _ask<bool>('allowed') ?? false;

  /// Whether the system has a page on which that is allowed.
  static Future<bool> askable() async => await _ask<bool>('askable') ?? false;

  /// Open that page, and tell once the app is in front again whether the
  /// access was given.
  static Future<bool> ask() async {
    final back = Completer<void>();
    var away = false;
    final watch = AppLifecycleListener(
      onStateChange: (state) {
        if (state != AppLifecycleState.resumed) {
          away = true;
        } else if (away && !back.isCompleted) {
          back.complete();
        }
      },
    );
    try {
      if (await _ask<bool>('openAccess') ?? false) await back.future;
    } finally {
      watch.dispose();
    }
    return allowed();
  }

  /// The storages that are in, the phone's own first.
  static Future<List<Volume>> volumes() async => [
    for (final v in await _ask<List<Object?>>('volumes') ?? const [])
      if (v is Map)
        (
          path: '${v['path']}',
          label: '${v['label']}',
          primary: v['primary'] == true,
        ),
  ];

  /// How large the storage with [path] is, and how much of it is free.
  static Future<(int, int)> space(String path) async {
    final space = await _ask<List<Object?>>('space', {'path': path});
    return space == null ? (0, 0) : (space[0]! as int, space[1]! as int);
  }

  static const int _mostBytes = 32 * 1024 * 1024;
  static final LinkedHashMap<String, Uint8List> _pictures = LinkedHashMap();
  static int _bytes = 0;

  /// The small picture kept under [key], if it was made before.
  static Uint8List? keptPicture(String key) => _pictures[key];

  /// Make the small picture of the file at [path] and keep it under [key]
  /// while the app runs; null where the file has none.
  static Future<Uint8List?> picture(String path, String key) async {
    final made = await _ask<Uint8List>('thumbnail', {'path': path});
    if (made == null || _pictures.containsKey(key)) return made;
    _pictures[key] = made;
    _bytes += made.length;
    while (_bytes > _mostBytes) {
      _bytes -= _pictures.remove(_pictures.keys.first)!.length;
    }
    return made;
  }
}
