import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/src/utils/components/share_editor.dart';
import 'package:shiroikumanojisho/src/utils/components/share_pill.dart';
import 'package:shiroikumanojisho/src/utils/misc/share_targets.dart';
import 'package:shiroikumanojisho/utils.dart';

/// Share a [text], or the file at [path], through the app's own dialog.
/// Nothing else in the app starts a share.
Future<void> share(
  BuildContext context, {
  String? text,
  String? subject,
  String? path,
  String? mime,
}) async {
  if ((text ?? '').trim().isEmpty && path == null) return;
  final content = ShareContent(
    text: text,
    subject: subject,
    path: path,
    mime: mime,
  );
  final theme = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(appProvider).uiTheme;
  final target = await showShareDialog(
    context,
    content,
    ShareTargets(theme.shareStore),
  );
  if (target == null) return;
  final problem = await ShareTargets.send(content, target, name: '白い熊 辞書');
  if (problem != null) {
    await Fluttertoast.showToast(
      msg: problem == 'gone' ? t.sd_app_gone : t.sd_failed,
    );
  }
}

/// Ask who takes [content]; null when the dialog was left.
Future<ShareTarget?> showShareDialog(
  BuildContext context,
  ShareContent content,
  ShareTargets targets,
) => showGeneralDialog<ShareTarget>(
  context: context,
  barrierDismissible: true,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  transitionDuration: const Duration(milliseconds: 120),
  transitionBuilder: (_, shown, _, child) =>
      FadeTransition(opacity: shown, child: child),
  pageBuilder: (_, _, _) => _ShareDialog(content, targets),
);

/// Every app that takes what is shared as an outlined pill with its own icon,
/// two beside each other from 600 dp on. Held and moved, a pill finds its
/// place, which is kept; held and let go, it shows its menu. “Add…” is always
/// the last. The list runs to the frame and fades where more follows; Cancel
/// and the count float over it.
class _ShareDialog extends StatefulWidget {
  const _ShareDialog(this.content, this.kept);

  final ShareContent content;
  final ShareTargets kept;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog>
    with SingleTickerProviderStateMixin {
  /// Above the first pill.
  static const double _top = 4;

  final ScrollController _scroll = ScrollController();
  final GlobalKey _content = GlobalKey();
  final GlobalKey _view = GlobalKey();
  late final Ticker _ticker;

  List<ShareTarget>? _targets;
  Map<String, ShareEdit> _edits = const {};
  bool _started = false;

  /// The pill that is held, where the finger is on the screen, and where in
  /// the pill it took hold.
  String? _held;
  Offset _finger = Offset.zero;
  Offset _grab = Offset.zero;
  bool _moved = false;

  // As the last frame laid it out.
  int _columns = 1;
  double _wide = 0;
  double _tall = 48;

  ShareTargets get _kept => widget.kept;

  int get _iconSize => (28 * MediaQuery.devicePixelRatioOf(context)).round();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onFrame);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final found = await _kept.of(widget.content, _iconSize);
    if (!mounted) return;
    setState(() {
      _targets = found;
      _edits = _kept.edits;
    });
  }

  // ─── Hold and move ───

  Offset _placeOf(int i) =>
      Offset(i % _columns * _wide, _top + i ~/ _columns * _tall);

  int? _indexAt(Offset at) {
    if (at.dx < 0 || at.dy < _top || at.dx >= _wide * _columns) return null;
    final i = (at.dy - _top) ~/ _tall * _columns + at.dx ~/ _wide;
    return i < _targets!.length ? i : null;
  }

  Offset _local(GlobalKey of) =>
      (of.currentContext!.findRenderObject()! as RenderBox).globalToLocal(
        _finger,
      );

  void _hold(LongPressStartDetails d) {
    final i = _indexAt(d.localPosition);
    if (i == null) return;
    holdTick();
    setState(() {
      _held = _targets![i].key;
      _finger = d.globalPosition;
      _grab = d.localPosition - _placeOf(i);
      _moved = false;
    });
    _ticker.start();
  }

  void _pull(LongPressMoveUpdateDetails d) {
    if (_held == null) return;
    setState(() {
      _finger = d.globalPosition;
      _moved = _moved || d.offsetFromOrigin.distance > kTouchSlop;
      _swap();
    });
  }

  /// Put the held pill in the place of the one it lies over.
  void _swap() {
    if (!_moved) return;
    final targets = _targets!;
    final from = targets.indexWhere((t) => t.key == _held);
    final to = _indexAt(_local(_content));
    if (to != null && to != from) targets.insert(to, targets.removeAt(from));
  }

  /// Near an end the list moves on under the held pill.
  void _onFrame(Duration _) {
    if (!_moved || !_scroll.hasClients) return;
    final y = _local(_view).dy;
    final by = y < 48
        ? -8.0
        : y > _scroll.position.viewportDimension - 48
        ? 8.0
        : 0.0;
    final to = (_scroll.offset + by).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    if (to == _scroll.offset) return;
    _scroll.jumpTo(to);
    setState(_swap);
  }

  void _let() {
    final held = _targets?.where((t) => t.key == _held).firstOrNull;
    if (held == null) return;
    _ticker.stop();
    setState(() => _held = null);
    _moved ? _keep() : _menu(held);
  }

  void _keep() => _kept.keepOrder([for (final t in _targets!) t.key]);

  void _move(ShareTarget target, int Function(int last) to) {
    setState(() {
      final targets = _targets!..remove(target);
      targets.insert(to(targets.length), target);
    });
    _keep();
  }

  // ─── What stands over the dialog ───

  /// A menu of full-width pills; each closes it before it does its work.
  Future<void> _showMenu(
    Widget title,
    List<(IconData, MenuRole?, String, bool, VoidCallback)> rows, {
    String? empty,
  }) => showDialog<void>(
    context: context,
    builder: (context) {
      final p = PillTheme.of(context);
      return PillDialog(
        title: title,
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (rows.isEmpty) Text(empty ?? ''),
                for (final (icon, role, label, opens, action) in rows)
                  PillRow(
                    icon: icon,
                    tint: p.role(role),
                    label: label,
                    opens: opens,
                    destructive: role == MenuRole.delete,
                    onTap: () {
                      Navigator.of(context).pop();
                      action();
                    },
                  ),
              ],
            ),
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
    },
  );

  void _menu(ShareTarget target) {
    final edit = _edits[target.key];
    final at = _targets!.indexOf(target);
    unawaited(
      _showMenu(
        Row(
          children: [
            SharePillIcon(target, edit),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                edit?.name ?? target.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        [
          (
            Icons.edit_rounded,
            MenuRole.contact,
            t.sd_edit,
            true,
            () => _edit(target),
          ),
          if (at > 0)
            (
              Icons.vertical_align_top_rounded,
              null,
              t.sd_to_top,
              false,
              () => _move(target, (_) => 0),
            ),
          if (at < _targets!.length - 1)
            (
              Icons.vertical_align_bottom_rounded,
              null,
              t.sd_to_bottom,
              false,
              () => _move(target, (last) => last),
            ),
          if (_kept.order.isNotEmpty)
            (
              Icons.restart_alt_rounded,
              MenuRole.call,
              t.sd_reset_order,
              false,
              () {
                _kept.resetOrder();
                _load();
              },
            ),
          if (target.link case final link?)
            (
              Icons.delete_rounded,
              MenuRole.delete,
              t.sd_remove,
              false,
              () {
                _kept.remove(link);
                _load();
              },
            )
          else
            (
              Icons.visibility_off_rounded,
              MenuRole.block,
              t.sd_hide,
              false,
              () {
                _kept.hide(target.key, hide: true);
                _load();
              },
            ),
        ],
      ),
    );
  }

  Future<void> _edit(ShareTarget target, {bool isNew = false}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => ShareEditor(target, _kept, isNew: isNew),
    );
    if (saved ?? false) await _load();
  }

  Future<void> _add() async {
    final offering = await ShareTargets.offering();
    if (!mounted) return;
    final hidden = _kept.hidden;
    await _showMenu(Text(t.sd_add_title), [
      for (final (app, label) in offering)
        (
          Icons.add_circle_outline_rounded,
          MenuRole.share,
          t.sd_target_in(app: label),
          true,
          () => _pick(app),
        ),
      if (hidden.isNotEmpty)
        (
          Icons.visibility_rounded,
          MenuRole.view,
          t.sd_hidden(n: hidden.length),
          true,
          () => _showHidden(hidden),
        ),
    ], empty: t.sd_nothing_to_add);
  }

  Future<void> _showHidden(List<String> hidden) async {
    final names = [for (final key in hidden) await _kept.label(key)];
    if (!mounted) return;
    await _showMenu(Text(t.sd_hidden_title), [
      for (final (i, key) in hidden.indexed)
        (
          Icons.visibility_rounded,
          MenuRole.view,
          names[i],
          false,
          () {
            _kept.hide(key, hide: false);
            _load();
          },
        ),
    ]);
  }

  Future<void> _pick(String app) async {
    final PickedDestination? picked;
    try {
      picked = await ShareTargets.pick(app, null, unnamed: t.sd_unnamed);
    } on PlatformException {
      await Fluttertoast.showToast(msg: t.sd_app_gone);
      return;
    }
    if (picked == null || !mounted) return;
    final link = picked.link;
    if (_kept.links.any((l) => l.key == link.key)) {
      await Fluttertoast.showToast(msg: t.sd_exists);
    } else if (picked.protected) {
      // Nothing of a protected contact is kept before it was looked at.
      final target = await _kept.target(link, _iconSize);
      if (mounted) await _edit(target, isNew: true);
    } else {
      _kept.save(null, link, null);
      await _load();
    }
  }

  // ─── The panel ───

  @override
  Widget build(BuildContext context) {
    final targets = _targets;
    // Names and icons of some thirty apps are read first.
    if (targets == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final p = PillTheme.of(context);
    final shape =
        theme.dialogTheme.shape ??
        RoundedRectangleBorder(
          side: BorderSide(color: p.frame, width: 3),
          borderRadius: BorderRadius.circular(24),
        );
    final frame = shape is OutlinedBorder ? shape.side.width : 0.0;
    _columns = MediaQuery.sizeOf(context).width >= 600 ? 2 : 1;
    final title =
        theme.dialogTheme.titleTextStyle ??
        theme.textTheme.titleLarge ??
        const TextStyle(fontSize: 22);

    return SafeArea(
      minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: _columns == 2 ? 620 : 420),
          child: Material(
            color: p.background,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: EdgeInsets.all(frame),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.share_rounded,
                          color: p.role(MenuRole.share),
                          size: (title.fontSize ?? 22) * 1.2,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(t.share, style: title),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(child: _list(p, targets, frame)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _list(PillTheme p, List<ShareTarget> targets, double frame) {
    final side = math.max(0.0, 13 - frame);
    final line = MediaQuery.textScalerOf(context).scale(16) * 1.5;
    _tall = math.max(42.0, math.max(28.0, line) + 14) + 6;
    final bottom = IconPill.heightFor(context, 16) + 10;
    final lines = (targets.length + _columns) ~/ _columns;

    return LayoutBuilder(
      builder: (context, room) {
        _wide = (room.maxWidth - 2 * side) / _columns;
        // Count and fades need the size of the list, which is known only
        // once it is laid out.
        return NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            if (mounted) setState(() {});
            return false;
          },
          child: ScrollGrip(
            controller: _scroll,
            color: dialogColor(context, DialogRole.shareGrip),
            line: dialogColor(context, DialogRole.shareLine),
            inset: 3,
            child: Stack(
              children: [
                ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  child: SingleChildScrollView(
                    key: _view,
                    controller: _scroll,
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: GestureDetector(
                      onLongPressStart: _hold,
                      onLongPressMoveUpdate: _pull,
                      onLongPressEnd: (_) => _let(),
                      child: SizedBox(
                        key: _content,
                        height: _top + lines * _tall + bottom,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: _pills(targets),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ListenableBuilder(
                      listenable: _scroll,
                      builder: (_, _) => _fades(p),
                    ),
                  ),
                ),
                Positioned(
                  right: math.max(0, 16 - frame),
                  bottom: math.max(0, 8 - frame),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListenableBuilder(
                        listenable: _scroll,
                        builder: (_, _) => _count(targets.length),
                      ),
                      DecoratedBox(
                        decoration: ShapeDecoration(
                          color: p.background,
                          shape: const StadiumBorder(),
                        ),
                        child: IconPill(
                          label: t.cancel,
                          fontSize: 16,
                          onTap: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _pills(List<ShareTarget> targets) {
    Widget at(Offset place, Widget pill, {Key? key, bool held = false}) =>
        AnimatedPositioned(
          key: key,
          duration: held ? Duration.zero : const Duration(milliseconds: 180),
          left: place.dx,
          top: place.dy,
          width: _wide,
          height: _tall,
          child: Padding(padding: const EdgeInsets.all(3), child: pill),
        );

    Widget? above;
    final out = <Widget>[];
    for (final (i, target) in targets.indexed) {
      final held = target.key == _held;
      final pill = at(
        held && _moved ? _local(_content) - _grab : _placeOf(i),
        Semantics(
          button: true,
          onLongPressHint: t.sd_menu,
          onLongPress: () => _menu(target),
          child: SharePill.of(
            target,
            _edits[target.key],
            thick: held,
            onTap: () => Navigator.of(context).pop(target),
          ),
        ),
        key: ValueKey(target.key),
        held: held && _moved,
      );
      held ? above = pill : out.add(pill);
    }
    return [
      ...out,
      at(
        _placeOf(targets.length),
        SharePill(
          label: t.sd_add,
          icon: Icon(
            Icons.add_circle_outline_rounded,
            size: 28,
            color: PillTheme.of(context).role(MenuRole.share),
          ),
          opens: true,
          onTap: _add,
        ),
        key: const ValueKey('\nadd'),
      ),
      ?above,
    ];
  }

  bool get _laidOut =>
      _scroll.hasClients && _scroll.position.hasContentDimensions;

  /// The list comes out of the ground and goes back into it, wherever more of
  /// it follows.
  Widget _fades(PillTheme p) {
    if (!_laidOut) return const SizedBox.shrink();
    final above = _scroll.offset;
    final below = _scroll.position.maxScrollExtent - above;
    Widget fade(double tall, double more, Alignment from, Alignment to) =>
        Container(
          height: tall,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: from,
              end: to,
              colors: [
                p.background.withValues(alpha: (more / tall).clamp(0, 1)),
                p.background.withValues(alpha: 0),
              ],
            ),
          ),
        );
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: fade(48, above, Alignment.topCenter, Alignment.bottomCenter),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: fade(80, below, Alignment.bottomCenter, Alignment.topCenter),
        ),
      ],
    );
  }

  /// How far one is in the list: bare digits, never in a frame, their middle
  /// level with the top edge of Cancel.
  Widget _count(int all) {
    if (!_laidOut || _scroll.position.maxScrollExtent <= 0) {
      return const SizedBox.shrink();
    }
    final end = _scroll.offset + _scroll.position.viewportDimension - _top;
    final seen = math.min((end / _tall).ceil() * _columns, all);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: FractionalTranslation(
        translation: const Offset(0, -0.5),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: dialogColor(context, DialogRole.countGround),
                blurRadius: 11,
                spreadRadius: 3,
              ),
            ],
          ),
          child: Text(
            '$seen/$all',
            style: TextStyle(
              color: dialogColor(context, DialogRole.countText),
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}
