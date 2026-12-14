import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';

/// Find a kanji by what is known of it: its parts, stroke count, school
/// grade, JLPT level, a reading, a meaning or its SKIP code — all of
/// them combine. The kanji are shown as a table cut into groups; a tap
/// opens a kanji's page, a long-press returns it to the search bar.
class KanjiFinderPage extends ConsumerStatefulWidget {
  /// Create the page.
  const KanjiFinderPage({
    required this.onSearch,
    this.radicalsOpen = false,
    this.index,
    super.key,
  });

  /// A ready index to show in place of the installed dictionaries'.
  @visibleForTesting
  final KanjiIndex? index;

  /// Looks a word up; the page closes first.
  final Function(String) onSearch;

  /// Whether the radicals pad starts unfolded.
  final bool radicalsOpen;

  /// Open the page; completes with a kanji to add to the search, or null.
  static Future<String?> open(
    BuildContext context, {
    required Function(String) onSearch,
    bool radicalsOpen = false,
  }) => Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (_) =>
          KanjiFinderPage(onSearch: onSearch, radicalsOpen: radicalsOpen),
    ),
  );

  @override
  ConsumerState<KanjiFinderPage> createState() => _KanjiFinderPageState();
}

/// One line of the lazily built table: a group heading or a row of cells.
class _TableLine {
  _TableLine.heading(this.heading) : cells = const [];
  _TableLine.cells(this.cells) : heading = null;

  final String? heading;
  final List<KanjiInfo> cells;
}

class _KanjiFinderPageState extends ConsumerState<KanjiFinderPage> {
  final KanjiFilter _filter = KanjiFilter();
  KanjiGrouping _grouping = KanjiGrouping.strokes;
  late bool _padOpen = widget.radicalsOpen;
  late Future<KanjiIndex>? _index = widget.index == null
      ? null
      : Future.value(widget.index);

  /// The most strokes any kanji has in KANJIDIC.
  static const int _maxStrokes = 34;

  void _searchWord(String term) {
    Navigator.pop(context);
    widget.onSearch(term);
  }

  String _groupLabel(int? key) {
    if (key == null) return t.kanji_finder_group_other;
    switch (_grouping) {
      case KanjiGrouping.strokes:
        return key == 1
            ? t.kanji_finder_group_strokes_one
            : t.kanji_finder_group_strokes_n(n: key);
      case KanjiGrouping.grade:
        return _gradeLabel(key);
      case KanjiGrouping.jlpt:
        return t.kanji_finder_group_jlpt_n(n: -key);
      case KanjiGrouping.frequency:
        return t.kanji_finder_group_frequency_band(
          from: key * 500 + 1,
          to: key * 500 + 500,
        );
    }
  }

  String _gradeLabel(int grade) => switch (grade) {
    8 => t.kanji_finder_grade_secondary,
    9 || 10 => t.kanji_finder_grade_jinmeiyou,
    _ => t.kanji_finder_group_grade_n(n: grade),
  };

  String _groupingLabel(KanjiGrouping grouping) => switch (grouping) {
    KanjiGrouping.strokes => t.kanji_finder_group_strokes,
    KanjiGrouping.grade => t.kanji_finder_group_grade,
    KanjiGrouping.jlpt => t.kanji_finder_group_jlpt,
    KanjiGrouping.frequency => t.kanji_finder_group_frequency,
  };

  String get _strokesLabel {
    final min = _filter.strokesMin;
    final max = _filter.strokesMax;
    if (min == null && max == null) return t.kanji_finder_strokes;
    final range = min == max ? '$min' : '${min ?? 1}–${max ?? _maxStrokes}';
    return t.kanji_finder_strokes_range(range: range);
  }

  String _withValue(String label, String value) =>
      value.isEmpty ? label : '$label: $value';

  // ---- dialogs ----

  Future<void> _pickStrokes() async {
    var values = RangeValues(
      (_filter.strokesMin ?? 1).toDouble(),
      (_filter.strokesMax ?? _maxStrokes).toDouble(),
    );
    final pills = PillTheme.of(context);
    final result = await showDialog<(int?, int?)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => PillDialog(
          title: Text(t.kanji_finder_strokes),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                values.start == values.end
                    ? '${values.start.round()}'
                    : '${values.start.round()}–${values.end.round()}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: pills.frame,
                  inactiveTrackColor: pills.switchOff,
                  thumbColor: pills.frame,
                  overlayColor: pills.frame.withValues(alpha: 0.3),
                  valueIndicatorColor: pills.frame,
                ),
                child: RangeSlider(
                  values: values,
                  min: 1,
                  max: _maxStrokes.toDouble(),
                  divisions: _maxStrokes - 1,
                  onChanged: (v) => setDialogState(() => values = v),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, (null, null)),
              child: Text(t.dialog_clear),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, (
                values.start.round(),
                values.end.round(),
              )),
              child: Text(t.dialog_set),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    // The whole range is no filter: kanji without a stroke count stay.
    final whole = result.$1 == 1 && result.$2 == _maxStrokes;
    setState(() {
      _filter
        ..strokesMin = whole ? null : result.$1
        ..strokesMax = whole ? null : result.$2;
    });
  }

  /// Pick any number of [options]; completes with the choice, or null
  /// when the dialog was dismissed.
  Future<Set<int>?> _pickSet(
    String title,
    Map<int, String> options,
    Set<int> current,
  ) {
    final chosen = {...current};
    final pills = PillTheme.of(context);
    return showDialog<Set<int>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => PillDialog(
          title: Text(title),
          content: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final option in options.entries)
                _SelectChip(
                  label: option.value,
                  selected: chosen.contains(option.key),
                  pills: pills,
                  onTap: () => setDialogState(() {
                    chosen.contains(option.key)
                        ? chosen.remove(option.key)
                        : chosen.add(option.key);
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, <int>{}),
              child: Text(t.dialog_clear),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, chosen),
              child: Text(t.dialog_set),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickGrades() async {
    // 9 stands for both Jinmeiyō grades.
    final current = {
      for (final g in _filter.grades)
        if (g != 10) g,
    };
    final chosen = await _pickSet(t.kanji_finder_grade, {
      for (var g = 1; g <= 6; g++) g: t.kanji_finder_group_grade_n(n: g),
      8: t.kanji_finder_grade_secondary,
      9: t.kanji_finder_grade_jinmeiyou,
    }, current);
    if (chosen == null || !mounted) return;
    setState(() {
      _filter.grades
        ..clear()
        ..addAll(chosen)
        ..addAll(chosen.contains(9) ? const [10] : const []);
    });
  }

  Future<void> _pickJlpt() async {
    final chosen = await _pickSet(t.kanji_finder_jlpt, {
      for (var level = 4; level >= 1; level--)
        level: t.kanji_finder_group_jlpt_n(n: level),
    }, _filter.jlpt);
    if (chosen == null || !mounted) return;
    setState(() {
      _filter.jlpt
        ..clear()
        ..addAll(chosen);
    });
  }

  Future<String?> _pickText(String title, String hint, String current) {
    final controller = TextEditingController(text: current);
    final pills = PillTheme.of(context);
    return showDialog<String>(
      context: context,
      builder: (context) => PillDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          cursorColor: pills.frame,
          style: TextStyle(color: pills.label),
          decoration: InputDecoration(
            helperText: hint,
            helperMaxLines: 3,
            helperStyle: TextStyle(color: pills.note),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: pills.divider),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: pills.frame, width: 2),
            ),
          ),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: Text(t.dialog_clear),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(t.dialog_set),
          ),
        ],
      ),
    );
  }

  Future<void> _pickGrouping() async {
    final pills = PillTheme.of(context);
    final chosen = await showDialog<KanjiGrouping>(
      context: context,
      builder: (context) => PillDialog(
        title: Text(t.kanji_finder_grouping),
        content: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final grouping in KanjiGrouping.values)
              _SelectChip(
                label: _groupingLabel(grouping),
                selected: grouping == _grouping,
                pills: pills,
                onTap: () => Navigator.pop(context, grouping),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.dialog_cancel),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _grouping = chosen);
  }

  /// Show one of the ready-made tables: a filter and a grouping.
  void _showTable({
    Set<int> grades = const {},
    Set<int> jlpt = const {},
    required KanjiGrouping grouping,
  }) {
    setState(() {
      _filter
        ..clear()
        ..grades.addAll(grades)
        ..jlpt.addAll(jlpt);
      _grouping = grouping;
      _padOpen = false;
    });
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final AppModel appModel = ref.watch(appProvider);
    _index ??= KanjiIndex.load(appModel);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(title: Text(t.kanji_finder)),
      body: FutureBuilder<KanjiIndex>(
        future: _index,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('${snapshot.error}'));
          }
          final index = snapshot.data;
          if (index == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return _buildBody(appModel, index);
        },
      ),
    );
  }

  Widget _buildBody(AppModel appModel, KanjiIndex index) {
    final pills = PillTheme.of(context);
    final Color color = Color(appModel.dictionaryFontColor);
    final double size = appModel.dictionaryFontSize;
    final double pillSize = IconPill.defaultSize(context);
    final bool detail = appModel.kanjiFinderShowReadings;

    final found = index.search(_filter);
    final groups = index.group(found, _grouping);
    final matches = _filter.isEmpty
        ? null
        : {for (final k in found) k.character};

    Widget pill(
      String label,
      VoidCallback? onTap, {
      IconData? icon,
      String? glyph,
      MenuRole? role,
      bool main = false,
      bool opens = true,
    }) => IconPill(
      label: label,
      icon: icon,
      glyph: glyph,
      role: role,
      main: main,
      opens: opens,
      fontSize: pillSize * 0.92,
      onTap: onTap,
    );

    final filters = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        pill(
          _withValue(
            t.kanji_finder_radicals,
            _filter.radicals.map(KanjiIndex.partGlyph).join(),
          ),
          () => setState(() => _padOpen = !_padOpen),
          icon: Icons.grid_view,
          role: MenuRole.call,
          main: true,
          opens: false,
        ),
        pill(
          _strokesLabel,
          _pickStrokes,
          icon: Icons.brush,
          role: MenuRole.share,
        ),
        pill(
          _withValue(
            t.kanji_finder_grade,
            (_filter.grades.where((g) => g != 10).toList()..sort())
                .map((g) => g == 8 ? '中' : (g == 9 ? '人' : '$g'))
                .join(),
          ),
          _pickGrades,
          icon: Icons.school,
          role: MenuRole.message,
        ),
        pill(
          _withValue(
            t.kanji_finder_jlpt,
            (_filter.jlpt.toList()..sort()).map((l) => 'N$l').join(' '),
          ),
          _pickJlpt,
          icon: Icons.workspace_premium,
          role: MenuRole.message,
        ),
        pill(
          _withValue(t.kanji_finder_reading, _filter.reading),
          () async {
            final value = await _pickText(
              t.kanji_finder_reading,
              t.kanji_finder_reading_hint,
              _filter.reading,
            );
            if (value != null && mounted) {
              setState(() => _filter.reading = value);
            }
          },
          glyph: 'ア',
          role: MenuRole.contact,
        ),
        pill(
          _withValue(t.kanji_finder_meaning, _filter.meaning),
          () async {
            final value = await _pickText(
              t.kanji_finder_meaning,
              t.kanji_finder_meaning_hint,
              _filter.meaning,
            );
            if (value != null && mounted) {
              setState(() => _filter.meaning = value);
            }
          },
          icon: Icons.chat_bubble_outline,
          role: MenuRole.contact,
        ),
        pill(
          _withValue(t.kanji_finder_skip, _filter.skip),
          () async {
            final value = await _pickText(
              t.kanji_finder_skip,
              t.kanji_finder_skip_hint,
              _filter.skip,
            );
            if (value != null && mounted) {
              setState(() => _filter.skip = value);
            }
          },
          icon: Icons.dashboard_outlined,
          role: MenuRole.message,
        ),
        pill(
          _groupingLabel(_grouping),
          _pickGrouping,
          icon: Icons.sort,
          role: MenuRole.view,
        ),
        pill(
          t.reset,
          _filter.isEmpty && _grouping == KanjiGrouping.strokes
              ? null
              : () => setState(() {
                  _filter.clear();
                  _grouping = KanjiGrouping.strokes;
                }),
          icon: Icons.restart_alt,
          role: MenuRole.delete,
          opens: false,
        ),
      ],
    );

    final tables = Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        pill(
          t.kanji_finder_table_jouyou,
          () => _showTable(
            grades: const {1, 2, 3, 4, 5, 6, 8},
            grouping: KanjiGrouping.grade,
          ),
          icon: Icons.table_chart_outlined,
          role: MenuRole.view,
        ),
        pill(
          t.kanji_finder_table_jlpt,
          () => _showTable(
            jlpt: const {1, 2, 3, 4},
            grouping: KanjiGrouping.jlpt,
          ),
          icon: Icons.table_chart_outlined,
          role: MenuRole.view,
        ),
        pill(
          t.kanji_finder_table_frequency,
          () => _showTable(grouping: KanjiGrouping.frequency),
          icon: Icons.table_chart_outlined,
          role: MenuRole.view,
        ),
        pill(
          t.kanji_finder_table_jinmeiyou,
          () => _showTable(
            grades: const {9, 10},
            grouping: KanjiGrouping.strokes,
          ),
          icon: Icons.table_chart_outlined,
          role: MenuRole.view,
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t.kanji_finder_show_readings,
              style: TextStyle(color: pills.label, fontSize: pillSize * 0.92),
            ),
            const SizedBox(width: 6),
            PillSwitch(
              value: detail,
              onChanged: (value) => appModel.kanjiFinderShowReadings = value,
            ),
          ],
        ),
      ],
    );

    final divider = Container(height: 1, color: pills.divider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 6), child: filters),
        if (_padOpen)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.34,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: _buildPad(index, matches, color, pills, size),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: divider,
        ),
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 6), child: tables),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: divider,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Text(
            found.isEmpty
                ? (index.hasDictionary || _filter.radicals.isNotEmpty
                      ? t.kanji_finder_none
                      : t.kanji_page_no_data)
                : '${t.kanji_finder_count(n: found.length)} · '
                      '${t.kanji_finder_hint}',
            style: TextStyle(color: pills.note, fontSize: pillSize * 0.85),
          ),
        ),
        Expanded(
          child: _buildTable(appModel, groups, color, pills, size, detail),
        ),
      ],
    );
  }

  Widget _buildPad(
    KanjiIndex index,
    Set<String>? matches,
    Color color,
    PillTheme pills,
    double size,
  ) {
    final byStrokes = <int, List<String>>{};
    for (final e in index.radicals.entries) {
      byStrokes.putIfAbsent(e.value.$1, () => []).add(e.key);
    }
    final strokeCounts = byStrokes.keys.toList()..sort();
    final double cell = size * 1.6;

    Widget radical(String r) {
      final selected = _filter.radicals.contains(r);
      final enabled =
          selected ||
          matches == null ||
          index.radicals[r]!.$2.any(matches.contains);
      return GestureDetector(
        onTap: enabled
            ? () => setState(() {
                selected ? _filter.radicals.remove(r) : _filter.radicals.add(r);
              })
            : null,
        child: Container(
          width: cell,
          height: cell,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? color : Colors.transparent,
            border: Border.all(
              color: enabled
                  ? pills.switchOff
                  : pills.switchOff.withValues(alpha: 0.4),
            ),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            KanjiIndex.partGlyph(r),
            style: TextStyle(
              fontSize: size * 1.05,
              height: 1.1,
              color: selected
                  ? pills.background
                  : (enabled ? color : color.withValues(alpha: 0.3)),
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 3,
      runSpacing: 3,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final n in strokeCounts) ...[
          Container(
            width: cell,
            height: cell,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: pills.note,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$n',
              style: TextStyle(
                color: pills.background,
                fontSize: size * 0.7,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          for (final r in byStrokes[n]!) radical(r),
        ],
      ],
    );
  }

  Widget _buildTable(
    AppModel appModel,
    List<(int?, List<KanjiInfo>)> groups,
    Color color,
    PillTheme pills,
    double size,
    bool detail,
  ) {
    const double gap = 4;
    final double cellHeight = size * (detail ? 2.5 : 2.1);
    final double cellWidth = detail ? size * 5 : cellHeight;
    final String? family = appModel.dictionaryHeadingFontFamily.isEmpty
        ? null
        : appModel.dictionaryHeadingFontFamily;

    return LayoutBuilder(
      builder: (context, constraints) {
        final int columns =
            ((constraints.maxWidth - 16 + gap) / (cellWidth + gap))
                .floor()
                .clamp(1, 1000);

        final lines = <_TableLine>[];
        for (final (key, kanji) in groups) {
          lines.add(_TableLine.heading(_groupLabel(key)));
          for (var i = 0; i < kanji.length; i += columns) {
            lines.add(
              _TableLine.cells(
                kanji.sublist(i, (i + columns).clamp(0, kanji.length)),
              ),
            );
          }
        }

        Widget cell(KanjiInfo k) => GestureDetector(
          onTap: () => KanjiPage.open(
            context,
            character: k.character,
            onSearch: _searchWord,
          ),
          onLongPress: () => Navigator.pop(context, k.character),
          child: Container(
            width: cellWidth,
            height: cellHeight,
            margin: const EdgeInsets.only(right: gap, bottom: gap),
            padding: EdgeInsets.symmetric(horizontal: detail ? 5 : 0),
            decoration: BoxDecoration(
              border: Border.all(color: pills.switchOff, width: 1.25),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisAlignment: detail
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Text(
                  k.character,
                  style: TextStyle(
                    fontSize: size * 1.45,
                    height: 1.1,
                    color: color,
                    fontFamily: family,
                  ),
                ),
                if (detail) ...[
                  const SizedBox(width: 5),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          k.mainReading,
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: size * 0.62,
                            height: 1.2,
                            color: color,
                          ),
                        ),
                        Text(
                          k.mainMeaning,
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: size * 0.58,
                            height: 1.2,
                            color: pills.note,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        );

        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
          itemCount: lines.length,
          itemBuilder: (context, i) {
            final line = lines[i];
            if (line.heading != null) {
              return Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 4),
                child: Row(
                  children: [
                    Text(
                      line.heading!,
                      style: TextStyle(
                        color: pills.note,
                        fontSize: size * 0.7,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(height: 1, color: pills.switchOff),
                    ),
                  ],
                ),
              );
            }
            return Row(children: [for (final k in line.cells) cell(k)]);
          },
        );
      },
    );
  }
}

/// A chip of a choice in a dialog. It marks a selection, not an action,
/// so the selected one is filled.
class _SelectChip extends StatelessWidget {
  const _SelectChip({
    required this.label,
    required this.selected,
    required this.pills,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final PillTheme pills;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? pills.frame : Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? pills.frame : pills.switchOff,
          width: kPillRegularWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? pills.background : pills.label,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }
}
