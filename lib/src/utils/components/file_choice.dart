import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The ways the app asks for a place on the disk: a directory, files to open,
/// a file to save. Each shows the app's own [FileDialog] where the app may see
/// all files, and Android's picker where that is refused, so that no action
/// fails. Nothing else in the app opens a picker.
abstract final class FileChoice {
  /// What the names of pictures end in.
  static const Set<String> pictures = {
    'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif', 'avif', //
  };

  /// What the names of audio files end in.
  static const Set<String> audio = {
    'mp3', 'm4a', 'm4b', 'aac', 'ogg', 'oga', 'opus', 'flac', 'wav', 'wma', //
  };

  /// What the names of font files end in.
  static const Set<String> fonts = {'ttf', 'otf'};

  /// Ask for a directory; [what] says what it is for.
  static Future<String?> directory(
    BuildContext context, {
    required String what,
    String? start,
  }) async {
    final chosen = await _own(
      context,
      FileUse.directory,
      what: what,
      start: start,
      use: 'directory',
    );
    if (chosen != null) return chosen.firstOrNull;
    return FilePicker.getDirectoryPath(initialDirectory: start);
  }

  /// Ask for one file whose name ends in one of [endings] (any, when null);
  /// [what] says which kinds are asked for. It begins in [start], else where
  /// the dialog was used last.
  static Future<String?> open(
    BuildContext context, {
    required String what,
    Set<String>? endings,
    String? start,
    bool pictures = false,
    bool Function(String name)? suggested,
    Iterable<String> opened = const [],
  }) async => (await _open(
    context,
    what: what,
    endings: endings,
    start: start,
    pictures: pictures,
    suggested: suggested,
    opened: opened,
  )).firstOrNull;

  /// Ask for one or more files; empty when nothing was chosen.
  static Future<List<String>> openSeveral(
    BuildContext context, {
    required String what,
    Set<String>? endings,
    String? start,
  }) =>
      _open(context, what: what, endings: endings, start: start, several: true);

  /// Ask where [bytes] are saved, with [name] proposed, and save them there.
  /// The full path, or null when nothing was saved.
  static Future<String?> save(
    BuildContext context, {
    required String what,
    required String name,
    required Uint8List bytes,
  }) async {
    final chosen = await _own(
      context,
      FileUse.save,
      what: what,
      name: name,
      use: 'save',
    );
    if (chosen == null) {
      return FilePicker.saveFile(fileName: name, bytes: bytes);
    }
    if (chosen.isEmpty) return null;
    await File(chosen.single).writeAsBytes(bytes, flush: true);
    return chosen.single;
  }

  static Future<List<String>> _open(
    BuildContext context, {
    required String what,
    Set<String>? endings,
    String? start,
    bool several = false,
    bool pictures = false,
    bool Function(String name)? suggested,
    Iterable<String> opened = const [],
  }) async {
    final chosen = await _own(
      context,
      FileUse.open,
      what: what,
      endings: endings,
      start: start,
      several: several,
      suggested: suggested,
      opened: opened,
      use: pictures ? 'pictures' : 'open',
    );
    if (chosen != null) return chosen;
    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
        type: pictures
            ? FileType.image
            : endings == null
            ? FileType.any
            : FileType.custom,
        allowedExtensions: pictures ? null : endings?.toList(),
        allowMultiple: several,
      );
    } on PlatformException {
      // Android does not know every ending as a type of its own.
      result = await FilePicker.pickFiles(allowMultiple: several);
    }
    return [for (final file in result?.files ?? const []) ?file.path];
  }

  /// What was chosen in the app's own dialog, empty when it was left; null
  /// when the app may not see all files.
  static Future<List<String>?> _own(
    BuildContext context,
    FileUse mode, {
    required String what,
    required String use,
    Set<String>? endings,
    String? start,
    String name = '',
    bool several = false,
    bool Function(String name)? suggested,
    Iterable<String> opened = const [],
  }) async {
    if (!await FileAccess.allowed()) return null;
    final volumes = [...await FileAccess.volumes()];
    if (volumes.isEmpty) return null;
    if (!context.mounted) return const [];
    final model = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appProvider);
    final theme = model.uiTheme;
    // The path set by hand, for a storage the system does not name.
    final own = model.customStorageRootPath;
    if (own != null &&
        !volumes.any((v) => own == v.path || own.startsWith('${v.path}/')) &&
        Directory(own).existsSync()) {
      volumes.add((path: own, label: own, primary: false));
    }
    final store = theme.fileStore;
    final at = nearestDirectory(
      start ?? store.list('used').firstOrNull,
      volumes,
    );
    // See-through, so that what lies under it goes on: under an opaque page
    // the video of the player freezes.
    final chosen = await showGeneralDialog<List<String>>(
      context: context,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      transitionBuilder: (_, shown, _, child) =>
          FadeTransition(opacity: shown, child: child),
      pageBuilder: (context, _, _) => FileDialog(
        mode: mode,
        at: at,
        volumes: volumes,
        store: store,
        layout: theme.filterLayout('files'),
        what: what,
        endings: endings,
        several: several,
        name: name,
        use: use,
        tagList: theme.tagList,
        suggested: suggested,
        opened: opened.toSet(),
        onOpenSettings: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const JishoUiSettingsPage(initialSection: 'files'),
          ),
        ),
      ),
    );
    return chosen ?? const [];
  }

  /// [wanted] itself, or the nearest directory above it that is there; the
  /// top of the phone's own storage where there is none.
  static String nearestDirectory(String? wanted, List<Volume> volumes) {
    final primary = volumes.first.path;
    var at = wanted == null ? null : typedPath(wanted, primary);
    while (at != null && at != '/') {
      if (Directory(at).existsSync()) return at;
      final up = at.substring(0, at.lastIndexOf('/'));
      // Above a storage there is nothing to choose from.
      at = volumes.any((v) => v.path == at) ? null : up;
      if (at == '') at = null;
    }
    return primary;
  }

  /// Ask for the access to all files where it is missing; asked at every
  /// start by hand, until it is given. Refused, Android's picker stands in.
  static Future<void> askAtStart(BuildContext context) async {
    if (await FileAccess.allowed() || !await FileAccess.askable()) return;
    if (!context.mounted) return;
    final grant = await showDialog<bool>(
      context: context,
      builder: (context) => PillDialog(
        title: Text(t.fd_access),
        content: Text(t.fd_access_start),
        actions: [
          IconPill(
            label: t.fd_access_later,
            onTap: () => Navigator.of(context).pop(),
          ),
          IconPill(
            label: t.fd_access_yes,
            icon: Icons.folder_rounded,
            iconColor: dialogColor(context, DialogRole.fileDirectory),
            main: true,
            opens: true,
            onTap: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (grant ?? false) await FileAccess.ask();
  }
}
