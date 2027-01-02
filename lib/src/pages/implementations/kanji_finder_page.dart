import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';

/// A filter of the finder that is more than a chip: its editor opens as
/// a panel of its own inside the fold-under.
enum KanjiFinderPanel {
  /// The radicals pad.
  radicals,

  /// The stroke-count range.
  strokes,

  /// The reading box.
  reading,

  /// The meaning box.
  meaning,

  /// The SKIP code box.
  skip,
}

/// What a finder screen shows. It outlives the screen, so that "forward"
/// (see [ScreenTrail]) reopens the finder as it was left.
class KanjiFinderSession {
  /// Create a session with [panel] open.
  KanjiFinderSession({this.panel, this.openFold = false});

  /// The filters set.
  final KanjiFilter filter = KanjiFilter();

  /// How the table is cut into groups.
  KanjiGrouping grouping = KanjiGrouping.strokes;

  /// The open panel, if any.
  KanjiFinderPanel? panel;

  /// Whether the fold-under is to be unfolded when the screen is shown.
  bool openFold;

  /// How far the table is scrolled.
  double scrollOffset = 0;
}

/// Find a kanji by what is known of it: its parts, stroke count, school
/// grade, JLPT level, frequency, a reading, a meaning or its SKIP code —
/// all of them combine. The screen has the one filter look of the 白い熊
/// apps: a search field that reads what is typed as a reading, a meaning
/// or a SKIP code, with the count; a share bar of the grouping in force;
/// the row of what is on; and the fold-under with every filter. The kanji
/// are shown as a table cut into groups; a tap opens a kanji's page on
/// top of this one, a long-press returns the kanji to the search bar.
class KanjiFinderPage extends ConsumerStatefulWidget {
  /// Create the page.
  const KanjiFinderPage({
    required this.session,
    required this.onPick,
    this.index,
    super.key,
  });

  /// A ready index to show in place of the installed dictionaries'.
  @visibleForTesting
  final KanjiIndex? index;

  /// The filters, grouping and open panel of this screen.
  final KanjiFinderSession session;

  /// Takes a kanji chosen by a long-press; the look-up chain closes
  /// first.
  final Function(String) onPick;

  /// The key under which the screen keeps its filter layout.
  static const String filterScreen = 'kanji_finder';

  /// Open the page as a screen of the look-up chain; with [radicalsOpen]
  /// the fold-under opens on the radicals pad.
  static Future<void> open(
    BuildContext context, {
    required Function(String) onPick,
    bool radicalsOpen = false,
  }) {
    final session = KanjiFinderSession(
      panel: radicalsOpen ? KanjiFinderPanel.radicals : null,
      openFold: radicalsOpen,
    );
    Route<void> create() => TrailMaterialRoute<void>(
      reopen: create,
      builder: (_) => KanjiFinderPage(session: session, onPick: onPick),
    );
    return ScreenTrail.push<void>(Navigator.of(context), create);
  }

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

/// A ready-made table: a filter and a grouping.
class _Table {
  const _Table(
    this.id,
    this.grouping, {
    this.grades = const {},
    this.jlpt = const {},
  });

  final String id;
  final KanjiGrouping grouping;
  final Set<int> grades;
  final Set<int> jlpt;
}

class _KanjiFinderPageState extends ConsumerState<KanjiFinderPage> {
  KanjiFinderSession get _session => widget.session;
  KanjiFilter get _filter => _session.filter;
  KanjiGrouping get _grouping => _session.grouping;

  late Future<KanjiIndex>? _index = widget.index == null
      ? null
      : Future.value(widget.index);

  late final TextEditingController _queryText = TextEditingController(
    text: _filter.query,
  );
  late final TextEditingController _readingText = TextEditingController(
    text: _filter.reading,
  );
  late final TextEditingController _meaningText = TextEditingController(
    text: _filter.meaning,
  );
  late final TextEditingController _skipText = TextEditingController(
    text: _filter.skip,
  );
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: _session.scrollOffset,
  )..addListener(() => _session.scrollOffset = _scroll.offset);

  /// Whether a box holds an expression that cannot be read yet; the
  /// filter then keeps its last good value.
  bool _queryInvalid = false;
  bool _readingInvalid = false;
  bool _meaningInvalid = false;

  /// The states each grouping has in the whole index, by group id; read
  /// once per index.
  KanjiIndex? _statesOf;
  Map<String, List<int>> _states = const {};

  /// The most strokes any kanji has in KANJIDIC.
  static const int _maxStrokes = 34;

  static const List<_Table> _tables = [
    _Table(
      'jouyou',
      KanjiGrouping.grade,
      grades: {1, 2, 3, 4, 5, 6, 8},
    ),
    _Table('jlpt', KanjiGrouping.jlpt, jlpt: {1, 2, 3, 4}),
    _Table('frequency', KanjiGrouping.frequency),
    _Table('jinmeiyou', KanjiGrouping.strokes, grades: {9, 10}),
  ];

  FilterLayout get _layout => ref
      .read(appProvider)
      .uiTheme
      .filterLayout(KanjiFinderPage.filterScreen);

  @override
  void initState() {
    super.initState();
    if (_session.openFold) {
      _session.openFold = false;
      _layout.open = true;
    }
  }

  @override
  void dispose() {
    _queryText.dispose();
    _readingText.dispose();
    _meaningText.dispose();
    _skipText.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// A long-press on a kanji: leave the chain and hand the kanji over.
  void _pick(String kanji) {
    ScreenTrail.closeAll(context);
    widget.onPick(kanji);
  }

  /// Open [panel] in the fold-under, or close it when it is the open one.
  void _togglePanel(KanjiFinderPanel panel) {
    FocusScope.of(context).unfocus();
    setState(() {
      _session.panel = _session.panel == panel ? null : panel;
      if (_session.panel != null) _layout.open = true;
    });
  }

  /// Switch every filter off and go back to the table by strokes.
  void _clearAll() => setState(() {
    _filter.clear();
    _session
      ..grouping = KanjiGrouping.strokes
      ..panel = null;
    _queryText.clear();
    _readingText.clear();
    _meaningText.clear();
    _skipText.clear();
    _queryInvalid = false;
    _readingInvalid = false;
    _meaningInvalid = false;
  });

  /// Show one of the ready-made tables: a filter and a grouping.
  void _showTable(_Table table) {
    _clearAll();
    setState(() {
      _filter
        ..grades.addAll(table.grades)
        ..jlpt.addAll(table.jlpt);
      _session.grouping = table.grouping;
    });
  }

  /// Whether what is shown is [table] and nothing else.
  bool _isTable(_Table table) {
    final f = _filter;
    bool same(Set<int> a, Set<int> b) =>
        a.length == b.length && a.containsAll(b);
    return _grouping == table.grouping &&
        same(f.grades, table.grades) &&
        same(f.jlpt, table.jlpt) &&
        f.bands.isEmpty &&
        f.radicals.isEmpty &&
        f.strokesMin == null &&
        f.strokesMax == null &&
        f.reading.isEmpty &&
        f.meaning.isEmpty &&
        f.skip.isEmpty &&
        f.query.isEmpty &&
        (table.grades.isNotEmpty ||
            table.jlpt.isNotEmpty ||
            table.grouping != KanjiGrouping.strokes);
  }

  String _tableLabel(String id) => switch (id) {
    'jouyou' => t.kanji_finder_table_jouyou,
    'jlpt' => t.kanji_finder_table_jlpt,
    'frequency' => t.kanji_finder_table_frequency,
    _ => t.kanji_finder_table_jinmeiyou,
  };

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
        return _bandLabel(key);
    }
  }

  String _gradeLabel(int grade) => switch (grade) {
    0 => t.kanji_finder_grade_none,
    8 => t.kanji_finder_grade_secondary,
    9 || 10 => t.kanji_finder_grade_jinmeiyou,
    _ => t.kanji_finder_group_grade_n(n: grade),
  };

  String _jlptLabel(int level) => level == 0
      ? t.kanji_finder_jlpt_none
      : t.kanji_finder_group_jlpt_n(n: level);

  String _bandLabel(int band) => band < 0
      ? t.kanji_finder_frequency_none
      : t.kanji_finder_group_frequency_band(
          from: band * KanjiIndex.bandSize + 1,
          to: band * KanjiIndex.bandSize + KanjiIndex.bandSize,
        );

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

  // ---- states: grade, JLPT level, frequency band ----

  static int _gradeKey(KanjiInfo k) => k.grade == 10 ? 9 : (k.grade ?? 0);
  static int _jlptKey(KanjiInfo k) => k.jlpt ?? 0;

  /// The state group of the grouping in force, if it has one.
  String? get _stateGroup => switch (_grouping) {
    KanjiGrouping.grade => 'grade',
    KanjiGrouping.jlpt => 'jlpt',
    KanjiGrouping.frequency => 'frequency',
    KanjiGrouping.strokes => null,
  };

  /// The states of each group in the whole index, none last.
  void _readStates(KanjiIndex index) {
    if (identical(_statesOf, index)) return;
    final grades = <int>{};
    final levels = <int>{};
    final bands = <int>{};
    for (final k in index.kanji) {
      grades.add(_gradeKey(k));
      levels.add(_jlptKey(k));
      bands.add(KanjiIndex.bandOf(k));
    }
    List<int> ordered(Set<int> keys, int none, {bool descending = false}) => [
      ...(keys.where((k) => k != none).toList()
        ..sort((a, b) => descending ? b.compareTo(a) : a.compareTo(b))),
      if (keys.contains(none)) none,
    ];
    _statesOf = index;
    _states = {
      'grade': ordered(grades, 0),
      // Level 4 is the easiest: first.
      'jlpt': ordered(levels, 0, descending: true),
      'frequency': ordered(bands, -1),
    };
  }

  /// The chosen states of [group].
  Set<int> _chosen(String group) => switch (group) {
    'grade' => {
      for (final g in _filter.grades)
        if (g != 10) g,
    },
    'jlpt' => _filter.jlpt,
    _ => _filter.bands,
  };

  /// Choose exactly [states] in [group]; empty for all.
  void _setStates(String group, Set<int> states) => setState(() {
    switch (group) {
      case 'grade':
        _filter.grades
          ..clear()
          ..addAll(states)
          ..addAll(states.contains(9) ? const [10] : const []);
      case 'jlpt':
        _filter.jlpt
          ..clear()
          ..addAll(states);
      default:
        _filter.bands
          ..clear()
          ..addAll(states);
    }
  });

  /// How many kanji each state of [group] would show, under every other
  /// filter.
  Map<int, int> _counts(KanjiIndex index, String group) {
    final base = _filter.copy();
    final int Function(KanjiInfo) key;
    switch (group) {
      case 'grade':
        base.grades.clear();
        key = _gradeKey;
      case 'jlpt':
        base.jlpt.clear();
        key = _jlptKey;
      default:
        base.bands.clear();
        key = KanjiIndex.bandOf;
    }
    final counts = <int, int>{};
    for (final k in index.search(base)) {
      counts.update(key(k), (n) => n + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  /// The colour of the [i]th state; [none] in the dim off colour.
  Color _stateColor(PillTheme pills, int i, bool none) {
    if (none) return pills.switchOff;
    final palette = [
      pills.role(MenuRole.call),
      pills.role(MenuRole.contact),
      pills.role(MenuRole.message),
      pills.role(MenuRole.block),
      pills.role(MenuRole.share),
      pills.role(MenuRole.delete),
      pills.frame,
      Color.lerp(
        pills.role(MenuRole.contact),
        pills.role(MenuRole.message),
        0.5,
      )!,
    ];
    return palette[i % palette.length];
  }

  String _stateLabel(String group, int key) => switch (group) {
    'grade' => _gradeLabel(key),
    'jlpt' => _jlptLabel(key),
    _ => _bandLabel(key),
  };

  int _noneKey(String group) => group == 'frequency' ? -1 : 0;

  // ---- the filter set ----

  FilterSet _filterSet(
    KanjiIndex index,
    AppModel appModel,
    PillTheme pills,
    Map<String, Map<int, int>> counts,
  ) {
    FilterGroupSpec stateGroup(
      String id,
      String title,
      IconData icon,
      MenuRole role,
    ) {
      final keys = _states[id] ?? const [];
      final chosen = _chosen(id);
      final count = counts[id]!;
      return FilterGroupSpec(
        id: id,
        title: title,
        icon: icon,
        role: role,
        fixedFirstChip: true,
        chips: [
          FilterChipSpec(
            id: 'all',
            label: t.kanji_finder_filter_all,
            icon: Icons.apps,
            on: chosen.isEmpty,
            token: false,
            count: count.values.fold<int>(0, (a, b) => a + b),
            onTap: () => _setStates(id, const {}),
          ),
          for (var i = 0; i < keys.length; i++)
            FilterChipSpec(
              id: '${keys[i]}',
              label: _stateLabel(id, keys[i]),
              color: _stateColor(pills, i, keys[i] == _noneKey(id)),
              on: chosen.contains(keys[i]),
              count: count[keys[i]] ?? 0,
              onTap: () => _setStates(
                id,
                chosen.contains(keys[i])
                    ? ({...chosen}..remove(keys[i]))
                    : {...chosen, keys[i]},
              ),
            ),
        ],
      );
    }

    FilterChipSpec find(
      KanjiFinderPanel panel,
      String label,
      String value, {
      IconData? icon,
      String? glyph,
    }) => FilterChipSpec(
      id: panel.name,
      label: label,
      icon: icon,
      glyph: glyph,
      on: value.isNotEmpty,
      opens: true,
      open: _session.panel == panel,
      tokenLabel: _withValue(label, value),
      onTap: () => _togglePanel(panel),
      onClear: () => _clearPanel(panel),
    );

    return FilterSet(
      layout: _layout,
      fixedFirstGroup: _stateGroup,
      fixedLastGroup: 'grouping',
      defaultPins: const ['find/radicals', 'find/reading', 'find/meaning'],
      onLayoutChanged: () => setState(() {}),
      onClearAll: _clearAll,
      onOpenSettings: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const JishoUiSettingsPage(initialSection: 'filters'),
        ),
      ),
      groups: [
        stateGroup('grade', t.kanji_finder_grade, Icons.school, MenuRole.call),
        stateGroup(
          'jlpt',
          t.kanji_finder_jlpt,
          Icons.workspace_premium,
          MenuRole.message,
        ),
        stateGroup(
          'frequency',
          t.kanji_finder_frequency,
          Icons.trending_up,
          MenuRole.share,
        ),
        FilterGroupSpec(
          id: 'find',
          title: t.kanji_finder_find_by,
          icon: Icons.manage_search,
          role: MenuRole.contact,
          chips: [
            find(
              KanjiFinderPanel.radicals,
              t.kanji_finder_radicals,
              _filter.radicals.map(KanjiIndex.partGlyph).join(),
              icon: Icons.grid_view,
            ),
            FilterChipSpec(
              id: KanjiFinderPanel.strokes.name,
              label: t.kanji_finder_strokes,
              icon: Icons.brush,
              on: _filter.strokesMin != null || _filter.strokesMax != null,
              opens: true,
              open: _session.panel == KanjiFinderPanel.strokes,
              tokenLabel: _strokesLabel,
              onTap: () => _togglePanel(KanjiFinderPanel.strokes),
              onClear: () => _clearPanel(KanjiFinderPanel.strokes),
            ),
            find(
              KanjiFinderPanel.reading,
              t.kanji_finder_reading,
              _filter.reading,
              glyph: 'ア',
            ),
            find(
              KanjiFinderPanel.meaning,
              t.kanji_finder_meaning,
              _filter.meaning,
              icon: Icons.chat_bubble_outline,
            ),
            find(
              KanjiFinderPanel.skip,
              t.kanji_finder_skip,
              _filter.skip,
              icon: Icons.dashboard_outlined,
            ),
          ],
        ),
        FilterGroupSpec(
          id: 'tables',
          title: t.kanji_finder_tables,
          icon: Icons.table_chart_outlined,
          role: MenuRole.view,
          chips: [
            for (final table in _tables)
              FilterChipSpec(
                id: table.id,
                label: _tableLabel(table.id),
                on: _isTable(table),
                token: false,
                explanation: t.kanji_finder_table_explanation,
                onTap: () => _isTable(table) ? _clearAll() : _showTable(table),
              ),
          ],
        ),
        FilterGroupSpec(
          id: 'view',
          title: t.kanji_finder_view,
          icon: Icons.visibility_outlined,
          role: MenuRole.view,
          chips: [
            FilterChipSpec(
              id: 'readings',
              label: t.kanji_finder_show_readings,
              on: appModel.kanjiFinderShowReadings,
              token: false,
              onTap: () => appModel.kanjiFinderShowReadings =
                  !appModel.kanjiFinderShowReadings,
            ),
          ],
        ),
        FilterGroupSpec(
          id: 'grouping',
          title: t.kanji_finder_grouping,
          icon: Icons.sort,
          role: MenuRole.view,
          fixedFirstChip: true,
          chips: [
            for (final grouping in KanjiGrouping.values)
              FilterChipSpec(
                id: grouping.name,
                label: _groupingLabel(grouping),
                on: grouping == _grouping,
                token: grouping != KanjiGrouping.strokes,
                onTap: () => setState(() => _session.grouping = grouping),
                onClear: () =>
                    setState(() => _session.grouping = KanjiGrouping.strokes),
              ),
          ],
        ),
      ],
    );
  }

  // ---- panels ----

  /// Whether the filter of [panel] is not set.
  bool _isUnset(KanjiFinderPanel panel) => switch (panel) {
    KanjiFinderPanel.radicals => _filter.radicals.isEmpty,
    KanjiFinderPanel.strokes =>
      _filter.strokesMin == null && _filter.strokesMax == null,
    KanjiFinderPanel.reading => _readingText.text.isEmpty,
    KanjiFinderPanel.meaning => _meaningText.text.isEmpty,
    KanjiFinderPanel.skip => _skipText.text.isEmpty,
  };

  /// Remove the filter of [panel]; the panel stays as it is.
  void _clearPanel(KanjiFinderPanel panel) => setState(() {
    switch (panel) {
      case KanjiFinderPanel.radicals:
        _filter.radicals.clear();
      case KanjiFinderPanel.strokes:
        _filter
          ..strokesMin = null
          ..strokesMax = null;
      case KanjiFinderPanel.reading:
        _readingText.clear();
        _filter.reading = '';
        _readingInvalid = false;
      case KanjiFinderPanel.meaning:
        _meaningText.clear();
        _filter.meaning = '';
        _meaningInvalid = false;
      case KanjiFinderPanel.skip:
        _skipText.clear();
        _filter.skip = '';
    }
  });

  Widget _strokesPanel(PillTheme pills) {
    final values = RangeValues(
      (_filter.strokesMin ?? 1).toDouble(),
      (_filter.strokesMax ?? _maxStrokes).toDouble(),
    );
    return Row(
      children: [
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(64),
          child: Text(
            values.start == values.end
                ? '${values.start.round()}'
                : '${values.start.round()}–${values.end.round()}',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: pills.label),
          ),
        ),
        Expanded(
          child: SliderTheme(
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
              onChanged: (v) => setState(() {
                final int min = v.start.round();
                final int max = v.end.round();
                // The whole range is no filter: kanji without a stroke
                // count stay.
                final whole = min == 1 && max == _maxStrokes;
                _filter
                  ..strokesMin = whole ? null : min
                  ..strokesMax = whole ? null : max;
              }),
            ),
          ),
        ),
      ],
    );
  }

  /// The box of a typed filter. The list follows every keystroke; the
  /// keyboard's Enter closes the panel.
  Widget _textPanel(
    PillTheme pills, {
    required KanjiFinderPanel panel,
    required TextEditingController controller,
    required String hint,
    required ValueChanged<String> onChanged,
    bool invalid = false,
    bool syntax = false,
  }) => TextField(
    key: ValueKey(panel),
    controller: controller,
    autofocus: true,
    autocorrect: false,
    enableSuggestions: false,
    textInputAction: TextInputAction.done,
    cursorColor: pills.frame,
    style: TextStyle(color: pills.label),
    decoration: InputDecoration(
      isDense: true,
      helperText: invalid ? t.kanji_finder_pattern_invalid : hint,
      helperMaxLines: 3,
      helperStyle: TextStyle(
        color: invalid ? pills.role(MenuRole.delete) : pills.note,
      ),
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: pills.divider),
      ),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: pills.frame, width: 2),
      ),
      suffixIcon: syntax
          ? IconButton(
              tooltip: t.kanji_finder_syntax,
              icon: Icon(Icons.info_outline, color: pills.frame),
              onPressed: _showSyntax,
            )
          : null,
    ),
    onChanged: onChanged,
    onSubmitted: (_) => _togglePanel(panel),
  );

  /// The editor of [panel], with the pill that clears its filter.
  Widget _buildPanel(
    KanjiFinderPanel panel,
    KanjiIndex index,
    Set<String>? matches,
    Color color,
    PillTheme pills,
    double size,
  ) {
    final Widget editor = switch (panel) {
      KanjiFinderPanel.radicals => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.34,
        ),
        child: SingleChildScrollView(
          child: DictionaryText(child: _buildPad(index, matches, color, pills, size)),
        ),
      ),
      KanjiFinderPanel.strokes => _strokesPanel(pills),
      KanjiFinderPanel.reading => _textPanel(
        pills,
        panel: panel,
        controller: _readingText,
        hint: t.kanji_finder_reading_hint,
        invalid: _readingInvalid,
        syntax: true,
        onChanged: (value) => setState(() {
          _readingInvalid = KanjiPattern.isInvalid(value, reading: true);
          if (!_readingInvalid) _filter.reading = value.trim();
        }),
      ),
      KanjiFinderPanel.meaning => _textPanel(
        pills,
        panel: panel,
        controller: _meaningText,
        hint: t.kanji_finder_meaning_hint,
        invalid: _meaningInvalid,
        syntax: true,
        onChanged: (value) => setState(() {
          _meaningInvalid = KanjiPattern.isInvalid(value, reading: false);
          if (!_meaningInvalid) _filter.meaning = value.trim();
        }),
      ),
      KanjiFinderPanel.skip => _textPanel(
        pills,
        panel: panel,
        controller: _skipText,
        hint: t.kanji_finder_skip_hint,
        onChanged: (value) => setState(() => _filter.skip = value.trim()),
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: editor),
        const SizedBox(width: 8),
        _ClearPill(
          tooltip: t.kanji_finder_clear_filter,
          pills: pills,
          onTap: _isUnset(panel) ? null : () => _clearPanel(panel),
        ),
      ],
    );
  }

  /// The page-size sheet on what the search field and the reading and
  /// meaning boxes accept.
  void _showSyntax() {
    final pills = PillTheme.of(context);
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final double size = base.fontSize ?? 14;

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(
        text,
        style: base.copyWith(
          color: pills.frame,
          fontSize: size * 1.15,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    Widget subheading(String text) => Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Text(
        text,
        style: base.copyWith(color: pills.label, fontWeight: FontWeight.bold),
      ),
    );
    Widget para(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(text, style: base.copyWith(color: pills.label)),
    );
    // What to type, and what it does.
    Widget row(String code, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: size * 8.4,
            child: Text(
              code,
              style: base.copyWith(
                color: pills.frame,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Expanded(
            child: Text(text, style: base.copyWith(color: pills.label)),
          ),
        ],
      ),
    );

    showDialog<void>(
      context: context,
      builder: (context) => PillDialog(
        insetPadding: const EdgeInsets.all(12),
        title: Text(t.kanji_finder_syntax),
        content: SizedBox(
          width: double.maxFinite,
          height: MediaQuery.sizeOf(context).height,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(t.kanji_help_field_title),
                para(t.kanji_help_field),
                row('やす', t.kanji_help_ex_field_reading),
                row('sister', t.kanji_help_ex_field_meaning),
                row('1-2', t.kanji_help_ex_field_skip),
                heading(t.kanji_finder_meaning),
                subheading(t.kanji_help_words_title),
                para(t.kanji_help_words),
                row('brother', t.kanji_help_ex_prefix),
                row('big tree', t.kanji_help_ex_all),
                subheading(t.kanji_help_exact_title),
                para(t.kanji_help_exact),
                row('"sun"', t.kanji_help_ex_exact),
                row('"day off"', t.kanji_help_ex_phrase),
                heading(t.kanji_finder_reading),
                para(t.kanji_help_reading),
                row('やす', t.kanji_help_ex_reading),
                heading(t.kanji_finder_skip),
                para(t.kanji_help_skip),
                heading(t.kanji_help_regex_title),
                para(t.kanji_help_regex),
                para(t.kanji_help_regex_meaning),
                para(t.kanji_help_regex_reading),
                subheading(t.kanji_help_symbols_title),
                row('.', t.kanji_help_re_any),
                row('*', t.kanji_help_re_star),
                row('+', t.kanji_help_re_plus),
                row('?', t.kanji_help_re_optional),
                row('a|b', t.kanji_help_re_or),
                row('( )', t.kanji_help_re_group),
                row('[abc]', t.kanji_help_re_set),
                row('[^abc]', t.kanji_help_re_not_set),
                row('^', t.kanji_help_re_start),
                row(r'$', t.kanji_help_re_end),
                row(r'\b', t.kanji_help_re_boundary),
                row('{2,3}', t.kanji_help_re_count),
                row(r'\.  \?  \/', t.kanji_help_re_escape),
                subheading(t.kanji_help_examples_title),
                row(r'/^brother$/', t.kanji_help_ex_re_exact),
                row('/water|river/', t.kanji_help_ex_re_or),
                row(r'/ing$/', t.kanji_help_ex_re_end),
                row(r'/\bsun\b/', t.kanji_help_ex_re_word),
                row('/^かん/', t.kanji_help_ex_re_reading_start),
                row(r'/^.う$/', t.kanji_help_ex_re_reading_two),
                row('/っ/', t.kanji_help_ex_re_reading_small),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.dialog_close),
          ),
        ],
      ),
    );
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final AppModel appModel = ref.watch(appProvider);
    _index ??= KanjiIndex.load(appModel);

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        leadingWidth: 96,
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BackButton(),
            TrailForwardButton(tooltip: t.trail_forward),
          ],
        ),
        title: Text(t.kanji_finder),
        actions: [
          IconButton(
            tooltip: t.trail_close,
            icon: const Icon(Icons.close),
            onPressed: () => ScreenTrail.closeAll(context),
          ),
        ],
      ),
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
    final bool detail = appModel.kanjiFinderShowReadings;
    _readStates(index);

    final found = index.search(_filter);
    final groups = index.group(found, _grouping);
    final matches = _filter.isEmpty
        ? null
        : {for (final k in found) k.character};
    final counts = {
      for (final group in const ['grade', 'jlpt', 'frequency'])
        group: _counts(index, group),
    };
    final set = _filterSet(index, appModel, pills, counts);
    final bool open = _layout.open;

    final KanjiQueryKind? kind = KanjiQuery.kindOf(_queryText.text);
    final String kindLabel = switch (kind) {
      KanjiQueryKind.reading => t.kanji_finder_as_reading,
      KanjiQueryKind.meaning => t.kanji_finder_as_meaning,
      KanjiQueryKind.skip => t.kanji_finder_as_skip,
      null => '',
    };

    final field = FilterSearchField(
      controller: _queryText,
      hint: t.kanji_finder_query_hint,
      found: found.length,
      total: index.kanji.length,
      anyOn: !_filter.isEmpty ||
          _grouping != KanjiGrouping.strokes ||
          _queryText.text.isNotEmpty,
      onClearAll: _clearAll,
      onChanged: (value) => setState(() {
        _queryInvalid = KanjiQuery.isInvalid(value);
        if (!_queryInvalid) _filter.query = value.trim();
      }),
      trailing: kindLabel.isEmpty
          ? null
          : Text(
              kindLabel,
              style: TextStyle(
                color: _queryInvalid
                    ? pills.role(MenuRole.delete)
                    : pills.note,
                fontSize: filterChipSize(context) * 0.9,
              ),
            ),
      menu: IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: t.kanji_finder_syntax,
        icon: Icon(Icons.info_outline, color: pills.frame),
        onPressed: _showSyntax,
      ),
    );

    // The share bar of the grouping in force.
    Widget? shareBar;
    final String? state = _stateGroup;
    if (state != null) {
      final keys = _states[state] ?? const <int>[];
      final chosen = _chosen(state);
      shareBar = FilterShareBar(
        shares: [
          for (var i = 0; i < keys.length; i++)
            FilterShare(
              id: '${keys[i]}',
              label: _stateLabel(state, keys[i]),
              count: counts[state]![keys[i]] ?? 0,
              color: _stateColor(pills, i, keys[i] == _noneKey(state)),
            ),
        ],
        chosen: {for (final c in chosen) '$c'},
        onTap: (id) {
          final key = int.parse(id);
          _setStates(
            state,
            chosen.length == 1 && chosen.contains(key) ? const {} : {key},
          );
        },
      );
    }

    final header = <Widget>[
      if (open)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: FilterFoldUnder(
            set: set,
            panel: _session.panel == null
                ? null
                : _buildPanel(
                    _session.panel!,
                    index,
                    matches,
                    color,
                    pills,
                    size,
                  ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text(
          found.isEmpty
              ? (index.hasDictionary || _filter.radicals.isNotEmpty
                    ? t.kanji_finder_none
                    : t.kanji_page_no_data)
              : t.kanji_finder_hint,
          style: TextStyle(
            color: pills.note,
            fontSize: filterChipSize(context) * 0.95,
          ),
        ),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 8, 0), child: field),
        if (_queryInvalid)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 12, 0),
            child: Text(
              t.kanji_finder_pattern_invalid,
              style: TextStyle(
                color: pills.role(MenuRole.delete),
                fontSize: filterChipSize(context) * 0.9,
              ),
            ),
          ),
        if (shareBar != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: shareBar,
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(8, shareBar == null ? 2 : 0, 8, 0),
          child: FilterRow(set: set),
        ),
        Expanded(
          child: _buildTable(
            appModel,
            groups,
            color,
            pills,
            size,
            detail,
            header,
          ),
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
    final double cell = DictionaryText.scaler(ref.read(appProvider)).scale(size) * 1.6;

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
    List<Widget> header,
  ) {
    const double gap = 4;
    final double scaled = DictionaryText.scaler(appModel).scale(size);
    final double cellHeight = scaled * (detail ? 2.5 : 2.1);
    final double cellWidth = detail ? scaled * 5 : cellHeight;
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
          onTap: () => KanjiPage.open(context, character: k.character),
          onLongPress: () => _pick(k.character),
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
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
          itemCount: header.length + lines.length,
          itemBuilder: (context, i) {
            if (i < header.length) return header[i];
            final line = lines[i - header.length];
            if (line.heading != null) {
              return DictionaryText(child: Padding(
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
              ));
            }
            return DictionaryText(child: Row(children: [for (final k in line.cells) cell(k)]));
          },
        );
      },
    );
  }
}


/// The pill at the right of a panel that removes the panel's filter.
class _ClearPill extends StatelessWidget {
  const _ClearPill({
    required this.tooltip,
    required this.pills,
    required this.onTap,
  });

  final String tooltip;
  final PillTheme pills;

  /// Clears the filter; null draws the pill disabled.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = pills
        .role(MenuRole.delete)
        .withValues(alpha: onTap == null ? 0.38 : 1);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(color: color, width: kPillRegularWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Icon(Icons.backspace_outlined, size: 20, color: color),
          ),
        ),
      ),
    );
  }
}

