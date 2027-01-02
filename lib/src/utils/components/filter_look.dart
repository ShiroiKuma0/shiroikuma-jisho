import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';
import 'package:shiroikumanojisho/src/utils/components/pills.dart';
import 'package:shiroikumanojisho/src/utils/misc/hold_tick.dart';

/// The one filter look of every 白い熊 app (the black-yellow skill,
/// “Filters”): the search field with the count and the clearing ✕, the
/// share bar of exclusive states, the filter row of what is on with the
/// fold button, and the fold-under with one line per group.
///
/// A filter that is on has a 3 dp frame in its colour, bold text and a
/// soft glow — never a fill. The measures are roles of the UI page's
/// “Filters” section, carried by [PillTheme].

/// Where one screen keeps its fold-under open or folded, its size, and
/// the order and the pins of its chips. The values travel in the UI
/// page's export.
class FilterLayout {
  /// Read and write the stored values through [read] and [write].
  FilterLayout({required this.read, required this.write});

  /// Reads a stored value, or null.
  final Object? Function(String key) read;

  /// Stores a value.
  final void Function(String key, Object value) write;

  /// Whether the fold-under is open.
  bool get open => read('open') == true;
  set open(bool value) => write('open', value);

  /// Whether the fold-under shows every chip (“All”) rather than one line
  /// per group (“Less”).
  bool get wide => read('wide') == true;
  set wide(bool value) => write('wide', value);

  List<String>? _list(String key) {
    final raw = read(key);
    return raw is List ? [for (final e in raw) '$e'] : null;
  }

  /// The groups in their stored order; empty when never moved.
  List<String> get groups => _list('groups') ?? const [];
  set groups(List<String> value) => write('groups', value);

  /// The chips of [group] in their stored order; empty when never moved.
  List<String> chips(String group) => _list('chips_$group') ?? const [];

  /// Store the order of the chips of [group].
  void setChips(String group, List<String> value) =>
      write('chips_$group', value);

  /// The pinned chips as `group/chip`, or null when never changed.
  List<String>? get pins => _list('pins');
  set pins(List<String>? value) => write('pins', value ?? const <String>[]);
}

/// One chip of a filter group.
class FilterChipSpec {
  /// Describe the chip.
  const FilterChipSpec({
    required this.id,
    required this.label,
    required this.on,
    required this.onTap,
    this.icon,
    this.glyph,
    this.color,
    this.count,
    this.opens = false,
    this.open = false,
    this.token = true,
    this.tokenLabel,
    this.onClear,
    this.explanation,
  });

  /// Stable identifier within its group.
  final String id;

  /// The label.
  final String label;

  /// Whether the filter is on.
  final bool on;

  /// Switches the filter, or opens its panel.
  final VoidCallback onTap;

  /// The icon at the left.
  final IconData? icon;

  /// A character in a small frame in place of [icon].
  final String? glyph;

  /// The chip's own colour (a state's); the group's when null.
  final Color? color;

  /// How many items the chip would show, where that is cheap to count.
  final int? count;

  /// Whether the chip opens a panel of its own in the fold-under.
  final bool opens;

  /// Whether that panel is open.
  final bool open;

  /// Whether the chip, when on, stands as a token in the filter row. A
  /// default choice (“All”, the default order) never does.
  final bool token;

  /// The token's label; [label] when null.
  final String? tokenLabel;

  /// Switches the filter off from its token's ✕; [onTap] when null.
  final VoidCallback? onClear;

  /// What the chip does, said when it is held and let go.
  final String? explanation;
}

/// One group of the fold-under: a line of chips under a heading.
class FilterGroupSpec {
  /// Describe the group.
  const FilterGroupSpec({
    required this.id,
    required this.title,
    required this.icon,
    required this.role,
    required this.chips,
    this.color,
    this.fixedFirstChip = false,
  });

  /// The group's colour where it is not that of [role].
  final Color? color;

  /// Stable identifier.
  final String id;

  /// The heading.
  final String title;

  /// The heading's icon.
  final IconData icon;

  /// What the group is; colours its heading and chips.
  final MenuRole role;

  /// The chips in their default order.
  final List<FilterChipSpec> chips;

  /// Whether the first chip (“All”, “Any”) stays first.
  final bool fixedFirstChip;
}

/// The filters of one screen: its groups, where it keeps their order and
/// pins, and what to call when they change.
class FilterSet {
  /// Describe the filters of a screen.
  FilterSet({
    required this.layout,
    required this.groups,
    required this.onLayoutChanged,
    required this.onClearAll,
    required this.onOpenSettings,
    this.fixedFirstGroup,
    this.fixedLastGroup,
    this.defaultPins = const [],
  });

  /// Where the order, the pins and the fold state are kept.
  final FilterLayout layout;

  /// The groups in their default order.
  final List<FilterGroupSpec> groups;

  /// Called after the layout changed, to rebuild the screen.
  final VoidCallback onLayoutChanged;

  /// Switches every filter off.
  final VoidCallback onClearAll;

  /// Opens the UI page at its “Filters” section.
  final VoidCallback onOpenSettings;

  /// The group that always comes first (the states).
  final String? fixedFirstGroup;

  /// The group that always comes last (the order).
  final String? fixedLastGroup;

  /// The chips pinned before anything was pinned by hand, as
  /// `group/chip`.
  final List<String> defaultPins;

  /// The groups in their shown order.
  List<FilterGroupSpec> get orderedGroups {
    final byId = {for (final g in groups) g.id: g};
    final first = fixedFirstGroup == null ? null : byId.remove(fixedFirstGroup);
    final last = fixedLastGroup == null ? null : byId.remove(fixedLastGroup);
    return [
      ?first,
      for (final id in layout.groups)
        if (byId.containsKey(id)) byId.remove(id)!,
      ...byId.values,
      ?last,
    ];
  }

  /// The chips of [group] in their shown order.
  List<FilterChipSpec> chipsOf(FilterGroupSpec group) {
    final chips = [...group.chips];
    final first = group.fixedFirstChip && chips.isNotEmpty
        ? chips.removeAt(0)
        : null;
    final byId = {for (final c in chips) c.id: c};
    return [
      ?first,
      for (final id in layout.chips(group.id))
        if (byId.containsKey(id)) byId.remove(id)!,
      ...byId.values,
    ];
  }

  /// What is on, in the order of the groups.
  List<(FilterGroupSpec, FilterChipSpec)> get tokens => [
    for (final g in orderedGroups)
      for (final c in chipsOf(g))
        if (c.on && c.token) (g, c),
  ];

  /// The pinned chips that exist.
  List<(FilterGroupSpec, FilterChipSpec)> get pinned {
    final out = <(FilterGroupSpec, FilterChipSpec)>[];
    for (final key in layout.pins ?? defaultPins) {
      final slash = key.indexOf('/');
      if (slash < 0) continue;
      final group = groups
          .where((g) => g.id == key.substring(0, slash))
          .firstOrNull;
      final chip = group?.chips
          .where((c) => c.id == key.substring(slash + 1))
          .firstOrNull;
      if (group != null && chip != null) out.add((group, chip));
    }
    return out;
  }

  bool _isFixedChip(FilterGroupSpec g, String chip) =>
      g.fixedFirstChip && g.chips.isNotEmpty && g.chips.first.id == chip;

  /// Move [chip] of [group] before [before], or to the end when null.
  void moveChip(String group, String chip, String? before) {
    final g = groups.firstWhere((g) => g.id == group);
    if (_isFixedChip(g, chip)) return;
    final ids = [
      for (final c in chipsOf(g))
        if (!_isFixedChip(g, c.id)) c.id,
    ]..remove(chip);
    final at = before == null ? -1 : ids.indexOf(before);
    at < 0 ? ids.add(chip) : ids.insert(at, chip);
    layout.setChips(group, ids);
    onLayoutChanged();
  }

  /// Move [group] before [before], or to the end when null.
  void moveGroup(String group, String? before) {
    if (group == fixedFirstGroup || group == fixedLastGroup) return;
    final ids = [
      for (final g in orderedGroups)
        if (g.id != fixedFirstGroup && g.id != fixedLastGroup) g.id,
    ]..remove(group);
    final at = before == null ? -1 : ids.indexOf(before);
    at < 0 ? ids.add(group) : ids.insert(at, group);
    layout.groups = ids;
    onLayoutChanged();
  }

  /// Pin `group/chip` before [before] (also `group/chip`), or last.
  void pin(String key, String? before) {
    final pins = [...layout.pins ?? defaultPins]..remove(key);
    final at = before == null ? -1 : pins.indexOf(before);
    at < 0 ? pins.add(key) : pins.insert(at, key);
    layout.pins = pins;
    onLayoutChanged();
  }

  /// Unpin `group/chip`.
  void unpin(String key) {
    layout.pins = [...layout.pins ?? defaultPins]..remove(key);
    onLayoutChanged();
  }

  /// Whether [key] (`group/chip`) may be pinned.
  bool pinnable(String key) {
    final slash = key.indexOf('/');
    final g = groups.where((g) => g.id == key.substring(0, slash)).firstOrNull;
    return g != null && !_isFixedChip(g, key.substring(slash + 1));
  }
}

/// A chip carried by a drag.
class _ChipDrag {
  _ChipDrag(this.group, this.chip, {this.fromRow = false});

  final String group;
  final String chip;

  /// Carried out of the filter row (a pinned chip).
  final bool fromRow;

  String get key => '$group/$chip';
}

/// A group heading carried by a drag.
class _GroupDrag {
  _GroupDrag(this.group);

  final String group;
}

/// The label size of a filter chip.
double filterChipSize(BuildContext context) =>
    IconPill.defaultSize(context) * 0.74;

/// One filter chip, token or pinned chip. On: a thick frame in [color],
/// bold text and a glow; off: a thin frame. Never filled.
class FilterChipView extends StatelessWidget {
  /// Create the chip.
  const FilterChipView({
    required this.label,
    required this.color,
    required this.on,
    this.icon,
    this.glyph,
    this.count,
    this.opens = false,
    this.open = false,
    this.onTap,
    this.onClear,
    super.key,
  });

  /// The label.
  final String label;

  /// The frame and icon colour.
  final Color color;

  /// Whether the filter is on.
  final bool on;

  /// The icon at the left.
  final IconData? icon;

  /// A character in place of [icon].
  final String? glyph;

  /// A count after the label.
  final int? count;

  /// Whether the chip opens a panel; [open] whether it is open.
  final bool opens;

  /// Whether the chip's panel is open.
  final bool open;

  /// Runs the chip.
  final VoidCallback? onTap;

  /// Shows a ✕ that runs this: a token.
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final double size = filterChipSize(context);
    final style = TextStyle(
      fontSize: size,
      height: 1.2,
      color: pills.label,
      fontWeight: on ? FontWeight.bold : FontWeight.normal,
    );
    final double iconSize = size * 1.15;
    return Container(
      decoration: BoxDecoration(
        color: pills.background,
        borderRadius: BorderRadius.circular(size * 2),
        border: Border.all(
          color: color,
          width: on ? pills.filterOnWidth : pills.filterOffWidth,
        ),
        boxShadow: on && pills.filterGlow > 0
            ? [
                BoxShadow(
                  color: color.withValues(alpha: 0.55),
                  blurRadius: pills.filterGlow,
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              size * 0.65,
              size * 0.32,
              onClear == null ? size * 0.75 : size * 0.4,
              size * 0.32,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null)
                  Icon(icon, size: iconSize, color: color)
                else if (glyph != null)
                  Container(
                    width: iconSize,
                    height: iconSize,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(color: color, width: 1.2),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      glyph!,
                      style: TextStyle(
                        fontSize: iconSize * 0.62,
                        height: 1,
                        color: color,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                if (icon != null || glyph != null) SizedBox(width: size * 0.35),
                Text(label, style: style),
                if (count != null) ...[
                  SizedBox(width: size * 0.45),
                  Container(
                    width: 1,
                    height: size,
                    color: color.withValues(alpha: 0.6),
                  ),
                  SizedBox(width: size * 0.45),
                  Text(
                    '$count',
                    style: style.copyWith(color: pills.note),
                  ),
                ],
                if (opens) ...[
                  SizedBox(width: size * 0.3),
                  Icon(
                    open ? Icons.expand_less : Icons.chevron_right,
                    size: iconSize,
                    color: pills.label,
                  ),
                ],
                if (onClear != null) ...[
                  SizedBox(width: size * 0.3),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onClear,
                    child: Padding(
                      padding: EdgeInsets.all(size * 0.15),
                      child: Icon(
                        Icons.close,
                        size: iconSize * 0.9,
                        color: pills.label,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The search field of a filtered list: the field's own ✕ empties the
/// text; at the right [trailing] (what the text is read as), the count
/// “found / total”, the ✕ that clears every filter while one is on, and
/// [menu].
class FilterSearchField extends StatelessWidget {
  /// Create the field.
  const FilterSearchField({
    required this.controller,
    required this.hint,
    required this.found,
    required this.onChanged,
    required this.onClearAll,
    this.total,
    this.anyOn = false,
    this.trailing,
    this.menu,
    this.focusNode,
    super.key,
  });

  /// The text.
  final TextEditingController controller;

  /// What to type, shown while the field is empty.
  final String hint;

  /// How many items are shown.
  final int found;

  /// How many there are; left out when not known cheaply.
  final int? total;

  /// Whether any filter is on, the text included.
  final bool anyOn;

  /// Called with the text as it changes.
  final ValueChanged<String> onChanged;

  /// Clears every filter.
  final VoidCallback onClearAll;

  /// A short word before the count.
  final Widget? trailing;

  /// The screen's other actions (a ⋮).
  final Widget? menu;

  /// The field's focus.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final double size = IconPill.defaultSize(context) * 0.8;
    OutlineInputBorder frame(double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(28),
      borderSide: BorderSide(color: pills.frame, width: width),
    );
    final count = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$found',
            style: TextStyle(color: pills.label, fontWeight: FontWeight.bold),
          ),
          if (total != null)
            TextSpan(
              text: ' / $total',
              style: TextStyle(color: pills.note),
            ),
        ],
      ),
      style: TextStyle(fontSize: size),
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.search,
      cursorColor: pills.frame,
      style: TextStyle(color: pills.label, fontSize: size * 1.05),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: pills.note),
        prefixIcon: Icon(Icons.search, color: pills.frame),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (controller.text.isNotEmpty)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: t.filters_clear_text,
                icon: Icon(Icons.close, color: pills.label),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              ),
            ?trailing,
            const SizedBox(width: 6),
            count,
            if (anyOn)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: t.filters_clear_all,
                icon: Icon(
                  Icons.close,
                  size: size * 1.1,
                  color: pills.role(MenuRole.delete),
                ),
                onPressed: onClearAll,
              )
            else
              const SizedBox(width: 10),
            ?menu,
          ],
        ),
        enabledBorder: frame(kPillRegularWidth),
        focusedBorder: frame(kPillMainWidth),
      ),
      onChanged: onChanged,
    );
  }
}

/// One state of the share bar.
class FilterShare {
  /// Describe the state.
  const FilterShare({
    required this.id,
    required this.label,
    required this.count,
    required this.color,
    this.icon,
  });

  /// Stable identifier.
  final String id;

  /// The state's name.
  final String label;

  /// How many items are in it.
  final int count;

  /// Its colour.
  final Color color;

  /// Its icon, shown in the bubble.
  final IconData? icon;
}

/// The share bar: one segment per exclusive state, as wide as its share.
/// A tap chooses a state, a tap on the chosen one goes back to all; held,
/// a segment names its state and count.
class FilterShareBar extends StatelessWidget {
  /// Create the bar.
  const FilterShareBar({
    required this.shares,
    required this.chosen,
    required this.onTap,
    this.minWidth = 12,
    super.key,
  });

  /// The states, in order.
  final List<FilterShare> shares;

  /// The chosen states; empty for all.
  final Set<String> chosen;

  /// A tap on a segment.
  final ValueChanged<String> onTap;

  /// The narrowest a segment gets, so that a small state can be hit.
  final double minWidth;

  /// The widths of segments of [counts] in [width], none narrower than
  /// [minWidth] where there is room for that.
  static List<double> widths(List<int> counts, double width, double minWidth) {
    final total = counts.fold<int>(0, (a, b) => a + b);
    if (total == 0 || counts.isEmpty) return [for (final _ in counts) 0];
    var widths = [for (final c in counts) c / total * width];
    if (minWidth * counts.length >= width) {
      return [for (final _ in counts) width / counts.length];
    }
    // Raise the narrow ones to the least width and take the room from the
    // others, in proportion, until none is below it.
    for (var round = 0; round < counts.length; round++) {
      final small = [for (final w in widths) w < minWidth - 1e-9];
      if (!small.contains(true)) break;
      final fixed = small.where((s) => s).length * minWidth;
      final rest = [
        for (var i = 0; i < counts.length; i++)
          if (!small[i]) counts[i],
      ].fold<int>(0, (a, b) => a + b);
      widths = [
        for (var i = 0; i < counts.length; i++)
          small[i] ? minWidth : counts[i] / rest * (width - fixed),
      ];
    }
    return widths;
  }

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final shown = shares.where((s) => s.count > 0).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    const double gap = 3;
    final double thin = pills.filterBarHeight;
    final double thick = thin * 1.8;
    return LayoutBuilder(
      builder: (context, constraints) {
        final double room = constraints.maxWidth - gap * (shown.length - 1);
        final w = widths(
          [for (final s in shown) s.count],
          math.max(0, room),
          minWidth,
        );
        return Row(
          children: [
            for (var i = 0; i < shown.length; i++) ...[
              if (i > 0) const SizedBox(width: gap),
              _segment(context, pills, shown[i], w[i], thin, thick),
            ],
          ],
        );
      },
    );
  }

  Widget _segment(
    BuildContext context,
    PillTheme pills,
    FilterShare share,
    double width,
    double thin,
    double thick,
  ) {
    final bool isChosen = chosen.contains(share.id);
    final bool bright = chosen.isEmpty || isChosen;
    final color = bright
        ? share.color
        : share.color.withValues(alpha: pills.filterBarDim);
    return Tooltip(
      triggerMode: TooltipTriggerMode.longPress,
      richMessage: TextSpan(
        children: [
          if (share.icon != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(share.icon, size: 16, color: share.color),
              ),
            ),
          TextSpan(
            text: '${share.label}  ${share.count}',
            style: TextStyle(color: pills.label, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      decoration: BoxDecoration(
        color: pills.background,
        border: Border.all(color: share.color, width: pills.filterOnWidth),
        borderRadius: BorderRadius.circular(12),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(share.id),
        child: SizedBox(
          width: width,
          height: thick + 12,
          child: Center(
            child: Container(
              height: isChosen ? thick : thin,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(thick),
                boxShadow: isChosen && pills.filterGlow > 0
                    ? [
                        BoxShadow(
                          color: share.color.withValues(alpha: 0.7),
                          blurRadius: pills.filterGlow,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Say what a held chip does, with the way to the UI page.
void _explain(BuildContext context, FilterSet set, FilterChipSpec chip) {
  showDialog<void>(
    context: context,
    builder: (context) => PillDialog(
      title: Text(chip.label),
      content: Text(
        [
          if (chip.explanation != null) chip.explanation!,
          t.filters_drag_help,
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            set.onOpenSettings();
          },
          child: Text(t.filters_ui_page),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t.dialog_close),
        ),
      ],
    ),
  );
}

/// A chip that can be held: carried, it moves; let go where it was
/// picked up, it says what it does.
class _HeldChip extends StatefulWidget {
  const _HeldChip({
    required this.set,
    required this.data,
    required this.spec,
    required this.child,
    this.draggable = true,
  });

  final FilterSet set;
  final _ChipDrag data;
  final FilterChipSpec spec;
  final Widget child;
  final bool draggable;

  @override
  State<_HeldChip> createState() => _HeldChipState();
}

class _HeldChipState extends State<_HeldChip> {
  Offset? _start;

  @override
  Widget build(BuildContext context) {
    if (!widget.draggable) {
      return GestureDetector(
        onLongPress: () => _explain(context, widget.set, widget.spec),
        child: widget.child,
      );
    }
    return LongPressDraggable<_ChipDrag>(
      data: widget.data,
      feedback: Material(color: Colors.transparent, child: widget.child),
      childWhenDragging: Opacity(opacity: 0.3, child: widget.child),
      // One vibration the moment the hold turns into a drag (see holdTick).
      hapticFeedbackOnStart: false,
      onDragStarted: () {
        holdTick();
        final box = context.findRenderObject() as RenderBox?;
        _start = box?.localToGlobal(Offset.zero);
      },
      onDragEnd: (details) {
        final start = _start;
        if (!details.wasAccepted &&
            start != null &&
            (details.offset - start).distance < 16 &&
            mounted) {
          _explain(context, widget.set, widget.spec);
        }
      },
      child: widget.child,
    );
  }
}

/// A frame around a drop target while something hovers over it.
Widget _dropMark(PillTheme pills, bool hover, Widget child) => Container(
  padding: const EdgeInsets.only(left: 3),
  decoration: BoxDecoration(
    border: Border(
      left: BorderSide(
        color: hover ? pills.frame : Colors.transparent,
        width: 3,
      ),
    ),
  ),
  child: child,
);

/// The filter row: what is on as tokens — or, with nothing on, the
/// pinned filters — and the fold button with the number of things on.
class FilterRow extends StatelessWidget {
  /// Create the row of [set].
  const FilterRow({required this.set, super.key});

  /// The screen's filters.
  final FilterSet set;

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final tokens = set.tokens;
    final bool open = set.layout.open;

    Color colorOf(FilterGroupSpec g, FilterChipSpec c) =>
        c.color ?? g.color ?? pills.role(g.role);

    final List<Widget> middle;
    if (tokens.isNotEmpty) {
      middle = [
        for (final (g, c) in tokens)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FilterChipView(
              label: c.tokenLabel ?? c.label,
              color: colorOf(g, c),
              on: true,
              icon: c.icon ?? (c.glyph == null ? g.icon : null),
              glyph: c.glyph,
              onTap: c.opens ? c.onTap : null,
              onClear: c.onClear ?? c.onTap,
            ),
          ),
      ];
    } else {
      final pinned = set.pinned;
      middle = [
        if (pinned.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              t.filters_none_on,
              style: TextStyle(
                color: pills.note,
                fontSize: filterChipSize(context),
              ),
            ),
          ),
        for (final (g, c) in pinned)
          DragTarget<_ChipDrag>(
            onWillAcceptWithDetails: (d) => d.data.key != '${g.id}/${c.id}',
            onAcceptWithDetails: (d) =>
                set.pin(d.data.key, '${g.id}/${c.id}'),
            builder: (context, hovering, _) => _dropMark(
              pills,
              hovering.isNotEmpty,
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: _HeldChip(
                  set: set,
                  data: _ChipDrag(g.id, c.id, fromRow: true),
                  spec: c,
                  child: FilterChipView(
                    label: c.label,
                    color: colorOf(g, c),
                    on: false,
                    icon: c.icon ?? (c.glyph == null ? g.icon : null),
                    glyph: c.glyph,
                    count: c.count,
                    onTap: c.onTap,
                  ),
                ),
              ),
            ),
          ),
      ];
    }

    return Row(
      children: [
        Expanded(
          child: DragTarget<_ChipDrag>(
            onWillAcceptWithDetails: (d) =>
                d.data.fromRow || set.pinnable(d.data.key),
            onAcceptWithDetails: (d) => set.pin(d.data.key, null),
            builder: (context, hovering, _) => Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: hovering.isNotEmpty
                      ? pills.frame
                      : Colors.transparent,
                ),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: middle),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        FilterFoldButton(
          open: open,
          count: tokens.length,
          onTap: () {
            set.layout.open = !open;
            set.onLayoutChanged();
          },
        ),
      ],
    );
  }
}

/// The round fold button: a chevron, and a badge with the number of
/// things that are on.
class FilterFoldButton extends StatelessWidget {
  /// Create the button.
  const FilterFoldButton({
    required this.open,
    required this.count,
    required this.onTap,
    super.key,
  });

  /// Whether the fold-under is open.
  final bool open;

  /// How many things are on.
  final int count;

  /// Folds or unfolds.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    const double size = 38;
    return Tooltip(
      message: open ? t.filters_fold : t.filters_unfold,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: Colors.transparent,
            shape: CircleBorder(
              side: BorderSide(
                color: pills.frame,
                width: open ? pills.filterOnWidth : pills.filterOffWidth,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                width: size,
                height: size,
                child: Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  color: pills.label,
                ),
              ),
            ),
          ),
          if (count > 0)
            Positioned(
              right: -4,
              top: -4,
              child: IgnorePointer(
                child: Container(
                  constraints: const BoxConstraints(minWidth: 17),
                  height: math.max(
                    17,
                    MediaQuery.textScalerOf(context).scale(11) + 3,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: pills.badge,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      color: pills.background,
                      fontSize: 11,
                      height: 1,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The fold-under: one line per group, then [panel] (the editor of a
/// filter that is more than a chip), then the foot with “All” / “Less”,
/// a line of help and “Clear”. Placed in the list it filters, so that it
/// scrolls away with it.
class FilterFoldUnder extends StatelessWidget {
  /// Create the fold-under of [set].
  const FilterFoldUnder({required this.set, this.panel, super.key});

  /// The screen's filters.
  final FilterSet set;

  /// An open panel, shown under the group lines.
  final Widget? panel;

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final bool wide = set.layout.wide;
    final double size = filterChipSize(context);
    return DragTarget<_ChipDrag>(
      // A pinned chip carried back down is unpinned.
      onWillAcceptWithDetails: (d) => d.data.fromRow,
      onAcceptWithDetails: (d) => set.unpin(d.data.key),
      builder: (context, hovering, _) => Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: pills.frame,
            width: hovering.isNotEmpty ? kPillMainWidth : kPillRegularWidth,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final group in set.orderedGroups)
              _GroupLine(
                key: ValueKey('line-${group.id}'),
                set: set,
                group: group,
                wide: wide,
              ),
            if (panel != null)
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: panel,
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                FilterChipView(
                  label: wide ? t.filters_less : t.filters_all,
                  color: pills.frame,
                  on: false,
                  icon: wide ? Icons.expand_less : Icons.expand_more,
                  onTap: () {
                    set.layout.wide = !wide;
                    set.onLayoutChanged();
                  },
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    t.filters_drag_hint,
                    style: TextStyle(color: pills.note, fontSize: size * 0.85),
                  ),
                ),
                const SizedBox(width: 8),
                FilterChipView(
                  label: t.filters_clear,
                  color: pills.role(MenuRole.delete),
                  on: false,
                  icon: Icons.close,
                  onTap: set.tokens.isEmpty ? null : set.onClearAll,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One group of the fold-under; scrolls to its chosen chip when shown.
class _GroupLine extends StatefulWidget {
  const _GroupLine({
    required this.set,
    required this.group,
    required this.wide,
    super.key,
  });

  final FilterSet set;
  final FilterGroupSpec group;
  final bool wide;

  @override
  State<_GroupLine> createState() => _GroupLineState();
}

class _GroupLineState extends State<_GroupLine> {
  final GlobalKey _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _chosen.currentContext;
      if (context != null && !widget.wide) {
        Scrollable.ensureVisible(context, alignment: 0.5);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final set = widget.set;
    final group = widget.group;
    final Color color = group.color ?? pills.role(group.role);
    final double size = filterChipSize(context);
    final chips = set.chipsOf(group);
    final bool movable =
        group.id != set.fixedFirstGroup && group.id != set.fixedLastGroup;
    String? firstOn = chips.where((c) => c.on).firstOrNull?.id;

    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(group.icon, size: size * 1.15, color: color),
        SizedBox(width: size * 0.35),
        Text(
          group.title,
          style: TextStyle(
            color: color,
            fontSize: size,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
    final Widget head = movable
        ? LongPressDraggable<_GroupDrag>(
            data: _GroupDrag(group.id),
            feedback: Material(color: Colors.transparent, child: heading),
            childWhenDragging: Opacity(opacity: 0.3, child: heading),
            hapticFeedbackOnStart: false,
            onDragStarted: holdTick,
            child: heading,
          )
        : heading;

    Widget chip(int index, FilterChipSpec c) {
      final bool fixed = group.fixedFirstChip && index == 0;
      final view = FilterChipView(
        key: c.id == firstOn ? _chosen : null,
        label: c.label,
        color: c.color ?? color,
        on: c.on,
        icon: c.icon,
        glyph: c.glyph,
        count: c.count,
        opens: c.opens,
        open: c.open,
        onTap: c.onTap,
      );
      return DragTarget<_ChipDrag>(
        onWillAcceptWithDetails: (d) =>
            !d.data.fromRow && d.data.group == group.id && d.data.chip != c.id,
        onAcceptWithDetails: (d) {
          // Dropped on the fixed first chip: right after it.
          final String? before = fixed
              ? (chips.length > 1 ? chips[1].id : null)
              : c.id;
          set.moveChip(group.id, d.data.chip, before);
        },
        builder: (context, hovering, _) => _dropMark(
          pills,
          hovering.isNotEmpty,
          Padding(
            padding: const EdgeInsets.only(right: 4, bottom: 4),
            child: _HeldChip(
              set: set,
              data: _ChipDrag(group.id, c.id),
              spec: c,
              draggable: !fixed,
              child: view,
            ),
          ),
        ),
      );
    }

    final children = [
      for (var i = 0; i < chips.length; i++) chip(i, chips[i]),
    ];

    return DragTarget<Object>(
      onWillAcceptWithDetails: (d) {
        final data = d.data;
        if (data is _GroupDrag) return movable && data.group != group.id;
        if (data is _ChipDrag) return !data.fromRow && data.group == group.id;
        return false;
      },
      onAcceptWithDetails: (d) {
        final data = d.data;
        if (data is _GroupDrag) {
          set.moveGroup(data.group, group.id);
        } else if (data is _ChipDrag) {
          set.moveChip(group.id, data.chip, null);
        }
      },
      builder: (context, hovering, _) => Container(
        padding: const EdgeInsets.only(top: 4),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: hovering.any((h) => h is _GroupDrag)
                  ? pills.frame
                  : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: widget.wide
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: head,
                  ),
                  Wrap(children: children),
                ],
              )
            : Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(minWidth: size * 6.2),
                    child: head,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: children),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
