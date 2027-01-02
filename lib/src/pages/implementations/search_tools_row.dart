import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/utils.dart';

/// One search tool of the dictionary page: a pill of the row under the
/// search bar.
class SearchTool {
  /// Create the tool.
  const SearchTool({
    required this.id,
    required this.label,
    required this.role,
    required this.onTap,
    this.icon,
    this.glyph,
    this.main = false,
  });

  /// Stable identifier; the stored order is a list of these.
  final String id;

  /// The pill's label.
  final String label;

  /// What the tool does; colours its icon.
  final MenuRole role;

  /// Opens the tool.
  final VoidCallback onTap;

  /// The pill's icon.
  final IconData? icon;

  /// A character in place of [icon].
  final String? glyph;

  /// Whether this is the row's main pill.
  final bool main;
}

/// The row of search-tool pills under the dictionary's search bar. It
/// scrolls sideways; a long-press lifts a pill, the row reorders live
/// under the finger, and the order is kept across restarts.
class SearchToolsRow extends ConsumerWidget {
  /// Create the row for [tools], given in their default order.
  const SearchToolsRow({required this.tools, super.key});

  /// Every tool this build has, in the default order.
  final List<SearchTool> tools;

  /// [tools] in the stored order; tools the stored order does not know
  /// follow in their default order.
  static List<SearchTool> ordered(List<SearchTool> tools, List<String> order) {
    final byId = {for (final tool in tools) tool.id: tool};
    return [
      for (final id in order)
        if (byId.containsKey(id)) byId.remove(id)!,
      ...byId.values,
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppModel appModel = ref.watch(appProvider);
    final shown = ordered(tools, appModel.searchToolsOrder);
    return SizedBox(
      height: IconPill.heightFor(context, IconPill.defaultSize(context)) + 8,
      child: ReorderableListView.builder(
        scrollDirection: Axis.horizontal,
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        proxyDecorator: (child, _, _) =>
            Material(color: Colors.transparent, child: child),
        itemCount: shown.length,
        onReorderStart: (_) => holdTick(),
        onReorderItem: (from, to) {
          final ids = [for (final tool in shown) tool.id];
          final moved = ids.removeAt(from);
          ids.insert(to, moved);
          appModel.searchToolsOrder = ids;
        },
        itemBuilder: (context, index) {
          final tool = shown[index];
          return ReorderableDelayedDragStartListener(
            key: ValueKey(tool.id),
            index: index,
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Center(
                child: IconPill(
                  label: tool.label,
                  icon: tool.icon,
                  glyph: tool.glyph,
                  role: tool.role,
                  main: tool.main,
                  opens: true,
                  onTap: tool.onTap,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The search-mode chips under the tool pills: one is always selected,
/// and the pill at the end explains the pattern signs.
class SearchModeChips extends StatelessWidget {
  /// Create the row with [mode] selected.
  const SearchModeChips({
    required this.mode,
    required this.onChanged,
    this.note,
    super.key,
  });

  /// The selected mode.
  final DictionarySearchMode mode;

  /// Called with the chip that was tapped.
  final ValueChanged<DictionarySearchMode> onChanged;

  /// A line under the chips, for a query the mode cannot take.
  final String? note;

  /// The modes in the order of the chips.
  static const List<DictionarySearchMode> modes = [
    DictionarySearchMode.auto,
    DictionarySearchMode.prefix,
    DictionarySearchMode.suffix,
    DictionarySearchMode.contains,
    DictionarySearchMode.exact,
    DictionarySearchMode.regex,
    DictionarySearchMode.kanjiSet,
  ];

  /// The chip label of [mode].
  static String labelOf(DictionarySearchMode mode) => switch (mode) {
    DictionarySearchMode.auto => t.search_mode_auto,
    DictionarySearchMode.prefix => t.search_mode_prefix,
    DictionarySearchMode.suffix => t.search_mode_suffix,
    DictionarySearchMode.contains => t.search_mode_contains,
    DictionarySearchMode.exact => t.search_mode_exact,
    DictionarySearchMode.regex => t.search_mode_regex,
    DictionarySearchMode.kanjiSet => t.search_mode_kanji_set,
  };

  void _showHelp(BuildContext context) {
    final pills = PillTheme.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => PillDialog(
        title: Text(t.search_mode_help_title),
        content: SingleChildScrollView(
          child: Text(
            t.search_mode_help_body(
              examples: r'^人.的$   (.)\1   ^\p{Script=Han}{4}$',
            ),
            style: TextStyle(color: pills.label, height: 1.35),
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

  @override
  Widget build(BuildContext context) {
    final pills = PillTheme.of(context);
    final double size = IconPill.defaultSize(context) * 0.88;
    final note = this.note;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: IconPill.heightFor(context, size) + 6,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: [
              for (final m in modes)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Center(
                    child: SelectChip(
                      label: labelOf(m),
                      selected: m == mode,
                      size: size,
                      pills: pills,
                      onTap: () => onChanged(m),
                    ),
                  ),
                ),
              Center(
                child: IconPill(
                  label: t.search_mode_help,
                  icon: Icons.help_outline,
                  role: MenuRole.view,
                  opens: true,
                  fontSize: size,
                  onTap: () => _showHelp(context),
                ),
              ),
            ],
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Text(
              note,
              style: TextStyle(
                color: pills.role(MenuRole.delete),
                fontSize: size * 0.85,
              ),
            ),
          ),
      ],
    );
  }
}

/// A selection chip: filled when it is the chosen one.
class SelectChip extends StatelessWidget {
  /// Create the chip.
  const SelectChip({
    required this.label,
    required this.selected,
    required this.size,
    required this.pills,
    required this.onTap,
  });

  /// The chip's text.
  final String label;

  /// Whether the chip is the chosen one.
  final bool selected;

  /// Label size.
  final double size;

  /// The colours.
  final PillTheme pills;

  /// Chooses the chip.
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
          padding: EdgeInsets.symmetric(
            horizontal: size * 0.8,
            vertical: size * 0.42 + (size * 0.25) / 2,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: size,
              height: 1,
              color: selected ? pills.background : pills.label,
              fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }
}
