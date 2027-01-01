import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:shiroikumanojisho/src/utils/components/share_pill.dart';
import 'package:shiroikumanojisho/src/utils/misc/share_targets.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The editor of a pill of the share dialog, an app or a direct target:
/// everything open, nothing behind a further tap. It opens by itself, on a
/// target that [isNew], when the app that was asked for a destination says
/// that it is a protected one. Nothing is written before Save. It is popped
/// with true when something was.
class ShareEditor extends StatefulWidget {
  /// Edit [target], kept in [kept].
  const ShareEditor(this.target, this.kept, {required this.isNew, super.key});

  /// The pill.
  final ShareTarget target;

  /// Where the pills are kept.
  final ShareTargets kept;

  /// Whether the pill is not kept yet.
  final bool isNew;

  @override
  State<ShareEditor> createState() => _ShareEditorState();
}

class _ShareEditorState extends State<ShareEditor> {
  late final ShareEdit? _before = widget.isNew
      ? null
      : widget.kept.edits[widget.target.key];
  late ShareTarget _target = widget.target;
  late bool _warned = widget.isNew;
  late final TextEditingController _name = TextEditingController(
    text: _before?.name ?? _target.label,
  );
  late String? _icon = _before?.icon;
  late String? _picture = _before?.picture;
  late bool _ofApp = _before?.ofApp ?? false;
  late int? _color = _before?.color;
  late bool _frame = _before?.frame ?? false;
  late bool _text = _before?.text ?? false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// What differs from the pill as it is by itself, with [color] in use.
  ShareEdit _with(int? color) {
    final name = _name.text.trim();
    return ShareEdit(
      name: name.isEmpty || name == _target.label ? null : name,
      icon: _icon,
      picture: _picture,
      ofApp: _ofApp,
      color: color,
      frame: color != null && _frame,
      text: color != null && _text,
    );
  }

  ShareEdit get _edit => _with(_color);

  void _save() {
    final edit = _edit.changed ? _edit : null;
    final link = _target.link;
    if (link == null) {
      widget.kept.storeEdit(_target.key, edit);
    } else if (!widget.kept.save(
      widget.isNew ? null : widget.target.key,
      link,
      edit,
    )) {
      unawaited(Fluttertoast.showToast(msg: t.sd_exists));
      return;
    }
    Navigator.of(context).pop(true);
  }

  void _reset() => setState(() {
    _name.text = _target.label;
    _icon = null;
    _picture = null;
    _ofApp = false;
    _color = null;
    _frame = false;
    _text = false;
  });

  Future<void> _sendTo(ShareLink old) async {
    final PickedDestination? picked;
    try {
      picked = await ShareTargets.pick(
        old.app,
        old.destination,
        unnamed: t.sd_unnamed,
      );
    } on PlatformException {
      await Fluttertoast.showToast(msg: t.sd_app_gone);
      return;
    }
    if (picked == null || !mounted) return;
    final link = picked.link;
    if (link.key != widget.target.key &&
        widget.kept.links.any((l) => l.key == link.key)) {
      await Fluttertoast.showToast(msg: t.sd_exists);
      return;
    }
    setState(() {
      // A name of one's own stays, the name of the old destination does not.
      if (_edit.name == null) _name.text = link.name;
      _target = ShareTarget(link.key, link.name, _target.icon, link: link);
      _warned = picked!.protected;
    });
  }

  void _take(Uint8List? made, {required bool ofApp}) {
    if (!mounted) return;
    if (made == null) {
      unawaited(Fluttertoast.showToast(msg: t.sd_picture_unread));
      return;
    }
    setState(() {
      _picture = base64Encode(made);
      _ofApp = ofApp;
      _icon = null;
    });
  }

  Future<void> _appIcon() async {
    final app = await showDialog<String>(
      context: context,
      builder: (_) => const AppIconDialog(),
    );
    if (app != null) _take(await ShareTargets.appIcon(app, 96), ofApp: true);
  }

  Future<void> _ownPicture() async {
    final file = await FileChoice.open(
      context,
      what: t.fd_kind_picture,
      endings: FileChoice.pictures,
      pictures: true,
    );
    if (file != null) _take(await ShareTargets.picture(file), ofApp: false);
  }

  Future<void> _otherColor() async {
    final color = await showDialog<int>(
      context: context,
      builder: (_) => ShareColorDialog(
        color: _color ?? PillTheme.of(context).label.toARGB32(),
        preview: (color) =>
            SharePill.of(_target, _with(color), thick: true, fills: false),
      ),
    );
    if (color != null && mounted) setState(() => _color = color);
  }

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    Widget caption(String text) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(text, style: TextStyle(color: p.note, fontSize: 13)),
    );
    final caution = dialogColor(context, DialogRole.shareCaution);

    return PillDialog(
      title: Row(
        children: [
          Icon(Icons.edit_rounded, color: p.role(MenuRole.contact)),
          const SizedBox(width: 10),
          Expanded(child: Text(t.sd_editor)),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_warned)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: caution, width: 1.25),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outlined, size: 18, color: caution),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          t.sd_protected,
                          style: TextStyle(color: caution, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              // The pill as it will be.
              SharePill.of(_target, _edit, thick: true, fills: false),
              if (_target.link case final link?) ...[
                caption(t.sd_send_to),
                IconPill(
                  label: link.name,
                  picture: _target.icon == null
                      ? null
                      : shareIcon(_target.icon!),
                  icon: Icons.share_rounded,
                  opens: true,
                  fontSize: 15,
                  onTap: () => _sendTo(link),
                ),
              ],
              caption(t.sd_name),
              TextField(
                controller: _name,
                decoration: InputDecoration(hintText: _target.label),
                onChanged: (_) => setState(() {}),
              ),
              caption(t.sd_icon),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _Tile(
                    label: _target.label,
                    chosen: _icon == null && _picture == null,
                    onTap: () => setState(() {
                      _icon = null;
                      _picture = null;
                    }),
                    child: ShareOwnIcon(_target, size: 26),
                  ),
                  for (final (i, MapEntry(:key, :value))
                      in shareGlyphs.entries.indexed)
                    _Tile(
                      label: t.sd_icon_number(n: i + 1),
                      chosen: _icon == key && _picture == null,
                      onTap: () => setState(() {
                        _icon = key;
                        _picture = null;
                      }),
                      child: Icon(
                        value,
                        size: 26,
                        color: _color == null ? p.label : Color(_color!),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final ofApp in const [true, false])
                    IconPill(
                      label: ofApp ? t.sd_app_icon : t.sd_picture,
                      icon: ofApp ? Icons.apps_rounded : Icons.image_rounded,
                      iconColor: dialogColor(
                        context,
                        ofApp ? DialogRole.foundApps : DialogRole.foundPictures,
                      ),
                      // The one in use shows what was chosen.
                      picture: _picture != null && _ofApp == ofApp
                          ? sharePicture(_picture!)
                          : null,
                      main: _picture != null && _ofApp == ofApp,
                      opens: true,
                      fontSize: 15,
                      onTap: ofApp ? _appIcon : _ownPicture,
                    ),
                ],
              ),
              caption(t.sd_color),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 6,
                  children: [
                    _OwnColors(
                      chosen: _color == null,
                      glyph: _icon != null,
                      onTap: () => setState(() => _color = null),
                    ),
                    for (final (i, color) in shareSwatches.indexed)
                      _Swatch(
                        label: t.sd_color_number(n: i + 1),
                        color: color,
                        chosen: _color == color,
                        onTap: () => setState(() => _color = color),
                      ),
                    // Any other colour; it shows the one in use when that is
                    // none of the swatches.
                    _Swatch(
                      label: t.sd_color_other,
                      color: shareSwatches.contains(_color) ? null : _color,
                      chosen: _color != null && !shareSwatches.contains(_color),
                      onTap: _otherColor,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _toggle(
                p,
                t.sd_color_frame,
                _frame,
                (on) => setState(() => _frame = on),
              ),
              _toggle(
                p,
                t.sd_color_text,
                _text,
                (on) => setState(() => _text = on),
              ),
            ],
          ),
        ),
      ),
      actions: [
        SizedBox(
          width: 560,
          // Reset stands at the left; where the line is too short, above.
          child: OverflowBar(
            alignment: _edit.changed
                ? MainAxisAlignment.spaceBetween
                : MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              if (_edit.changed) IconPill(label: t.sd_reset, onTap: _reset),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  IconPill(
                    label: t.cancel,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  IconPill(
                    label: widget.isNew ? t.sd_editor_add : t.sd_save,
                    main: true,
                    onTap: _save,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// What else the colour goes to; without one it stands back.
  Widget _toggle(
    PillTheme p,
    String label,
    bool on,
    ValueChanged<bool> onChanged,
  ) {
    final enabled = _color != null;
    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: InkWell(
        onTap: enabled ? () => onChanged(!on) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              PillSwitch(value: on, onChanged: enabled ? onChanged : null),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(color: p.label, fontSize: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One icon to choose; the chosen one has the thick frame.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.chosen,
    required this.onTap,
    required this.child,
  });

  final String label;
  final bool chosen;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(10);
    return Semantics(
      button: true,
      selected: chosen,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: corners,
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(
              color: chosen
                  ? PillTheme.of(context).frame
                  : dialogColor(context, DialogRole.shareTile),
              width: chosen ? 3 : 1,
            ),
            borderRadius: corners,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// One colour to choose; the chosen one has a ring around it with the ground
/// between, so that yellow shows it too. Without a colour it is “…”.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.color,
    required this.chosen,
    required this.onTap,
    this.size = 34,
  });

  final String label;
  final int? color;
  final bool chosen;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    return Semantics(
      button: true,
      selected: chosen,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: size / 2,
        child: Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(chosen ? 5 : 0),
          foregroundDecoration: chosen
              ? BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: p.frame, width: 3),
                )
              : null,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color == null ? null : Color(color!),
              border: Border.all(
                color: dialogColor(context, DialogRole.shareTile),
              ),
            ),
            child: color == null
                ? ExcludeSemantics(
                    child: Text(
                      '…',
                      style: TextStyle(color: p.label, fontSize: 16),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// The colours the icon has by itself.
class _OwnColors extends StatelessWidget {
  const _OwnColors({
    required this.chosen,
    required this.glyph,
    required this.onTap,
  });

  final bool chosen;
  final bool glyph;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    return Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Container(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
          decoration: ShapeDecoration(
            shape: StadiumBorder(
              side: BorderSide(
                color: p.frame,
                width: chosen ? kPillMainWidth : kPillRegularWidth,
              ),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: glyph ? p.label : null,
                  gradient: glyph
                      ? null
                      : LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            for (final role in const [
                              DialogRole.searchName,
                              DialogRole.searchRegex,
                              DialogRole.searchTags,
                              DialogRole.searchHow,
                            ])
                              dialogColor(context, role),
                          ],
                        ),
                  border: Border.all(
                    color: dialogColor(context, DialogRole.shareTile),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                t.sd_own_colors,
                style: TextStyle(
                  color: p.label,
                  fontSize: 14,
                  fontWeight: chosen ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Any colour: the pill as it will look, which follows every movement, the
/// swatches, a slider each for red, green and blue, and the hex field. It is
/// popped with the colour, or null.
class ShareColorDialog extends StatefulWidget {
  /// Begin with [color].
  const ShareColorDialog({
    required this.color,
    required this.preview,
    super.key,
  });

  /// The colour it begins with.
  final int color;

  /// Draws the pill in a colour.
  final Widget Function(int color) preview;

  @override
  State<ShareColorDialog> createState() => _ShareColorDialogState();
}

class _ShareColorDialogState extends State<ShareColorDialog> {
  late int _color = widget.color | 0xFF000000;
  late final TextEditingController _hex = TextEditingController(
    text: _hexOf(_color),
  );

  static String _hexOf(int color) =>
      '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _take(int color) => setState(() {
    _color = color;
    _hex.text = _hexOf(color);
  });

  void _type(String text) {
    final hex = text.replaceAll('#', '').trim();
    final color = hex.length == 6 ? int.tryParse(hex, radix: 16) : null;
    if (color != null) setState(() => _color = color | 0xFF000000);
  }

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final style = TextStyle(color: p.label, fontSize: 15);
    return PillDialog(
      title: Text(t.sd_color_pick),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.preview(_color),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final (i, color) in shareSwatches.indexed)
                          _Swatch(
                            label: t.sd_color_number(n: i + 1),
                            color: color,
                            chosen: _color == color,
                            size: 40,
                            onTap: () => _take(color),
                          ),
                      ],
                    ),
                    for (final (label, shift) in [
                      (t.sd_color_red, 16),
                      (t.sd_color_green, 8),
                      (t.sd_color_blue, 0),
                    ])
                      Row(
                        children: [
                          SizedBox(width: 44, child: Text(label, style: style)),
                          Expanded(
                            child: Slider(
                              value: (_color >> shift & 0xFF).toDouble(),
                              max: 255,
                              activeColor: Color(0xFF000000 | 0xFF << shift),
                              inactiveColor: p.switchOff,
                              semanticFormatterCallback: (v) =>
                                  '$label ${v.round()}',
                              onChanged: (v) => _take(
                                _color & ~(0xFF << shift) | v.round() << shift,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 32,
                            child: Text(
                              '${_color >> shift & 0xFF}',
                              textAlign: TextAlign.end,
                              style: style,
                            ),
                          ),
                        ],
                      ),
                    TextField(
                      controller: _hex,
                      decoration: InputDecoration(labelText: t.sd_color_hex),
                      onChanged: _type,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        IconPill(label: t.cancel, onTap: () => Navigator.of(context).pop()),
        IconPill(
          label: t.sd_save,
          main: true,
          onTap: () => Navigator.of(context).pop(_color),
        ),
      ],
    );
  }
}

/// The installed apps, searched by name or app ID; a tap hands over the ID.
class AppIconDialog extends StatefulWidget {
  /// Create the list.
  const AppIconDialog({super.key});

  @override
  State<AppIconDialog> createState() => _AppIconDialogState();
}

class _AppIconDialogState extends State<AppIconDialog> {
  final TextEditingController _query = TextEditingController();
  List<(String, String)>? _apps;
  bool _sisters = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      ShareTargets.apps().then((apps) {
        if (mounted) setState(() => _apps = apps);
      }),
    );
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final word = _query.text.trim().toLowerCase();
    final found = [
      for (final app in _apps ?? const <(String, String)>[])
        if ((!_sisters || app.$1.startsWith('shiroikuma.')) &&
            (app.$1.toLowerCase().contains(word) ||
                app.$2.toLowerCase().contains(word)))
          app,
    ];
    return PillDialog(
      title: Row(
        children: [
          Icon(
            Icons.apps_rounded,
            color: dialogColor(context, DialogRole.foundApps),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(t.sd_app_icon_title)),
        ],
      ),
      content: SizedBox(
        width: 620,
        height: double.maxFinite,
        child: Column(
          children: [
            Row(
              children: [
                Semantics(
                  button: true,
                  selected: _sisters,
                  child: InkResponse(
                    onTap: () => setState(() => _sisters = !_sisters),
                    radius: 20,
                    child: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: p.frame,
                          width: _sisters ? kPillMainWidth : kPillRegularWidth,
                        ),
                        color: p.background,
                        boxShadow: [
                          if (_sisters && p.filterGlow > 0)
                            BoxShadow(color: p.frame, blurRadius: p.filterGlow),
                        ],
                      ),
                      child: Text(
                        '族',
                        style: TextStyle(
                          color: p.label,
                          fontSize: 18,
                          height: 1,
                          fontWeight: _sisters
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilterSearchField(
                    controller: _query,
                    hint: t.sd_app_icon_hint,
                    found: found.length,
                    total: _apps?.length ?? 0,
                    onChanged: (_) => setState(() {}),
                    onClearAll: () => setState(() {
                      _query.clear();
                      _sisters = false;
                    }),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: found.isEmpty
                  ? Align(
                      alignment: Alignment.topLeft,
                      child: Text(
                        _apps == null ? t.fd_reading : t.sd_app_icon_none,
                        style: TextStyle(color: p.note, fontSize: 15),
                      ),
                    )
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (_, i) =>
                          _AppRow(found[i], key: ValueKey(found[i].$1)),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        IconPill(
          label: t.cancel,
          icon: Icons.close_rounded,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// An app with its icon, which is read when the row comes into sight.
class _AppRow extends StatefulWidget {
  const _AppRow(this.app, {super.key});

  final (String, String) app;

  @override
  State<_AppRow> createState() => _AppRowState();
}

class _AppRowState extends State<_AppRow> {
  late final Future<Uint8List?> _icon = ShareTargets.appIcon(widget.app.$1, 96);

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final (id, name) = widget.app;
    return InkWell(
      onTap: () => Navigator.of(context).pop(id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              height: 32,
              child: FutureBuilder(
                future: _icon,
                builder: (_, icon) => icon.data == null
                    ? const SizedBox.shrink()
                    : Image(image: shareIcon(icon.data!)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: p.label,
                      fontSize: 16,
                      height: 1.25,
                    ),
                  ),
                  CutText(
                    id,
                    style: TextStyle(color: p.note, fontSize: 13, height: 1.25),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
