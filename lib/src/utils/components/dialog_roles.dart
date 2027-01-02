import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';
import 'package:shiroikumanojisho/src/utils/components/pills.dart';

const Color _orange = Color(0xFFFF8000);
const Color _lightBlue = Color(0xFF00B0FF);
const Color _heavyBlue = Color(0xFF0066FF);
const Color _rose = Color(0xFFFF3D7F);

/// The colours of the file dialog and of the share dialog, each settable on
/// the UI page. What has no colour of its own by its meaning follows the
/// theme until it is set. The names are stored: never rename them.
enum DialogRole {
  /// The app around the file dialog.
  fileSurround,

  /// The icon of saving.
  fileSave,

  /// The icon of opening a file.
  fileOpen,

  /// Directories.
  fileDirectory,

  /// The icon of a file name.
  fileName,

  /// The frames of the path and of the list.
  fileBoxFrame,

  /// The frame of a marked file.
  fileMark,

  /// Files that cannot be taken.
  fileBack,

  /// The tools of the list.
  fileTool,

  /// The line between two entries.
  fileRowLine,

  /// The scroll grip of the list.
  fileGrip,

  /// The sign of the search by name.
  searchName,

  /// The sign of the tags, and the tags.
  searchTags,

  /// The sign of the regular expression.
  searchRegex,

  /// The book of “How to search”.
  searchHow,

  /// The heading of the kinds.
  foundKinds,

  /// Codes.
  foundCodes,

  /// Years.
  foundYears,

  /// Found directories.
  foundDirectories,

  /// Found pictures.
  foundPictures,

  /// Found videos.
  foundVideos,

  /// Found sound.
  foundAudio,

  /// Found documents.
  foundDocuments,

  /// Found archives.
  foundArchives,

  /// Found packages.
  foundApps,

  /// All else that was found.
  foundOther,

  /// The scroll grip of the share dialog.
  shareGrip,

  /// The line behind that grip.
  shareLine,

  /// The frame of icons and colours to choose.
  shareTile,

  /// The note on a protected contact.
  shareCaution,

  /// The digits of a floating count.
  countText,

  /// The ground of a floating count.
  countGround;

  /// Whether the role belongs to the share dialog.
  bool get ofShare => index >= shareGrip.index;

  /// The colour while none is set.
  Color fallback(PillTheme p) => switch (this) {
    fileSurround => p.background.withValues(alpha: 0.7),
    fileSave ||
    searchRegex ||
    foundYears ||
    foundAudio ||
    shareCaution => _orange,
    fileOpen || fileName || searchTags || foundPictures => _lightBlue,
    fileDirectory || searchHow || foundKinds => _heavyBlue,
    searchName || foundVideos => _rose,
    shareLine || shareTile => p.divider,
    fileBoxFrame || fileMark || fileTool || fileGrip || shareGrip => p.frame,
    foundCodes || foundDocuments => p.label,
    fileBack || foundArchives => p.switchOff,
    fileRowLine => Color.lerp(p.background, p.frame, 0.3)!,
    foundDirectories => const Color(0xFFFFFFFF),
    foundApps => p.role(MenuRole.delete),
    foundOther => const Color(0xFF9E9E9E),
    countText => p.note,
    countGround => p.background,
  };

  /// The name on the UI page.
  String get label => switch (this) {
    fileSurround => t.dialog_role_file_surround,
    fileSave => t.dialog_role_file_save,
    fileOpen => t.dialog_role_file_open,
    fileDirectory => t.dialog_role_file_directory,
    fileName => t.dialog_role_file_name,
    fileBoxFrame => t.dialog_role_file_box_frame,
    fileMark => t.dialog_role_file_mark,
    fileBack => t.dialog_role_file_back,
    fileTool => t.dialog_role_file_tool,
    fileRowLine => t.dialog_role_file_row_line,
    fileGrip => t.dialog_role_file_grip,
    searchName => t.dialog_role_search_name,
    searchTags => t.dialog_role_search_tags,
    searchRegex => t.dialog_role_search_regex,
    searchHow => t.dialog_role_search_how,
    foundKinds => t.dialog_role_found_kinds,
    foundCodes => t.dialog_role_found_codes,
    foundYears => t.dialog_role_found_years,
    foundDirectories => t.dialog_role_found_directories,
    foundPictures => t.dialog_role_found_pictures,
    foundVideos => t.dialog_role_found_videos,
    foundAudio => t.dialog_role_found_audio,
    foundDocuments => t.dialog_role_found_documents,
    foundArchives => t.dialog_role_found_archives,
    foundApps => t.dialog_role_found_apps,
    foundOther => t.dialog_role_found_other,
    shareGrip => t.dialog_role_share_grip,
    shareLine => t.dialog_role_share_line,
    shareTile => t.dialog_role_share_tile,
    shareCaution => t.dialog_role_share_caution,
    countText => t.dialog_role_count_text,
    countGround => t.dialog_role_count_ground,
  };
}

/// The colours set for [DialogRole]s, carried by the theme.
@immutable
class DialogColors extends ThemeExtension<DialogColors> {
  /// Carry the colours that were [set].
  const DialogColors(this.set);

  /// Only what was set on the UI page.
  final Map<DialogRole, Color> set;

  @override
  DialogColors copyWith() => this;

  @override
  DialogColors lerp(ThemeExtension<DialogColors>? other, double t) =>
      other is DialogColors && t >= 0.5 ? other : this;
}

/// The colour of [role] in the surrounding theme.
Color dialogColor(BuildContext context, DialogRole role) =>
    Theme.of(context).extension<DialogColors>()?.set[role] ??
    role.fallback(PillTheme.of(context));

/// Where a dialog keeps what it remembers. The values travel in the export.
class DialogStore {
  /// Read and write through [read] and [write].
  const DialogStore({required this.read, required this.write});

  /// Reads a stored value, or null.
  final Object? Function(String key) read;

  /// Stores several values at once.
  final void Function(Map<String, Object> values) write;

  /// A stored list of texts.
  List<String> list(String key) {
    final raw = read(key);
    return raw is List ? [for (final e in raw) '$e'] : const [];
  }
}

/// A list with the grip of one that does not fit, on a thin line at the right
/// edge. Only the grip is dragged; every other touch goes to the list.
class ScrollGrip extends StatefulWidget {
  /// Put the grip over [child], which [controller] scrolls.
  const ScrollGrip({
    required this.controller,
    required this.color,
    required this.line,
    required this.child,
    this.inset = 0,
    super.key,
  });

  /// The list's controller.
  final ScrollController controller;

  /// The colour of the grip.
  final Color color;

  /// The colour of the line behind it.
  final Color line;

  /// The gap between the grip and the right edge.
  final double inset;

  /// The list, and what lies over it.
  final Widget child;

  @override
  State<ScrollGrip> createState() => _ScrollGripState();
}

class _ScrollGripState extends State<ScrollGrip> {
  /// Where the grip is held, 0 to 1; null while it is not.
  double? _held;

  @override
  Widget build(BuildContext context) =>
      // The list tells its size only once it is laid out.
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          if (mounted) setState(() {});
          return false;
        },
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned(
              top: 0,
              bottom: 0,
              right: widget.inset,
              width: 20,
              child: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => _grip(),
              ),
            ),
          ],
        ),
      );

  Widget _grip() {
    final c = widget.controller;
    if (!c.hasClients || !c.position.hasContentDimensions) {
      return const SizedBox.shrink();
    }
    final all = c.position.maxScrollExtent;
    if (all <= 0) return const SizedBox.shrink();
    final tall = c.position.viewportDimension;
    final grip = math.min(72.0, tall / 3);
    final way = tall - grip;
    final held = _held;
    final top = way * (held ?? (c.offset / all).clamp(0.0, 1.0));
    return Stack(
      children: [
        Positioned(
          right: 2.5,
          top: 0,
          bottom: 0,
          width: 1.25,
          child: ColoredBox(color: widget.line),
        ),
        Positioned(
          right: 0,
          top: top,
          width: held == null ? 6 : 8,
          height: grip,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.color,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
        Positioned(
          right: 0,
          top: top - 10,
          width: 20,
          height: grip + 20,
          child: GestureDetector(
            key: const ValueKey('grip'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) =>
                setState(() => _held = (c.offset / all).clamp(0.0, 1.0)),
            onVerticalDragUpdate: (d) {
              final to = ((_held ?? 0) + d.delta.dy / way).clamp(0.0, 1.0);
              setState(() => _held = to);
              c.jumpTo(to * c.position.maxScrollExtent);
            },
            onVerticalDragEnd: (_) => setState(() => _held = null),
            onVerticalDragCancel: () => setState(() => _held = null),
          ),
        ),
      ],
    );
  }
}

/// A text of one line that is cut in its middle, or with [start] at its
/// beginning, where it does not fit.
class CutText extends StatelessWidget {
  /// Create the text.
  const CutText(
    this.text, {
    required this.style,
    this.start = false,
    super.key,
  });

  /// The text.
  final String text;

  /// Its style.
  final TextStyle style;

  /// Cut the beginning rather than the middle.
  final bool start;

  @override
  Widget build(BuildContext context) {
    final full = DefaultTextStyle.of(context).style.merge(style);
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, room) {
          final painter = TextPainter(
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 1,
          );
          bool fits(String s) {
            painter
              ..text = TextSpan(text: s, style: full)
              ..layout();
            return painter.width <= room.maxWidth;
          }

          var shown = text;
          if (!fits(text)) {
            final chars = text.characters.toList();
            String cut(int keep) {
              final head = start ? 0 : (keep + 1) ~/ 2;
              final tail = keep - head;
              return '${chars.take(head).join()}…'
                  '${chars.skip(chars.length - tail).join()}';
            }

            var low = 0;
            var high = chars.length - 1;
            while (low < high) {
              final mid = (low + high + 1) ~/ 2;
              fits(cut(mid)) ? low = mid : high = mid - 1;
            }
            shown = cut(low);
          }
          painter.dispose();
          return Text(shown, style: style, maxLines: 1, softWrap: false);
        },
      ),
    );
  }
}

/// A row of a menu: a pill as wide as the menu; the one in use has the thick
/// frame, bold words and a tick.
class PillRow extends StatelessWidget {
  /// Create the row.
  const PillRow({
    required this.icon,
    required this.tint,
    required this.label,
    required this.onTap,
    this.chosen = false,
    this.opens = false,
    this.destructive = false,
    this.below,
    super.key,
  });

  /// The icon at the left.
  final IconData icon;

  /// Its colour.
  final Color tint;

  /// What the row does.
  final String label;

  /// Does it.
  final VoidCallback onTap;

  /// Whether the row is the one in use.
  final bool chosen;

  /// Whether the row opens something.
  final bool opens;

  /// Whether the row deletes something.
  final bool destructive;

  /// A smaller line below the label, cut at its beginning.
  final String? below;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final red = destructive ? p.role(MenuRole.delete) : null;
    final ink = red ?? p.label;
    return Semantics(
      button: true,
      selected: chosen,
      child: Material(
        color: Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: red ?? p.frame,
            width: chosen ? kPillMainWidth : kPillRegularWidth,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 42),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                Icon(icon, size: 22, color: red ?? tint),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: chosen
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                      if (below != null)
                        CutText(
                          below!,
                          start: true,
                          style: TextStyle(
                            color: p.note,
                            fontSize: 12,
                            height: 1.25,
                          ),
                        ),
                    ],
                  ),
                ),
                if (opens) ...[
                  const SizedBox(width: 8),
                  Text('›', style: TextStyle(color: ink, fontSize: 16)),
                ],
                if (chosen) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_rounded, size: 20, color: ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
