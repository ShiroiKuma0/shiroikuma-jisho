import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shiroikumanojisho/src/utils/components/dialog_roles.dart';

/// What is shared: a text, or the file at [path].
@immutable
class ShareContent {
  /// Describe it.
  const ShareContent({this.text, this.subject, this.path, this.mime});

  /// The text.
  final String? text;

  /// What it is about, for apps that ask for it.
  final String? subject;

  /// The full path of a file.
  final String? path;

  /// The type of that file.
  final String? mime;

  Map<String, Object?> get _map => {
    'text': text,
    'subject': subject,
    'path': path,
    'mime': mime,
  };
}

/// A direct target: a destination inside another app, such as one paired
/// device or one chat. What [destination] is, only that app knows.
@immutable
class ShareLink {
  /// Describe the target.
  const ShareLink(this.app, this.destination, this.name, this.picture);

  ShareLink._of(Map<String, Object?> json)
    : this(
        '${json['app']}',
        '${json['destination']}',
        '${json['name'] ?? ''}',
        json['picture'] as String?,
      );

  /// The app ID.
  final String app;

  /// The text that app gave, handed back with every share.
  final String destination;

  /// The name that app gave.
  final String name;

  /// The picture it gave, a small PNG in Base64.
  final String? picture;

  /// What the pill is known by.
  String get key => 'link:$app:$destination';

  Map<String, Object?> get _json => {
    'app': app,
    'destination': destination,
    'name': name,
    'picture': ?picture,
  };
}

/// What was changed on a pill, only what differs from the pill by itself.
@immutable
class ShareEdit {
  /// Describe the changes.
  const ShareEdit({
    this.name,
    this.icon,
    this.picture,
    this.ofApp = false,
    this.color,
    this.frame = false,
    this.text = false,
  });

  ShareEdit._of(Map<String, Object?> json)
    : this(
        name: json['name'] as String?,
        icon: json['icon'] as String?,
        picture: json['picture'] as String?,
        ofApp: json['ofApp'] == true,
        color: json['color'] as int?,
        frame: json['frame'] == true,
        text: json['text'] == true,
      );

  /// Another name.
  final String? name;

  /// The key of a glyph.
  final String? icon;

  /// A PNG in Base64, which stands before [icon].
  final String? picture;

  /// Whether [picture] is the icon of an app.
  final bool ofApp;

  /// The colour of the glyph.
  final int? color;

  /// Whether the frame takes the colour too.
  final bool frame;

  /// Whether the text takes the colour too.
  final bool text;

  /// Whether anything differs.
  bool get changed =>
      name != null || icon != null || picture != null || color != null;

  Map<String, Object?> get _json => {
    'name': ?name,
    'icon': ?icon,
    'picture': ?picture,
    if (ofApp) 'ofApp': true,
    'color': ?color,
    if (frame) 'frame': true,
    if (text) 'text': true,
  };
}

/// One pill of the dialog as it is by itself: an app, or with [link] a place
/// inside of one.
@immutable
class ShareTarget {
  /// Describe the pill.
  const ShareTarget(this.key, this.label, this.icon, {this.link});

  /// What it is known by.
  final String key;

  /// Its original name, by which the first order goes.
  final String label;

  /// The icon of the app behind it, a PNG; null when the app is gone.
  final Uint8List? icon;

  /// The place inside the app.
  final ShareLink? link;
}

/// A destination another app gave.
typedef PickedDestination = ({ShareLink link, bool protected});

/// The pills of the share dialog: their order, the hidden ones, the direct
/// targets and the edits, and the system's half in `ShareBridge.java`.
class ShareTargets {
  /// Keep what is kept in [store].
  const ShareTargets(this.store);

  /// Where it is kept.
  final DialogStore store;

  static const MethodChannel _channel = MethodChannel('shiroikuma.jisho/share');

  static Future<T?> _ask<T>(String method, [Map<String, Object?>? of]) async {
    try {
      return await _channel.invokeMethod<T>(method, of);
    } on MissingPluginException {
      return null;
    }
  }

  // ─── What is kept ───

  /// The order, by key; empty when never moved.
  List<String> get order => store.list('order');

  /// The hidden apps, by key.
  List<String> get hidden => store.list('hidden');

  T _json<T>(String key, T otherwise) {
    try {
      return jsonDecode(store.read(key)! as String) as T;
    } on Object {
      return otherwise;
    }
  }

  /// The direct targets.
  List<ShareLink> get links => [
    for (final link in _json<List<Object?>>('links', const []))
      ShareLink._of(link! as Map<String, Object?>),
  ];

  /// The edits by the key of their pill. That of an app that is gone stays:
  /// it may come back.
  Map<String, ShareEdit> get edits => {
    for (final MapEntry(:key, :value) in _json<Map<String, Object?>>(
      'edits',
      const {},
    ).entries)
      key: ShareEdit._of(value! as Map<String, Object?>),
  };

  static String _links(Iterable<ShareLink> links) =>
      jsonEncode([for (final link in links) link._json]);

  static String _edits(Map<String, ShareEdit> edits) =>
      jsonEncode({for (final e in edits.entries) e.key: e.value._json});

  /// Put the pills into the order of the alphabet again.
  void resetOrder() => store.write({'order': <String>[]});

  /// Reset the order and bring hidden apps back; direct targets stay.
  void resetArrangement() =>
      store.write({'order': <String>[], 'hidden': <String>[]});

  /// Hide the app [key], or show it again.
  void hide(String key, {required bool hide}) => store.write({
    'hidden': [...hidden.where((k) => k != key), if (hide) key],
  });

  /// Keep what was changed on the pill [key]; nothing where [edit] is null.
  void storeEdit(String key, ShareEdit? edit) => store.write({
    'edits': _edits({...edits..remove(key), key: ?edit}),
  });

  /// Put [link] in the place of the one with the key [old], or before all
  /// others when that is null. Another destination is another key: its place
  /// and its edits go along, all in one write. False, with nothing written,
  /// when another pill has the destination already.
  bool save(String? old, ShareLink link, ShareEdit? edit) {
    final key = link.key;
    final now = links;
    if (key != old && now.any((l) => l.key == key)) return false;
    final at = now.indexWhere((l) => l.key == old);
    at < 0 ? now.add(link) : now[at] = link;
    store.write({
      'links': _links(now),
      'order': moved(order, old, key),
      'edits': _edits({
        ...edits
          ..remove(old)
          ..remove(key),
        key: ?edit,
      }),
    });
    return true;
  }

  /// Take [link] away, with its place and its edits.
  void remove(ShareLink link) => store.write({
    'links': _links(links.where((l) => l.key != link.key)),
    'order': [...order.where((k) => k != link.key)],
    'edits': _edits(edits..remove(link.key)),
  });

  /// Keep the order that is [shown].
  void keepOrder(List<String> shown) =>
      store.write({'order': merged(order, shown)});

  /// The [order] with [key] in the place of [old], or first where there was
  /// none.
  static List<String> moved(List<String> order, String? old, String key) {
    if (old == key) return order;
    final rest = order.where((k) => k != key);
    return old == null
        ? [key, ...rest]
        : [for (final k in rest) k == old ? key : k];
  }

  /// The order [before] with the pills that are [shown] now in theirs. Apps
  /// that do not take what is shared now stay behind the one they followed.
  static List<String> merged(List<String> before, List<String> shown) {
    final now = shown.toSet();
    final behind = <String?, List<String>>{};
    String? last;
    for (final key in before) {
      now.contains(key) ? last = key : (behind[last] ??= []).add(key);
    }
    return [
      ...?behind[null],
      for (final key in shown) ...[key, ...?behind[key]],
    ];
  }

  // ─── Who takes it ───

  /// Every pill for [content], in the order that is kept; a new app keeps to
  /// the alphabet behind those with a place. Icons are [size] pixels wide.
  Future<List<ShareTarget>> of(ShareContent content, int size) async {
    final raw = await _ask<List<Object?>>('targets', {
      ...content._map,
      'size': size,
    });
    final hide = hidden.toSet();
    final all = [
      for (final link in links) await target(link, size),
      for (final app in raw ?? const [])
        if (app is Map && !hide.contains(app['key']))
          ShareTarget(
            '${app['key']}',
            '${app['label']}',
            app['icon'] as Uint8List?,
          ),
    ];
    final places = {for (final (i, key) in order.indexed) key: i};
    final sorted = all.indexed.toList()
      ..sort((a, b) {
        int place((int, ShareTarget) t) =>
            places[t.$2.key] ?? places.length + t.$1;
        return place(a).compareTo(place(b));
      });
    return [for (final (_, target) in sorted) target];
  }

  /// The pill of a direct target.
  Future<ShareTarget> target(ShareLink link, int size) async => ShareTarget(
    link.key,
    link.name,
    await appIcon(link.app, size),
    link: link,
  );

  /// The name of a hidden app; its address where it is no longer there.
  Future<String> label(String key) async =>
      edits[key]?.name ?? await _ask<String>('label', {'key': key}) ?? key;

  /// The icon of an app, [size] pixels wide.
  static Future<Uint8List?> appIcon(String app, int size) =>
      _ask<Uint8List>('appIcon', {'app': app, 'size': size});

  /// The middle square of the picture at [path] as a small PNG.
  static Future<Uint8List?> picture(String path) =>
      _ask<Uint8List>('picture', {'path': path});

  static Future<List<(String, String)>> _named(
    String method,
    String id,
    String name,
  ) async => [
    for (final app in await _ask<List<Object?>>(method) ?? const [])
      if (app is Map) ('${app[id]}', '${app[name]}'),
  ];

  /// The apps that have places of their own to offer: ID and name.
  static Future<List<(String, String)>> offering() =>
      _named('offering', 'app', 'label');

  /// Every installed app that has an icon: ID and name.
  static Future<List<(String, String)>> apps() => _named('apps', 'id', 'name');

  /// Ask [app] to let one of its destinations be chosen, with [present]
  /// marked; null when nothing was. Throws a [PlatformException] when the app
  /// is gone. The destination is called [unnamed] where it has no name.
  static Future<PickedDestination?> pick(
    String app,
    String? present, {
    required String unnamed,
  }) async {
    final picked = await _ask<Map<Object?, Object?>>('pick', {
      'app': app,
      'destination': present,
    });
    if (picked == null) return null;
    final label = '${picked['label'] ?? ''}'.trim();
    final picture = picked['picture'] as Uint8List?;
    return (
      link: ShareLink(
        app,
        '${picked['destination']}',
        label.isEmpty ? unnamed : label,
        picture == null ? null : base64Encode(picture),
      ),
      protected: picked['protected'] == true,
    );
  }

  /// Hand [content] to [target]. Null where all went well, else `gone` or
  /// `failed`. A text that has to travel as a file is called [name].
  static Future<String?> send(
    ShareContent content,
    ShareTarget target, {
    required String name,
  }) => _ask<String>('send', {
    ...content._map,
    if (target.link case final link?) ...{
      'app': link.app,
      'destination': link.destination,
      'name': name,
    } else
      'key': target.key,
  });
}
