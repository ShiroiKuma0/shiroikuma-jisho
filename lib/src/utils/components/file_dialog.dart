import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:shiroikumanojisho/i18n/strings.g.dart';
import 'package:shiroikumanojisho/src/utils/components/dialog_roles.dart';
import 'package:shiroikumanojisho/src/utils/components/filter_look.dart';
import 'package:shiroikumanojisho/src/utils/components/pills.dart';
import 'package:shiroikumanojisho/src/utils/misc/file_access.dart';
import 'package:shiroikumanojisho/src/utils/misc/file_search.dart';
import 'package:shiroikumanojisho/src/utils/misc/tag_names.dart';

part 'file_dialog_search.dart';

/// What the file dialog is open for.
enum FileUse {
  /// A file is saved.
  save,

  /// A file, or several, are opened.
  open,

  /// A directory is chosen.
  directory,
}

/// How the list looks. The names are stored: never rename them.
enum FileLook {
  /// Rows, in as many columns as fit.
  columns,

  /// Rows in one column.
  list,

  /// One line an entry.
  compact,

  /// Tiles.
  tiles,

  /// Large tiles.
  large,
}

enum _Menu { order, look, places }

/// An entry as the open form takes it: what a tap does, whether it is
/// marked, whether it stands in full colour, and a word on it.
typedef _Stand = ({VoidCallback? tap, bool marked, bool bright, String? word});

const BorderRadius _box = BorderRadius.all(Radius.circular(14));
const BorderRadius _markCorners = BorderRadius.all(Radius.circular(12));

IconData _fileIcon(String name) {
  final ending = endingOf(name);
  if (ending == 'pdf') return Icons.picture_as_pdf_rounded;
  if (const {'ttf', 'otf', 'ttc'}.contains(ending)) {
    return Icons.font_download_rounded;
  }
  return switch (FileKind.of(name, directory: false)) {
    FileKind.pictures => Icons.image_rounded,
    FileKind.videos => Icons.movie_rounded,
    FileKind.audio => Icons.audio_file_rounded,
    FileKind.apps => Icons.android_rounded,
    FileKind.archives => Icons.folder_zip_rounded,
    FileKind.documents => Icons.description_rounded,
    _ => Icons.insert_drive_file_outlined,
  };
}

/// The one file dialog of the app, in its three forms: a file saved, files
/// opened, a directory chosen. Almost the whole screen, the app dimmed around
/// it. From the top: what is done; the list's tools, the path, the storage;
/// the list in a box of its own, in one of five looks; the name, where a file
/// is saved; Cancel and the main pill, which repeats the head's icon. In
/// little room the head and the storage step aside, then the tools.
///
/// The first step of the path opens the places. The order and the hidden
/// files are remembered once, the look for each [use].
///
/// It is popped with the full paths that were chosen, or null. Call sites use
/// `FileChoice`, which also knows what to do without the access to all files.
class FileDialog extends StatefulWidget {
  /// Create the dialog.
  const FileDialog({
    required this.mode,
    required this.at,
    required this.volumes,
    required this.store,
    required this.layout,
    required this.onOpenSettings,
    this.what = '',
    this.endings,
    this.several = false,
    this.name = '',
    this.use = '',
    this.tagList = '',
    this.suggested,
    this.opened = const {},
    super.key,
  });

  /// What it is open for.
  final FileUse mode;

  /// The directory it begins in.
  final String at;

  /// The storages.
  final List<Volume> volumes;

  /// What it remembers.
  final DialogStore store;

  /// The layout of the filters of a search.
  final FilterLayout layout;

  /// Opens the settings of the filters.
  final VoidCallback onOpenSettings;

  /// The line under the title: what the file or directory is for.
  final String what;

  /// What the names of files that may be opened end in; null for any.
  final Set<String>? endings;

  /// Whether several files may be opened.
  final bool several;

  /// The name proposed for a file that is saved.
  final String name;

  /// Under which use the look is remembered: `directory`, `open`, `pictures`
  /// or `save`.
  final String use;

  /// The path of the tag list, or nothing.
  final String tagList;

  /// The files that fit best; they stand first.
  final bool Function(String name)? suggested;

  /// The full paths of files that were opened before.
  final Set<String> opened;

  @override
  State<FileDialog> createState() => _FileDialogState();
}

class _FileDialogState extends State<FileDialog> {
  final GlobalKey _panel = GlobalKey();
  final GlobalKey _tools = GlobalKey();
  final GlobalKey _pathBox = GlobalKey();
  late final TextEditingController _name = TextEditingController(
    text: widget.name,
  )..addListener(_changed);
  final FocusNode _nameFocus = FocusNode();

  late String _at = widget.at;
  late FileOrder _order = _stored('order', FileOrder.values, FileOrder.name);
  late FileLook _look = _stored(
    _lookKey,
    FileLook.values,
    widget.use == 'pictures' ? FileLook.tiles : FileLook.columns,
  );
  late bool _hidden = widget.store.read('hidden') == true;
  late final List<String> _used = widget.store.list('used');

  /// What lies in [_at]; null while it is read.
  List<FileEntry>? _lying;
  bool _unreadable = false;
  (int, int) _space = (0, 0);
  List<String> _lately = const [];
  List<ListedTag> _list = const [];

  /// By the path from the open directory, since a search finds what lies
  /// further down.
  Set<String> _marked = {};
  _Menu? _menu;
  double _menuTop = 0;
  _Search? _search;

  String get _lookKey => 'look_${widget.use}';

  T _stored<T extends Enum>(String key, List<T> values, T otherwise) =>
      values.asNameMap()[widget.store.read(key)] ?? otherwise;

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(_changed);
    unawaited(_read());
    unawaited(_readTags());
  }

  @override
  void dispose() {
    _search?.dispose();
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  Volume? get _volume {
    Volume? best;
    for (final v in widget.volumes) {
      if ((_at == v.path || _at.startsWith('${v.path}/')) &&
          v.path.length > (best?.path.length ?? 0)) {
        best = v;
      }
    }
    return best;
  }

  String _label(Volume v) =>
      v.primary || v.label.isEmpty ? t.fd_internal : v.label;

  String get _here =>
      _volume?.path == _at ? _label(_volume!) : path.basename(_at);

  Future<void> _read() async {
    final at = _at;
    final root = _volume?.path ?? at;
    unawaited(
      FileAccess.space(root).then((space) {
        if (mounted && at == _at) setState(() => _space = space);
      }),
    );
    final lying = await listDirectory(at);
    final lately = [
      for (final dir in _used)
        if (dir != at && await Directory(dir).exists()) dir,
    ].take(6).toList();
    if (!mounted || at != _at) return;
    setState(() {
      _lying = lying ?? const [];
      _unreadable = lying == null;
      _lately = lately;
    });
  }

  Future<void> _readTags() async {
    if (widget.tagList.isEmpty) return;
    try {
      final list = TagList.parse(await File(widget.tagList).readAsString());
      if (!mounted) return;
      setState(() => _list = list);
      _lookAgain();
    } on IOException {
      // Without the list the search works, without other words for a tag.
    } on FormatException {
      // As above: the file is no text.
    }
  }

  void _enter(String dir) {
    setState(() {
      _menu = null;
      if (dir == _at) return;
      // The marks are dropped, and a search ends.
      _marked = {};
      _endSearch();
      _at = dir;
      _lying = null;
      _unreadable = false;
    });
    unawaited(_read());
  }

  // ─── The search ───

  void _startSearch() => setState(() {
    _search = _Search(_changed, _lookAgain)..walk(_at, hidden: _hidden);
  });

  void _endSearch() {
    _search?.dispose();
    _search = null;
  }

  /// Look for what the field and the filters say now.
  void _lookAgain() => _search?.look(_list, _order);

  // ─── What is done with an entry ───

  bool _takes(FileEntry e) =>
      widget.mode == FileUse.open &&
      !e.directory &&
      (widget.endings?.contains(endingOf(e.name)) ?? true);

  _Stand _stand(FileEntry e) {
    if (e.directory) {
      return (
        tap: () => _enter('$_at/${e.path}'),
        marked: false,
        bright: true,
        word: null,
      );
    }
    if (_takes(e)) {
      final marked = _marked.contains(e.path);
      return (
        tap: () => setState(() {
          _marked = !widget.several
              ? {e.path}
              : marked
              ? ({..._marked}..remove(e.path))
              : {..._marked, e.path};
        }),
        marked: marked,
        bright: true,
        word: widget.suggested?.call(e.name) ?? false
            ? t.fd_suggested
            : widget.opened.contains('$_at/${e.path}')
            ? t.fd_opened_before
            : null,
      );
    }
    return (
      // When saving, a file that is there lends its name.
      tap: widget.mode == FileUse.save ? () => _name.text = e.name : null,
      marked: false,
      bright: false,
      word: null,
    );
  }

  void _finish(List<String> paths) {
    final dir = widget.mode == FileUse.open && paths.length == 1
        ? path.dirname(paths.single)
        : _at;
    widget.store.write({'used': usedDirectories(_used, dir)});
    Navigator.of(context).pop(paths);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final to = '$_at/$name';
    final type = FileSystemEntity.typeSync(to);
    if (name.contains('/') || type == FileSystemEntityType.directory) return;
    if (type != FileSystemEntityType.notFound) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => PillDialog(
          title: Text(t.fd_replace_title),
          content: Text(t.fd_replace_one(name: name)),
          actions: [
            IconPill(label: t.cancel, onTap: () => Navigator.of(context).pop()),
            IconPill(
              label: t.fd_replace,
              main: true,
              role: MenuRole.delete,
              onTap: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    _finish([to]);
  }

  Future<void> _ask(
    String title,
    String hint,
    String label,
    String wrong,
    String? Function(String text) make, {
    String text = '',
  }) async {
    final dir = await showDialog<String>(
      context: context,
      builder: (context) => _AskDialog(
        title: title,
        hint: hint,
        label: label,
        wrong: wrong,
        text: text,
        make: make,
      ),
    );
    if (dir != null && mounted) _enter(dir);
  }

  void _newDirectory() => _ask(
    t.fd_new_directory,
    t.fd_directory_name,
    t.fd_make,
    t.fd_make_failed,
    (text) {
      final name = text.trim();
      if (name == '.' || name == '..' || name.contains('/')) return null;
      final dir = Directory('$_at/$name');
      if (FileSystemEntity.typeSync(dir.path) !=
          FileSystemEntityType.notFound) {
        return null;
      }
      try {
        dir.createSync();
        return dir.path;
      } on FileSystemException {
        return null;
      }
    },
  );

  void _typePath() {
    setState(() => _menu = null);
    _ask(t.fd_go_path, t.fd_path, t.fd_go, t.fd_no_path, (text) {
      final primary = widget.volumes.first.path;
      final there = typedPath(text, primary);
      if (there == null) return null;
      return switch (FileSystemEntity.typeSync(there)) {
        FileSystemEntityType.directory => there,
        FileSystemEntityType.file => path.dirname(there),
        _ => null,
      };
    }, text: _at);
  }

  // ─── The menus ───

  /// Where [under] ends, from the top of the panel.
  double? _endOf(GlobalKey under) {
    final box = under.currentContext?.findRenderObject();
    final panel = _panel.currentContext?.findRenderObject();
    if (box is! RenderBox || panel is! RenderBox) return null;
    return box.localToGlobal(Offset(0, box.size.height), ancestor: panel).dy;
  }

  void _placeMenu() {
    if (!mounted || _menu == null) return;
    final top = _endOf(_menu == _Menu.places ? _pathBox : _tools);
    if (top != null && top != _menuTop) setState(() => _menuTop = top);
  }

  void _open(_Menu menu) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _menu = menu);
  }

  void _back() => setState(() {
    if (_menu != null) {
      _menu = null;
    } else {
      _search?.panel = null;
    }
  });

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final media = MediaQuery.of(context);
    final shade = media.viewPadding;
    final keys = media.viewInsets;
    if (_menu != null) {
      // The panel may have changed its size under an open menu.
      WidgetsBinding.instance.addPostFrameCallback((_) => _placeMenu());
    }
    return PopScope(
      canPop: _menu == null && _search?.panel == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Material(
        color: dialogColor(context, DialogRole.fileSurround),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            math.max(shade.left, keys.left) + 10,
            math.max(shade.top, keys.top) + 10,
            math.max(shade.right, keys.right) + 10,
            math.max(shade.bottom, keys.bottom) + 10,
          ),
          child: Container(
            key: _panel,
            decoration: BoxDecoration(
              color: p.background,
              borderRadius: BorderRadius.circular(24),
            ),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: p.frame, width: 3),
              borderRadius: BorderRadius.circular(24),
            ),
            padding: const EdgeInsets.all(3),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(21),
              child: LayoutBuilder(
                builder: (context, room) =>
                    _content(context, p, room, keyboard: keys.bottom > 0),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    PillTheme p,
    BoxConstraints room, {
    required bool keyboard,
  }) {
    final tall = room.maxHeight;
    final search = _search;
    final found = search?.found;
    final looking = search?.spec != null;
    // Below the height of the unfolded screen, open filters take the room of
    // the head, the path and the storage, not the list's.
    final filtering =
        looking && widget.layout.open && search?.panel == null && tall < 1100;
    final low = filtering || keyboard || tall < (search == null ? 560 : 700);
    final veryLow = tall < 330;
    final tags = search?.way == _Way.tags;

    return Stack(
      children: [
        Positioned.fill(
          child: CustomMultiChildLayout(
            delegate: _PanelLayout(),
            children: [
              LayoutId(
                id: _Part.top,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!low) ..._head(p),
                      if (veryLow)
                        const SizedBox(height: 10)
                      else
                        _toolsLine(p),
                      if (search != null) ...[
                        _SearchField(search, onEnd: () => setState(_endSearch)),
                        if (!veryLow) _SearchPills(search),
                        if (!veryLow &&
                            tags &&
                            search.panel != _Panel.how &&
                            !(filtering && tall < 700))
                          _TagOffers(search, _list),
                        const SizedBox(height: 8),
                      ],
                      if (search?.panel == null) ...[
                        if (!filtering)
                          _PathBox(
                            key: _pathBox,
                            at: _at,
                            root: _volume?.path,
                            label: _volume == null ? '/' : _label(_volume!),
                            onPlaces: () => _open(_Menu.places),
                            onType: _typePath,
                            onGo: _enter,
                          ),
                        if (!low) _room(p),
                        if (!veryLow &&
                            looking &&
                            found != null &&
                            found.error == null)
                          _SearchFilters(
                            search!,
                            found,
                            layout: widget.layout,
                            little: low,
                            most: ((tall - 390) / 2).clamp(80, 330),
                            onOpenSettings: widget.onOpenSettings,
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              LayoutId(
                id: _Part.middle,
                child: search?.panel != null
                    ? _SearchPanel(search!, _list)
                    : _listBox(p, looking: looking, wide: room.maxWidth >= 560),
              ),
              LayoutId(
                id: _Part.foot,
                child: _foot(p, label: !veryLow),
              ),
            ],
          ),
        ),
        if (_menu case final menu?) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _menu = null),
            ),
          ),
          Positioned(
            top: _menuTop,
            bottom: 14,
            left: 14,
            right: 14,
            child: Align(
              alignment: menu == _Menu.places
                  ? Alignment.topLeft
                  : Alignment.topRight,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: menu == _Menu.places ? 360 : 250,
                ),
                child: _menuPanel(p, menu),
              ),
            ),
          ),
        ],
      ],
    );
  }

  IconData get _modeIcon => switch (widget.mode) {
    FileUse.save => Icons.save_rounded,
    FileUse.open => Icons.insert_drive_file_outlined,
    FileUse.directory => Icons.folder_rounded,
  };

  Color _modeColor() => dialogColor(context, switch (widget.mode) {
    FileUse.save => DialogRole.fileSave,
    FileUse.open => DialogRole.fileOpen,
    FileUse.directory => DialogRole.fileDirectory,
  });

  List<Widget> _head(PillTheme p) {
    final color = _modeColor();
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: color, width: 2.5),
              ),
              child: Icon(_modeIcon, color: color, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      switch (widget.mode) {
                        FileUse.save => t.fd_save_title,
                        FileUse.open => t.fd_open_title,
                        FileUse.directory => t.fd_directory_title,
                      },
                      style: TextStyle(
                        color: p.label,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (widget.what.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        widget.what,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.note, fontSize: 14),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      Container(height: 1, color: p.divider),
    ];
  }

  Widget _toolsLine(PillTheme p) {
    Widget tool(IconData icon, String label, VoidCallback onTap) => Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(
            icon,
            size: 24,
            color: dialogColor(context, DialogRole.fileTool),
          ),
        ),
      ),
    );

    return Container(
      key: _tools,
      height: 52,
      padding: const EdgeInsets.only(left: 18, right: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.mode == FileUse.save ? t.fd_save_in : t.fd_location,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.label, fontSize: 18),
            ),
          ),
          if (_search == null)
            tool(Icons.search_rounded, t.fd_search_by, _startSearch)
          else
            tool(
              Icons.search_off_rounded,
              t.fd_search_end,
              () => setState(_endSearch),
            ),
          tool(_orderIcon(_order), t.fd_sort, () => _open(_Menu.order)),
          tool(_lookIcon(_look), t.fd_look, () => _open(_Menu.look)),
          tool(
            _hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
            _hidden ? t.fd_hidden : t.fd_hidden_off,
            () {
              widget.store.write({'hidden': !_hidden});
              setState(() => _hidden = !_hidden);
              _search?.walk(_at, hidden: _hidden);
              _lookAgain();
            },
          ),
        ],
      ),
    );
  }

  /// How full the storage is, in words and as a bar; in the warning's colour
  /// where less than a tenth is free.
  Widget _room(PillTheme p) {
    final (all, free) = _space;
    final few = all > 0 && free < all / 10;
    final ink = few ? p.role(MenuRole.delete) : p.frame;
    final style = TextStyle(color: p.note, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  all > 0
                      ? t.fd_used(
                          used: shortSize(all - free),
                          all: shortSize(all),
                        )
                      : ' ',
                  maxLines: 1,
                  style: style,
                ),
              ),
              Text(
                all > 0 ? t.fd_free(free: shortSize(free)) : ' ',
                maxLines: 1,
                style: few ? style.copyWith(color: ink) : style,
              ),
            ],
          ),
          const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: all > 0 ? (all - free) / all : 0,
              minHeight: 4,
              color: ink,
              backgroundColor: p.switchOff.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _listBox(PillTheme p, {required bool looking, required bool wide}) {
    final found = looking ? _search?.found : null;
    final lying = sortedEntries(
      (_lying ?? const <FileEntry>[]).where(
        (e) => _hidden || !e.name.startsWith('.'),
      ),
      _order,
      suggested: widget.suggested == null
          ? null
          : (e) => widget.suggested!(e.name),
    );
    final List<(String?, List<FileEntry>)> groups = looking
        ? found?.groups ?? const []
        : [if (lying.isNotEmpty) (null, lying)];
    final count = groups.fold(0, (n, g) => n + g.$2.length);

    final String head;
    if (looking) {
      head = found?.done ?? false ? t.fs_results : t.fs_running;
    } else if (_lying == null) {
      head = t.fd_reading;
    } else if (_unreadable) {
      head = '';
    } else {
      final directories = lying.where((e) => e.directory).length;
      head = t.fd_count(
        directories: directories,
        files: lying.length - directories,
      );
    }

    final red = p.role(MenuRole.delete);
    (String, Color)? says;
    if (looking) {
      if (found?.error case final error?) {
        says = (t.fs_regex_error(error: error), red);
      } else if (count == 0 && (found?.done ?? false)) {
        says = (t.fd_none, p.note);
      }
    } else if (_lying != null && count == 0) {
      says = _unreadable
          ? (t.fd_unreadable, red)
          : (_lying!.isEmpty ? t.fd_empty : t.fd_none, p.note);
    }

    final can = {
      if (widget.several)
        for (final (_, entries) in groups)
          for (final e in entries)
            if (_takes(e)) e.path,
    };
    final all = can.isNotEmpty && _marked.containsAll(can);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: dialogColor(context, DialogRole.fileBoxFrame),
            width: 1.25,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, room) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Where there is hardly any height, the entries have it all.
              if (room.maxHeight >= 90) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16, right: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            head,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.note, fontSize: 14),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (widget.mode != FileUse.open)
                          IconPill(
                            label: t.fd_new_directory,
                            icon: Icons.create_new_folder_rounded,
                            iconColor: dialogColor(
                              context,
                              DialogRole.fileDirectory,
                            ),
                            fontSize: 14,
                            onTap: _unreadable ? null : _newDirectory,
                          )
                        else if (can.isNotEmpty)
                          IconPill(
                            label: all ? t.fd_mark_none : t.fd_mark_all,
                            icon: all
                                ? Icons.remove_done_rounded
                                : Icons.done_all_rounded,
                            fontSize: 14,
                            onTap: () => setState(
                              () => _marked = all ? {} : {..._marked, ...can},
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Container(height: 1, color: p.divider),
              ],
              Expanded(
                child: says != null
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          says.$1,
                          style: TextStyle(color: says.$2, fontSize: 15),
                        ),
                      )
                    : _Entries(
                        // Another list begins at its top.
                        key: ValueKey((
                          _at,
                          _order,
                          _hidden,
                          looking ? _search?.spec : null,
                          _look,
                        )),
                        at: _at,
                        here: _here,
                        groups: groups,
                        look: _look,
                        wide: wide,
                        stand: _stand,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _foot(PillTheme p, {required bool label}) {
    final saving = widget.mode == FileUse.save;
    final nameColor = dialogColor(context, DialogRole.fileName);
    // What a filter has put out of sight is not taken along.
    final found = _search?.spec == null ? null : _search?.found;
    final shown = found == null
        ? null
        : {
            for (final (_, entries) in found.groups)
              for (final e in entries) e.path,
          };
    final taken = [
      for (final m in _marked)
        if (shown?.contains(m) ?? true) '$_at/$m',
    ];
    final ready =
        _lying != null &&
        !_unreadable &&
        switch (widget.mode) {
          FileUse.save => _name.text.trim().isNotEmpty,
          FileUse.open => taken.isNotEmpty,
          FileUse.directory => true,
        };

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (saving) ...[
            if (label)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Row(
                  children: [
                    Icon(Icons.edit_rounded, size: 18, color: nameColor),
                    const SizedBox(width: 6),
                    Text(
                      t.fd_name,
                      style: TextStyle(
                        color: p.label,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              // The frame is heavier while the name is written in.
              foregroundDecoration: BoxDecoration(
                border: Border.all(
                  color: p.frame,
                  width: _nameFocus.hasFocus ? 2 : 1.25,
                ),
                borderRadius: _box,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: Row(
                children: [
                  Icon(_fileIcon(_name.text), size: 24, color: nameColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      label: t.fd_name,
                      child: TextField(
                        controller: _name,
                        focusNode: _nameFocus,
                        style: TextStyle(color: p.label, fontSize: 17),
                        cursorColor: p.frame,
                        decoration: _bare,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Too wide for one line, the pills stand under each other.
          OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 12,
            overflowSpacing: 8,
            children: [
              IconPill(
                label: t.cancel,
                icon: Icons.close_rounded,
                fontSize: 16,
                onTap: () => Navigator.of(context).pop(),
              ),
              IconPill(
                label: switch (widget.mode) {
                  FileUse.save => t.fd_save,
                  FileUse.open =>
                    widget.several && taken.isNotEmpty
                        ? t.fd_open_several(n: taken.length)
                        : t.fd_open,
                  FileUse.directory => t.fd_use,
                },
                icon: _modeIcon,
                iconColor: _modeColor(),
                main: true,
                fontSize: 16,
                onTap: !ready
                    ? null
                    : switch (widget.mode) {
                        FileUse.save => _save,
                        FileUse.open => () => _finish(taken),
                        FileUse.directory => () => _finish([_at]),
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ─── The menus of the tools and of the places ───

  Widget _menuPanel(PillTheme p, _Menu menu) {
    final tool = dialogColor(context, DialogRole.fileTool);
    final directory = dialogColor(context, DialogRole.fileDirectory);
    Widget word(String text) => Padding(
      padding: const EdgeInsets.only(left: 6, top: 2),
      child: Text(text, style: TextStyle(color: p.note, fontSize: 13)),
    );
    final rows = switch (menu) {
      _Menu.order => [
        for (final o in FileOrder.values)
          PillRow(
            icon: _orderIcon(o),
            tint: tool,
            label: switch (o) {
              FileOrder.name => t.fd_sort_name,
              FileOrder.date => t.fd_sort_date,
              FileOrder.size => t.fd_sort_size,
              FileOrder.kind => t.fd_sort_kind,
            },
            chosen: o == _order,
            onTap: () {
              widget.store.write({'order': o.name});
              setState(() {
                _menu = null;
                _order = o;
              });
              _lookAgain();
            },
          ),
      ],
      _Menu.look => [
        for (final l in FileLook.values)
          PillRow(
            icon: _lookIcon(l),
            tint: tool,
            label: switch (l) {
              FileLook.columns => t.fd_look_columns,
              FileLook.list => t.fd_look_list,
              FileLook.compact => t.fd_look_compact,
              FileLook.tiles => t.fd_look_tiles,
              FileLook.large => t.fd_look_large,
            },
            chosen: l == _look,
            onTap: () {
              widget.store.write({_lookKey: l.name});
              setState(() {
                _menu = null;
                _look = l;
              });
            },
          ),
      ],
      _Menu.places => [
        word(t.fd_storages),
        for (final v in widget.volumes)
          PillRow(
            icon: Icons.sd_storage_rounded,
            tint: directory,
            label: _label(v),
            chosen: v == _volume,
            onTap: () => _enter(v.path),
          ),
        if (_lately.isNotEmpty) word(t.fd_used_last),
        for (final dir in _lately)
          PillRow(
            icon: Icons.history_rounded,
            tint: directory,
            label: path.basename(dir),
            below: dir,
            onTap: () => _enter(dir),
          ),
        PillRow(
          icon: Icons.keyboard_rounded,
          tint: tool,
          label: t.fd_type_path,
          onTap: _typePath,
        ),
      ],
    };
    return Material(
      color: p.background,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.frame, width: 1.5),
        borderRadius: BorderRadius.circular(18),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: rows,
        ),
      ),
    );
  }
}

/// A field without a frame of its own.
const InputDecoration _bare = InputDecoration(
  isDense: true,
  filled: false,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  contentPadding: EdgeInsets.symmetric(vertical: 10),
);

IconData _orderIcon(FileOrder o) => switch (o) {
  FileOrder.name => Icons.sort_by_alpha_rounded,
  FileOrder.date => Icons.schedule_rounded,
  FileOrder.size => Icons.scale_rounded,
  FileOrder.kind => Icons.category_rounded,
};

IconData _lookIcon(FileLook l) => switch (l) {
  FileLook.columns => Icons.view_column_outlined,
  FileLook.list => Icons.view_stream_rounded,
  FileLook.compact => Icons.view_headline_rounded,
  FileLook.tiles => Icons.view_module_rounded,
  FileLook.large => Icons.grid_view_rounded,
};

enum _Part { top, middle, foot }

/// The foot takes what it needs, the top what it needs as long as a strip of
/// the list stays, and the list the rest: in no size does anything run over.
class _PanelLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final foot = layoutChild(
      _Part.foot,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: size.height,
      ),
    ).height;
    final left = size.height - foot;
    final top = layoutChild(
      _Part.top,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: math.max(left * 0.4, left - 110),
      ),
    ).height;
    layoutChild(
      _Part.middle,
      BoxConstraints.tight(Size(size.width, math.max(0, left - top))),
    );
    positionChild(_Part.top, Offset.zero);
    positionChild(_Part.middle, Offset(0, top));
    positionChild(_Part.foot, Offset(0, left));
  }

  @override
  bool shouldRelayout(_PanelLayout oldDelegate) => false;
}

/// The path in a box: the storage, which opens the places, and every
/// directory down to the open one, each a way there. A long press anywhere on
/// it asks for a path to be typed.
class _PathBox extends StatelessWidget {
  const _PathBox({
    required this.at,
    required this.root,
    required this.label,
    required this.onPlaces,
    required this.onType,
    required this.onGo,
    super.key,
  });

  final String at;
  final String? root;
  final String label;
  final VoidCallback onPlaces;
  final VoidCallback onType;
  final ValueChanged<String> onGo;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final from = root ?? '';
    final steps = [
      for (final s in at.substring(from.length).split('/'))
        if (s.isNotEmpty) s,
    ];
    TextStyle style({required bool last}) => TextStyle(
      color: last ? p.label : p.note,
      fontSize: 15,
      fontWeight: last ? FontWeight.bold : FontWeight.normal,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: dialogColor(context, DialogRole.fileBoxFrame),
            width: 1.25,
          ),
          borderRadius: _box,
        ),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: onType,
          child: Row(
            children: [
              Semantics(
                button: true,
                label: t.fd_places,
                child: InkWell(
                  onTap: onPlaces,
                  onLongPress: onType,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.folder_rounded,
                          size: 22,
                          color: dialogColor(context, DialogRole.fileDirectory),
                        ),
                        Container(
                          constraints: const BoxConstraints(maxWidth: 180),
                          padding: const EdgeInsets.fromLTRB(8, 10, 0, 10),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style(last: steps.isEmpty),
                          ),
                        ),
                        Icon(
                          Icons.arrow_drop_down_rounded,
                          size: 20,
                          color: p.note,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                // The open directory is the end of the path, and the end is
                // what is in sight.
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    key: ValueKey(at),
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    padding: const EdgeInsets.only(right: 8),
                    child: Row(
                      children: [
                        for (final (i, step) in steps.indexed) ...[
                          Icon(
                            Icons.keyboard_arrow_right_rounded,
                            size: 18,
                            color: p.note,
                          ),
                          InkWell(
                            onTap: i == steps.length - 1
                                ? null
                                : () => onGo(
                                    '$from/${steps.take(i + 1).join('/')}',
                                  ),
                            onLongPress: onType,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 10,
                              ),
                              child: Text(
                                step,
                                maxLines: 1,
                                style: style(last: i == steps.length - 1),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for one line, makes something of it, and says so where that fails.
class _AskDialog extends StatefulWidget {
  const _AskDialog({
    required this.title,
    required this.hint,
    required this.label,
    required this.wrong,
    required this.text,
    required this.make,
  });

  final String title;
  final String hint;
  final String label;
  final String wrong;
  final String text;
  final String? Function(String text) make;

  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends State<_AskDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.text,
  );
  bool _failed = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _go() {
    final made = widget.make(_text.text);
    made == null
        ? setState(() => _failed = true)
        : Navigator.of(context).pop(made);
  }

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    return PillDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            decoration: InputDecoration(hintText: widget.hint),
            onChanged: (_) => setState(() => _failed = false),
            onSubmitted: (text) => text.trim().isEmpty ? null : _go(),
          ),
          if (_failed)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                widget.wrong,
                style: TextStyle(color: p.role(MenuRole.delete), fontSize: 13),
              ),
            ),
        ],
      ),
      actions: [
        IconPill(label: t.cancel, onTap: () => Navigator.of(context).pop()),
        IconPill(
          label: widget.label,
          main: true,
          onTap: _text.text.trim().isEmpty ? null : _go,
        ),
      ],
    );
  }
}

// ─── The list ───

/// The heights of rows are known before they are built, so that the grip
/// stands where the list is and a pull goes there at once.
class _RowsDelegate extends SliverChildBuilderDelegate {
  _RowsDelegate(super.builder, {required super.childCount, required this.tall});

  final double tall;

  @override
  double? estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => tall;
}

/// A heading with its count, or entries side by side.
class _Line {
  const _Line.heading(this.dir, this.count) : entries = const [];
  const _Line.entries(this.entries) : dir = null, count = 0;

  final String? dir;
  final int count;
  final List<FileEntry> entries;
}

class _Entries extends StatefulWidget {
  const _Entries({
    required this.at,
    required this.here,
    required this.groups,
    required this.look,
    required this.wide,
    required this.stand,
    super.key,
  });

  final String at;
  final String here;
  final List<(String?, List<FileEntry>)> groups;
  final FileLook look;
  final bool wide;
  final _Stand Function(FileEntry entry) stand;

  @override
  State<_Entries> createState() => _EntriesState();
}

class _EntriesState extends State<_Entries> {
  final ScrollController _scroll = ScrollController();
  final Map<int, double> _widths = {};
  TextStyle? _measured;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Whether [name] in [style] may need a second line in [width]. Every sign
  /// is measured once; a whole directory is laid out at once by this.
  bool _long(String name, TextStyle style, double width) {
    if (_measured != style) {
      _widths.clear();
      _measured = style;
    }
    var sum = 0.0;
    for (final unit in name.codeUnits) {
      sum += unit >= 0x2E80
          ? style.fontSize! * (unit >= 0xD800 && unit < 0xE000 ? 0.7 : 1)
          : _widths[unit] ??= _width(String.fromCharCode(unit), style);
      if (sum * 1.01 > width) return true;
    }
    return false;
  }

  static double _width(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final scaler = MediaQuery.textScalerOf(context);
      final base = DefaultTextStyle.of(context).style;
      final width = room.maxWidth;
      final look = widget.look;
      final tiles = look == FileLook.tiles || look == FileLook.large;
      final columns = math.max(1, switch (look) {
        FileLook.columns => width ~/ 300,
        FileLook.list || FileLook.compact => 1,
        FileLook.tiles => width ~/ 104,
        FileLook.large => width ~/ 168,
      });
      final each = width / columns;
      final picture = (each - 10) * (look == FileLook.large ? 3 / 4 : 4 / 5);

      final lines = <_Line>[];
      for (final (dir, entries) in widget.groups) {
        if (dir != null) lines.add(_Line.heading(dir, entries.length));
        for (var i = 0; i < entries.length; i += columns) {
          lines.add(
            _Line.entries(
              entries.sublist(i, math.min(i + columns, entries.length)),
            ),
          );
        }
      }
      double scaled(double size) => scaler.scale(size);
      final style = base.copyWith(
        fontSize: scaled(tiles ? 13 : 16),
        fontWeight: FontWeight.normal,
        letterSpacing: 0,
      );
      double heightOf(_Line line) {
        if (line.dir != null) return scaled(20) + 14;
        if (look == FileLook.compact) {
          return math.max(scaled(17), 16) + 2;
        }
        final two = line.entries.any(
          (e) => _long(e.name, style, each - (tiles ? 10 : 64)),
        );
        if (!tiles) return scaled(two ? 38 : 19) + scaled(15) + 6;
        return picture +
            9 +
            scaled(two ? 30 : 15) +
            (look == FileLook.large ? scaled(14) : 0);
      }

      final heights = [for (final line in lines) heightOf(line)];
      return ScrollGrip(
        controller: _scroll,
        color: dialogColor(context, DialogRole.fileGrip),
        line: PillTheme.of(context).divider,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView.custom(
            controller: _scroll,
            padding: EdgeInsets.only(top: tiles ? 2 : 0, bottom: 8),
            itemExtentBuilder: (i, _) => i < heights.length ? heights[i] : null,
            childrenDelegate: _RowsDelegate(
              (context, i) => _line(
                lines[i],
                columns: columns,
                tiles: tiles,
                picture: picture,
              ),
              childCount: lines.length,
              tall: heights.fold(0, (a, b) => a + b),
            ),
          ),
        ),
      );
    },
  );

  Widget _line(
    _Line line, {
    required int columns,
    required bool tiles,
    required double picture,
  }) {
    final p = PillTheme.of(context);
    final thin = BorderSide(
      color: dialogColor(context, DialogRole.fileRowLine),
    );
    if (line.dir case final dir?) {
      return DecoratedBox(
        decoration: BoxDecoration(border: Border(bottom: thin)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(
                Icons.folder_rounded,
                size: 20,
                color: dialogColor(context, DialogRole.fileDirectory),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: CutText(
                  dir.isEmpty ? widget.here : '/ ${dir.replaceAll('/', ' / ')}',
                  start: true,
                  style: TextStyle(
                    color: p.label,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${line.count}',
                style: TextStyle(color: p.note, fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < columns; i++)
          Expanded(
            child: i >= line.entries.length
                ? const SizedBox.shrink()
                : tiles
                ? _tile(p, line.entries[i], picture)
                : DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: thin,
                        right: i < columns - 1 ? thin : BorderSide.none,
                      ),
                    ),
                    child: _row(p, line.entries[i]),
                  ),
          ),
      ],
    );
  }

  /// The mark of an entry and its tap.
  Widget _standing(_Stand s, double mark, EdgeInsets inside, Widget child) =>
      Semantics(
        button: s.tap != null,
        selected: s.marked,
        child: InkWell(
          onTap: s.tap,
          borderRadius: _markCorners,
          child: Container(
            foregroundDecoration: s.marked
                ? BoxDecoration(
                    border: Border.all(
                      color: dialogColor(context, DialogRole.fileMark),
                      width: mark,
                    ),
                    borderRadius: _markCorners,
                  )
                : null,
            padding: inside,
            child: child,
          ),
        ),
      );

  Color _ink(PillTheme p, _Stand s) =>
      s.bright ? p.label : dialogColor(context, DialogRole.fileBack);

  Widget _icon(PillTheme p, FileEntry e, _Stand s, double size) => Icon(
    e.directory ? Icons.folder_rounded : _fileIcon(e.name),
    size: size,
    color: e.directory
        ? dialogColor(context, DialogRole.fileDirectory)
        : _ink(p, s),
  );

  /// When an entry was changed, the same in every language.
  static String _stamp(FileEntry e) => '${e.changed}'.substring(0, 16);

  static StrutStyle _strut(double size, double height) => StrutStyle(
    fontSize: size,
    height: height / size,
    leading: 0,
    forceStrutHeight: true,
  );

  Widget _row(PillTheme p, FileEntry e) {
    final s = widget.stand(e);
    final compact = widget.look == FileLook.compact;
    final about = [
      if (!compact || widget.wide) _stamp(e),
      if (!e.directory) shortSize(e.size),
      ?s.word,
    ].join(' · ');
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: _standing(
          s,
          2,
          const EdgeInsets.symmetric(horizontal: 8),
          Row(
            children: [
              _icon(p, e, s, 16),
              const SizedBox(width: 8),
              Expanded(
                child: CutText(
                  e.name,
                  style: TextStyle(
                    color: _ink(p, s),
                    fontSize: 14,
                    height: 17 / 14,
                  ),
                ),
              ),
              if (about.isNotEmpty) ...[
                const SizedBox(width: 10),
                Text(
                  about,
                  maxLines: 1,
                  style: TextStyle(
                    color: p.note,
                    fontSize: 12,
                    height: 16 / 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: _standing(
        s,
        3,
        const EdgeInsets.symmetric(horizontal: 10),
        Row(
          children: [
            _icon(p, e, s, 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    strutStyle: _strut(16, 19),
                    style: TextStyle(
                      color: _ink(p, s),
                      fontSize: 16,
                      letterSpacing: 0,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                  Text(
                    about,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    strutStyle: _strut(13, 15),
                    style: TextStyle(
                      color: p.note,
                      fontSize: 13,
                      letterSpacing: 0,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A tile: the picture of a file that has one, else its icon as large as a
  /// picture would be, and the name under it.
  Widget _tile(PillTheme p, FileEntry e, double picture) {
    final s = widget.stand(e);
    return Padding(
      padding: const EdgeInsets.all(1),
      child: _standing(
        s,
        3,
        const EdgeInsets.fromLTRB(4, 4, 4, 2),
        Column(
          children: [
            SizedBox(
              height: picture,
              width: double.infinity,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _Picture(
                  key: ValueKey(e.path),
                  file: '${widget.at}/${e.path}',
                  entry: e,
                  dim: !s.bright,
                  // An icon is drawn with a margin inside its square: it is
                  // enlarged by that margin.
                  icon: OverflowBox(
                    maxWidth: double.infinity,
                    maxHeight: double.infinity,
                    child: _icon(p, e, s, picture * (e.directory ? 1.5 : 1.2)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 1),
            Text(
              e.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              strutStyle: _strut(13, 15),
              style: TextStyle(
                color: _ink(p, s),
                fontSize: 13,
                letterSpacing: 0,
                fontWeight: FontWeight.normal,
              ),
            ),
            if (widget.look == FileLook.large)
              Text(
                e.directory ? _stamp(e) : shortSize(e.size),
                maxLines: 1,
                strutStyle: _strut(12, 14),
                style: TextStyle(color: p.note, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}

/// The small picture of a file, or [icon] until there is one.
class _Picture extends StatefulWidget {
  const _Picture({
    required this.file,
    required this.entry,
    required this.dim,
    required this.icon,
    super.key,
  });

  final String file;
  final FileEntry entry;
  final bool dim;
  final Widget icon;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final e = widget.entry;
    final kind = FileKind.of(e.name, directory: e.directory);
    if (kind != FileKind.pictures &&
        kind != FileKind.videos &&
        endingOf(e.name) != 'apk') {
      return;
    }
    final key = '${widget.file}|${e.changed.millisecondsSinceEpoch}|${e.size}';
    _bytes = FileAccess.keptPicture(key);
    if (_bytes != null) return;
    // A tile that only flies past is not worth a picture.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (!mounted) return;
    final made = await FileAccess.picture(widget.file, key);
    if (mounted && made != null) setState(() => _bytes = made);
  }

  @override
  Widget build(BuildContext context) => _bytes == null
      ? widget.icon
      : Image.memory(
          _bytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          opacity: widget.dim ? const AlwaysStoppedAnimation(0.45) : null,
          errorBuilder: (_, _, _) => widget.icon,
        );
}
