import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shiroikumanojisho/src/utils/components/dialog_roles.dart';
import 'package:shiroikumanojisho/src/utils/components/filter_look.dart';

/// Preference-backed knobs for the app-wide black/yellow UI, surfaced on
/// the 白い熊 辞書 UI settings page and consumed by [AppModel.darkTheme].
///
/// Modelled on the sister repos' UI pages (kxkb/kojiki): every attribute
/// is a plain Hive-backed value with a black/yellow default, mutating
/// notifies the app model so the running theme re-renders immediately
/// (the whole app IS the live preview).
class UiThemeSettings {
  /// Wrap the given open preferences [box]; [notify] is invoked after
  /// every mutation to re-theme the app.
  UiThemeSettings({required Box box, required VoidCallback notify})
      : _box = box,
        _notify = notify;

  final Box _box;
  final VoidCallback _notify;

  /// Default recent-color seeds, most-recent-first: black, yellow,
  /// white, dim-yellow — the kxkb picker's seed set.
  static const List<int> _recentSeeds = [
    0xFF000000,
    0xFFFFFF00,
    0xFFFFFFFF,
    0xFFC8C800,
  ];

  // ─── Colors ───

  /// Panel/background color for every surface (scaffold, canvas, cards,
  /// dialogs, bars).
  int get backgroundColor =>
      _box.get('ui_background_color', defaultValue: 0xFF000000);
  set backgroundColor(int value) {
    _box.put('ui_background_color', value);
    _notify();
  }

  /// UI text color. Reuses the pre-existing `dark_theme_text_color` key
  /// (the old standalone picker wrote it) with the default flipped to
  /// the black/yellow identity.
  int get textColor =>
      _box.get('dark_theme_text_color', defaultValue: 0xFFFFFF00);
  set textColor(int value) {
    _box.put('dark_theme_text_color', value);
    _notify();
  }

  /// Icon color (toolbar and body icons).
  int get iconColor => _box.get('ui_icon_color', defaultValue: 0xFFFFFF00);
  set iconColor(int value) {
    _box.put('ui_icon_color', value);
    _notify();
  }

  /// Border color: dialog frames, pill button outlines, input focus.
  int get borderColor => _box.get('ui_border_color', defaultValue: 0xFFFFFF00);
  set borderColor(int value) {
    _box.put('ui_border_color', value);
    _notify();
  }

  /// Accent color: sliders, switches, selection highlights, primary.
  /// Defaults to the app's long-standing red accents.
  int get accentColor => _box.get('ui_accent_color', defaultValue: 0xFFFFFF00);
  set accentColor(int value) {
    _box.put('ui_accent_color', value);
    _notify();
  }

  /// The order of the UI page's sections, by section key. Empty means
  /// the page's own order. Travels in the export like every `ui_` key.
  List<String> get sectionOrder =>
      (_box.get('ui_section_order', defaultValue: const <String>[]) as List)
          .cast<String>()
          .toList();
  set sectionOrder(List<String> value) =>
      _box.put('ui_section_order', List<String>.of(value));

  /// The UI page's sections that are unfolded; every other is folded,
  /// which is how a fresh install starts.
  Set<String> get openSections =>
      (_box.get('ui_sections_open', defaultValue: const <String>[]) as List)
          .cast<String>()
          .toSet();
  set openSections(Set<String> value) =>
      _box.put('ui_sections_open', value.toList());

  /// Explanations under a setting and the rule beside them: dim gold.
  int get noteColor => _box.get('ui_note_color', defaultValue: 0xFFC8C800);
  set noteColor(int value) {
    _box.put('ui_note_color', value);
    _notify();
  }

  /// A switch that is off: a darker, opaque shade of the accent.
  int get switchOffColor => _box.get('ui_switch_off_color', defaultValue: 0xFF8C8C00);
  set switchOffColor(int value) {
    _box.put('ui_switch_off_color', value);
    _notify();
  }

  /// Icon of a menu row that starts, loads or connects something.
  int get menuCallColor => _box.get('ui_menu_call_color', defaultValue: 0xFF00FF00);
  set menuCallColor(int value) {
    _box.put('ui_menu_call_color', value);
    _notify();
  }

  /// Icon of a menu row that edits, adds or marks.
  int get menuMessageColor => _box.get('ui_menu_message_color', defaultValue: 0xFF4D94FF);
  set menuMessageColor(int value) {
    _box.put('ui_menu_message_color', value);
    _notify();
  }

  /// Icon of a menu row about a profile.
  int get menuContactColor => _box.get('ui_menu_contact_color', defaultValue: 0xFF00FFFF);
  set menuContactColor(int value) {
    _box.put('ui_menu_contact_color', value);
    _notify();
  }

  /// Icon of a menu row that copies, shares, exports or backs up.
  int get menuShareColor => _box.get('ui_menu_share_color', defaultValue: 0xFFFF8000);
  set menuShareColor(int value) {
    _box.put('ui_menu_share_color', value);
    _notify();
  }

  /// Icon of a menu row that hides, mutes or stops.
  int get menuBlockColor => _box.get('ui_menu_block_color', defaultValue: 0xFFFF00FF);
  set menuBlockColor(int value) {
    _box.put('ui_menu_block_color', value);
    _notify();
  }

  /// A row or button that deletes: icon, frame and label.
  int get menuDeleteColor => _box.get('ui_menu_delete_color', defaultValue: 0xFFFF0000);
  set menuDeleteColor(int value) {
    _box.put('ui_menu_delete_color', value);
    _notify();
  }

  // ─── Typography ───

  /// Font family name, '' = the target language's default family.
  /// External fonts registered via [loadExternalFonts] are addressed by
  /// their file basename.
  String get fontFamily => _box.get('ui_font_family', defaultValue: '');
  set fontFamily(String value) {
    _box.put('ui_font_family', value);
    _notify();
  }

  /// The scale of all text: the phone's own font size, [phone], times the
  /// [percent] of [fontScale].
  static TextScaler textScaler(TextScaler phone, int percent) =>
      TextScaler.linear(phone.scale(16) / 16 * percent / 100);

  /// Global text scale, percent (50–200).
  int get fontScale => _box.get('ui_font_scale', defaultValue: 100);
  set fontScale(int value) {
    _box.put('ui_font_scale', value);
    _notify();
  }

  /// Base font weight, 100–900 in hundreds.
  int get fontWeight => _box.get('ui_font_weight', defaultValue: 400);
  set fontWeight(int value) {
    _box.put('ui_font_weight', value);
    _notify();
  }

  /// The [FontWeight] for [fontWeight].
  FontWeight get fontWeightValue =>
      FontWeight.values[(fontWeight ~/ 100 - 1).clamp(0, 8)];

  // ─── Shapes and borders ───

  /// Dialog frame border width, dp; 0 removes the border.
  double get dialogBorderWidth =>
      _box.get('ui_dialog_border_width', defaultValue: 2.0);
  set dialogBorderWidth(double value) {
    _box.put('ui_dialog_border_width', value);
    _notify();
  }

  /// Dialog corner radius, dp.
  double get dialogCornerRadius =>
      _box.get('ui_dialog_corner_radius', defaultValue: 16.0);
  set dialogCornerRadius(double value) {
    _box.put('ui_dialog_corner_radius', value);
    _notify();
  }

  /// Pill (TextButton) outline width, dp; 0 removes the outline.
  double get buttonBorderWidth =>
      _box.get('ui_button_border_width', defaultValue: 1.5);
  set buttonBorderWidth(double value) {
    _box.put('ui_button_border_width', value);
    _notify();
  }

  /// Pill (TextButton) corner radius, dp; high values read as stadium.
  double get buttonCornerRadius =>
      _box.get('ui_button_corner_radius', defaultValue: 24.0);
  set buttonCornerRadius(double value) {
    _box.put('ui_button_corner_radius', value);
    _notify();
  }

  // ─── Filters ───

  /// Frame of a filter chip, token or segment that is on, dp.
  double get filterOnWidth =>
      (_box.get('ui_filter_on_width', defaultValue: 3.0) as num).toDouble();
  set filterOnWidth(double value) {
    _box.put('ui_filter_on_width', value);
    _notify();
  }

  /// Frame of a filter chip that is off, dp.
  double get filterOffWidth =>
      (_box.get('ui_filter_off_width', defaultValue: 1.25) as num).toDouble();
  set filterOffWidth(double value) {
    _box.put('ui_filter_off_width', value);
    _notify();
  }

  /// Blur of the glow around a filter that is on, dp; 0 for none.
  double get filterGlow =>
      (_box.get('ui_filter_glow', defaultValue: 6.0) as num).toDouble();
  set filterGlow(double value) {
    _box.put('ui_filter_glow', value);
    _notify();
  }

  /// Height of the share bar's segments, dp.
  double get filterBarHeight =>
      (_box.get('ui_filter_bar_height', defaultValue: 6.0) as num).toDouble();
  set filterBarHeight(double value) {
    _box.put('ui_filter_bar_height', value);
    _notify();
  }

  /// Opacity of the share bar's other segments while one is chosen.
  double get filterBarDim =>
      (_box.get('ui_filter_bar_dim', defaultValue: 0.38) as num).toDouble();
  set filterBarDim(double value) {
    _box.put('ui_filter_bar_dim', value);
    _notify();
  }

  /// The badge on the fold button.
  int get filterBadgeColor =>
      _box.get('ui_filter_badge_color', defaultValue: 0xFFFFFF00);
  set filterBadgeColor(int value) {
    _box.put('ui_filter_badge_color', value);
    _notify();
  }

  /// Whether the fold-under of [screen] is open, its size, and the order
  /// and pins of its chips. Kept per screen; travels in the export like
  /// every `ui_` key.
  FilterLayout filterLayout(String screen) => FilterLayout(
        read: (key) => _box.get('ui_filters_${screen}_$key'),
        write: (key, value) => _box.put('ui_filters_${screen}_$key', value),
      );

  /// Forget the order and the pins of every screen's filter chips; the
  /// open state and the size of the fold-unders stay.
  void resetFilterOrder() {
    final keys = [
      for (final key in _box.keys)
        if (key is String &&
            key.startsWith('ui_filters_') &&
            (key.endsWith('_pins') ||
                key.endsWith('_groups') ||
                key.contains('_chips_')))
          key,
    ];
    _box.deleteAll(keys);
    _notify();
  }

  // ─── File dialog and share dialog ───

  /// The colours of the two dialogs that were set; the others follow the
  /// theme.
  Map<DialogRole, Color> get dialogColors => {
    for (final role in DialogRole.values)
      if (_box.get('ui_dialog_color_${role.name}') case final int color)
        role: Color(color),
  };

  /// Set the colour of [role].
  void setDialogColor(DialogRole role, int color) {
    _box.put('ui_dialog_color_${role.name}', color);
    _notify();
  }

  /// Let the colours of the share dialog ([ofShare]) or of the file dialog
  /// follow the theme again.
  void resetDialogColors({required bool ofShare}) {
    _box.deleteAll([
      for (final role in DialogRole.values)
        if (role.ofShare == ofShare) 'ui_dialog_color_${role.name}',
    ]);
    _notify();
  }

  /// What the file dialog remembers: order, looks, directories used last.
  late final DialogStore fileStore = _store('ui_files_');

  /// What the share dialog remembers: order, hidden apps, direct targets,
  /// edits.
  late final DialogStore shareStore = _store('ui_share_');

  DialogStore _store(String prefix) => DialogStore(
    read: (key) => _box.get('$prefix$key'),
    write: (values) => _box.putAll({
      for (final entry in values.entries) '$prefix${entry.key}': entry.value,
    }),
  );

  /// The path of the tag list all 白い熊 apps read; '' = none.
  String get tagList => _box.get('ui_files_tag_list', defaultValue: '');
  set tagList(String value) {
    _box.put('ui_files_tag_list', value);
    _notify();
  }

  // ─── Export directory ───

  /// Plain filesystem directory for UI-settings exports; '' = unset.
  /// Device-local by design — deliberately excluded from exports.
  String get exportDirectory =>
      _box.get('ui_export_directory', defaultValue: '');
  set exportDirectory(String value) {
    _box.put('ui_export_directory', value);
    _notify();
  }

  // ─── Recent colors (picker presets) ───

  /// Most-recent-first, deduped, max 8, seeded like the kxkb picker.
  List<int> get recentColors => List<int>.from(
      _box.get('ui_recent_colors', defaultValue: _recentSeeds));

  /// Record [color] as most recent.
  void pushRecentColor(int color) {
    final colors = recentColors;
    colors.remove(color);
    colors.insert(0, color);
    _box.put('ui_recent_colors', colors.take(8).toList());
  }

  // ─── External fonts ───

  /// Families registered by [loadExternalFonts] this session, by
  /// display name (file basename without extension).
  final List<String> externalFontFamilies = [];

  /// The on-device directory external fonts are imported into.
  static Future<Directory> fontsDirectory() async {
    final appDocDir = await getApplicationDocumentsDirectory();
    return Directory(path.join(appDocDir.path, 'fonts'));
  }

  /// Register every `.ttf`/`.otf` in the fonts directory with the
  /// engine, keyed by basename. Safe to call repeatedly (re-loading an
  /// already-registered family is a no-op at the engine level); bad
  /// files are skipped silently, matching the kxkb behavior.
  Future<void> loadExternalFonts() async {
    externalFontFamilies.clear();
    final dir = await fontsDirectory();
    if (!dir.existsSync()) {
      return;
    }
    final files = dir
        .listSync()
        .whereType<File>()
        .where((file) => const ['.ttf', '.otf']
            .contains(path.extension(file.path).toLowerCase()))
        .toList()
      ..sort((a, b) =>
          a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    for (final file in files) {
      final family = path.basenameWithoutExtension(file.path);
      try {
        final loader = FontLoader(family)
          ..addFont(Future.value(
              ByteData.sublistView(file.readAsBytesSync())));
        await loader.load();
        externalFontFamilies.add(family);
      } catch (e) {
        // Unparseable font: skip, keep the rest.
        debugPrint('loadExternalFonts: skipped $family: $e');
      }
    }
  }

  /// Copy [source] (a picked .ttf/.otf) into the fonts directory and
  /// register it. Returns the family name, or null if rejected.
  Future<String?> importFont(File source) async {
    final extension = path.extension(source.path).toLowerCase();
    if (!const ['.ttf', '.otf'].contains(extension)) {
      return null;
    }
    final dir = await fontsDirectory();
    dir.createSync(recursive: true);
    final target = File(path.join(dir.path, path.basename(source.path)));
    source.copySync(target.path);
    await loadExternalFonts();
    return path.basenameWithoutExtension(target.path);
  }
}
