import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/src/utils/components/pills.dart';
import 'package:shiroikumanojisho/src/utils/misc/share_targets.dart';

// How a pill of the share dialog looks: what it is by itself and what was
// changed on it, put together. The dialog, its menus and the editor draw from
// here.

/// The glyphs a pill can wear. The keys are the same in every 白い熊 app.
const Map<String, IconData> shareGlyphs = {
  'folder': Icons.folder_outlined,
  'move': Icons.drive_file_move_rounded,
  'send': Icons.send_rounded,
  'terminal': Icons.terminal_outlined,
  'movie': Icons.movie_rounded,
  'video': Icons.movie_outlined,
  'image': Icons.image_outlined,
  'camera': Icons.photo_camera_outlined,
  'audio': Icons.music_note_rounded,
  'book': Icons.book_rounded,
  'document': Icons.article_outlined,
  'archive': Icons.archive_rounded,
  'android': Icons.android_rounded,
  'download': Icons.file_download_outlined,
  'cloud': Icons.cloud_rounded,
  'computer': Icons.computer_outlined,
  'sd': Icons.sd_card_outlined,
  'lock': Icons.lock_outlined,
  'home': Icons.home_rounded,
  'work': Icons.work_rounded,
  'star': Icons.star_rounded,
  'heart': Icons.favorite_rounded,
  'bookmark': Icons.bookmark_rounded,
  'person': Icons.person_outlined,
  'bolt': Icons.bolt_rounded,
};

/// The colours the editor offers after the pill's own.
const List<int> shareSwatches = [
  0xFF3399FF, 0xFFFFFF00, 0xFF8C8C00, 0xFFFF2222, //
  0xFFFF8800, 0xFF33DD33, 0xFF00DDEE, 0xFFFFFFFF,
];

final Map<String, MemoryImage> _pictures = {};

/// The picture kept as [png] in Base64. One object for each, so that it is
/// decoded once.
MemoryImage sharePicture(String png) =>
    _pictures[png] ??= MemoryImage(base64Decode(png));

final Expando<MemoryImage> _icons = Expando();

/// The icon in [bytes], decoded once.
MemoryImage shareIcon(Uint8List bytes) => _icons[bytes] ??= MemoryImage(bytes);

/// What the pill wears by itself: the picture its destination came with, else
/// the icon of the app. Never tinted.
class ShareOwnIcon extends StatelessWidget {
  /// Create the icon of [target].
  const ShareOwnIcon(this.target, {required this.size, super.key});

  /// The pill.
  final ShareTarget target;

  /// How large it is.
  final double size;

  @override
  Widget build(BuildContext context) {
    final picture = target.link?.picture;
    final icon = target.icon;
    final image = picture != null
        ? sharePicture(picture)
        : icon != null
        ? shareIcon(icon)
        : null;
    return image == null
        ? Icon(
            Icons.share_rounded,
            size: size,
            color: PillTheme.of(context).label,
          )
        : Image(image: image, width: size, height: size);
  }
}

/// The icon of a pill. Where it is a glyph or a picture, the app's own small
/// icon stands at the lower right, so that it stays plain where the item goes.
class SharePillIcon extends StatelessWidget {
  /// Create the icon of [target] as [edit] changes it.
  const SharePillIcon(this.target, this.edit, {this.size = 28, super.key});

  /// The pill.
  final ShareTarget target;

  /// What was changed on it.
  final ShareEdit? edit;

  /// How large it is.
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final chosen = edit?.picture;
    final glyph = shareGlyphs[edit?.icon];
    final app = target.icon;
    final badged =
        app != null &&
        (chosen != null || glyph != null || target.link?.picture != null);
    // A little smaller than the place, so that the badge can stand out of it.
    final base = badged ? size * 0.86 : size;
    final color = edit?.color;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          if (chosen != null)
            Image(image: sharePicture(chosen), width: base, height: base)
          else if (glyph != null)
            Icon(
              glyph,
              size: base,
              color: color == null ? p.label : Color(color),
            )
          else
            ShareOwnIcon(target, size: base),
          if (badged)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: size * 0.54,
                height: size * 0.54,
                padding: EdgeInsets.all(size * 0.54 * 0.08),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: p.background,
                ),
                child: Image(image: shareIcon(app)),
              ),
            ),
        ],
      ),
    );
  }
}

/// A pill of the share dialog as it looks with its edits.
class SharePill extends StatelessWidget {
  /// Create the pill.
  const SharePill({
    required this.label,
    required this.icon,
    this.edit,
    this.thick = false,
    this.fills = true,
    this.opens = false,
    this.onTap,
    super.key,
  });

  /// The pill of [target] as [edit] changes it.
  SharePill.of(
    ShareTarget target,
    ShareEdit? edit, {
    bool thick = false,
    bool fills = true,
    VoidCallback? onTap,
    Key? key,
  }) : this(
         label: edit?.name ?? target.label,
         icon: SharePillIcon(target, edit),
         edit: edit,
         thick: thick,
         fills: fills,
         onTap: onTap,
         key: key,
       );

  /// The name.
  final String label;

  /// The icon, 28 dp.
  final Widget icon;

  /// What was changed: the colours of frame and text.
  final ShareEdit? edit;

  /// Whether the pill is held, or a preview.
  final bool thick;

  /// Whether the pill is as wide as its place.
  final bool fills;

  /// Whether it opens something.
  final bool opens;

  /// A tap.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final color = edit?.color;
    // A colour changes the glyph alone, unless the two were switched on.
    final frame = color != null && edit!.frame ? Color(color) : p.frame;
    final ink = color != null && edit!.text ? Color(color) : p.label;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: ink,
        fontSize: 16,
        height: 1.5,
        fontWeight: thick ? FontWeight.bold : FontWeight.normal,
      ),
    );
    return Material(
      color: p.background,
      shape: StadiumBorder(
        side: BorderSide(
          color: frame,
          width: thick ? kPillMainWidth : kPillRegularWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.fromLTRB(12, 7, 14, 7),
          child: Row(
            mainAxisSize: fills ? MainAxisSize.max : MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 10),
              if (fills) Expanded(child: text) else Flexible(child: text),
              if (opens) ...[
                const SizedBox(width: 8),
                Text('›', style: TextStyle(color: ink, fontSize: 16)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
