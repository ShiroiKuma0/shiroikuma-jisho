import 'package:expandable/expandable.dart';
import 'package:float_column/float_column.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:isar_community/isar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spaces/spaces.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/src/language/implementations/japanese_conjugation.dart';
import 'package:shiroikumanojisho/src/models/app_model.dart';
import 'package:shiroikumanojisho/src/models/creator_model.dart';
import 'package:shiroikumanojisho/utils.dart';
import 'package:collection/collection.dart';

part 'dictionary_entry_detail_page.dart';

/// Returns the widget for a list of [DictionaryEntry] making up a term.
class DictionaryTermPage extends ConsumerWidget {
  /// Create the widget for a dictionary word.
  const DictionaryTermPage({
    required this.heading,
    required this.onSearch,
    required this.onStash,
    required this.onShare,
    required this.expandableControllers,
    required this.dictionaryNamesByHidden,
    required this.dictionaryNamesByOrder,
    required this.lastSelectedMapping,
    this.cardColor,
    this.opacity = 1,
    this.footerWidget,
    super.key,
  });

  /// The result made from a dictionary database search.
  final DictionaryHeading heading;

  /// Action to be done upon selecting the search option.
  final Function(String) onSearch;

  /// Action to be done upon selecting the stash option.
  final Function(String) onStash;

  /// Action to be done upon selecting the share option.
  final Function(String) onShare;

  /// Controls expandables by dictionary name.
  final Map<Dictionary, ExpandableController> expandableControllers;

  /// Lists whether a dictionary is hidden.
  final Map<String, bool> dictionaryNamesByHidden;

  /// Lists the order of dictionaries.
  final Map<String, int> dictionaryNamesByOrder;

  /// Optional footer foor use in [DictionaryHistoryPage].
  final Widget? footerWidget;

  /// Override color for card background color.
  final Color? cardColor;

  /// Opacity for entries.
  final double opacity;

  /// Last selected mapping for optimisation purposes. Not including this
  /// before caused rendering jank as database queries were performed multiple
  /// times for getting this value.
  final AnkiMapping lastSelectedMapping;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    AppModel appModel = ref.watch(appProvider);

    List<DictionaryEntry> entries = heading.entries
        .where(
          (entry) => !dictionaryNamesByHidden[entry.dictionary.value!.name]!,
        )
        .toList();

    entries.sort(
      (a, b) => dictionaryNamesByOrder[a.dictionary.value!.name]!.compareTo(
        dictionaryNamesByOrder[b.dictionary.value!.name]!,
      ),
    );

    if (entries.isEmpty) {
      return const SizedBox.shrink();
    }

    // A box, not slivers: the result and history lists hold these in a
    // SliverList so only the cards on screen are built. As slivers
    // (SliverStack / MultiSliver) every card of every result was built and
    // laid out before the first frame.
    // A tap anywhere that does nothing else opens the full entry page.
    return DictionaryText(
      child: _CardTap(
        onOpen: () => DictionaryEntryDetailPage.open(
          context,
          heading: heading,
          onStash: onStash,
          onShare: onShare,
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: Card(
                color:
                    cardColor?.withValues(alpha: opacity) ??
                    (appModel.isDarkMode
                        ? Color.fromRGBO(0, 0, 0, opacity)
                        : Color.fromRGBO(249, 249, 249, opacity)),
                elevation: 0,
                // Dark mode: black cards on the black page, each framed in the
                // dimmed dictionary colour (see AppModel.dictionaryFrameColor).
                shape: appModel.isDarkMode
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: appModel.dictionaryFrameColor,
                          width: 1.5,
                        ),
                      )
                    : const RoundedRectangleBorder(),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                left: Spacing.of(context).spaces.normal,
                top: Spacing.of(context).spaces.small,
                right: Spacing.of(context).spaces.small,
                bottom: Spacing.of(context).spaces.small,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // One line: headword, reading with its pitch, markers; the
                  // quick actions float at its end.
                  _DictionaryTermTopRow(
                    heading: heading,
                    onSearch: onSearch,
                    dictionaryNamesByHidden: dictionaryNamesByHidden,
                  ),
                  // Each kanji of the headword with its first meaning, opening
                  // the kanji page.
                  _TapBlock(child: KanjiBreakdown(term: heading.term)),
                  // One chip per dictionary; only the selected dictionary's
                  // definitions are shown.
                  _DictionaryTabs(
                    heading: heading,
                    entries: entries,
                    onSearch: onSearch,
                    onStash: onStash,
                    onShare: onShare,
                  ),
                  if (footerWidget != null) footerWidget!,
                ],
              ),
            ),
            // The card opens something: the full entry page.
            Positioned(
              right: 4,
              bottom: 2,
              child: IgnorePointer(
                child: Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: Color(appModel.dictionaryFontColor),
                  semanticLabel: t.entry_open,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The dictionary shown in a result card, by name; null until the user
/// picks one, when the first expanded dictionary in their order is shown.
final selectedDictionaryProvider =
    StateProvider.family<String?, DictionaryHeading>((ref, heading) => null);

/// The chip value that selects the conjugation table.
const String _conjugationTab = '\u0000活用';

/// The chip value that selects the example sentences.
const String _examplesTab = '\u0000例文';

/// Example sentences for a word: the Japanese with the word in bold, the
/// English under it, dimmer.
class _ExampleList extends ConsumerWidget {
  const _ExampleList({required this.term, required this.examples});

  final String term;
  final List<ExampleSentence> examples;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appModel = ref.watch(appProvider);
    final color = Color(appModel.dictionaryFontColor);
    final size = appModel.dictionaryFontSize * 0.85;

    Widget sentence(ExampleSentence e) {
      final word = ExampleSentences.surfaceIn(e, term);
      final at = e.japanese.indexOf(word);
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                style: TextStyle(fontSize: size, color: color),
                children: at < 0
                    ? [TextSpan(text: e.japanese)]
                    : [
                        TextSpan(text: e.japanese.substring(0, at)),
                        TextSpan(
                          text: word,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                        TextSpan(text: e.japanese.substring(at + word.length)),
                      ],
              ),
            ),
            Text(
              e.english,
              style: TextStyle(
                fontSize: size * 0.85,
                color: color.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...examples.map(sentence),
          Text(
            'Tatoeba (CC BY 2.0 FR)',
            style: TextStyle(
              fontSize: size * 0.6,
              color: color.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Part-of-speech codes of [entries]: their tag fields (JMdict puts v5k,
/// adj-i … there) and the codes on Jitendex's part-of-speech spans in the
/// definitions. Also read by the sister-app lookup door
/// ([JishoLookup]), which leaves out the heading tags (★, P …) because
/// it reports those separately.
Set<String> partOfSpeechCodes(
  List<DictionaryEntry> entries, {
  bool includeHeadingTags = true,
}) {
  final codes = <String>{};
  final code = RegExp(r'"code"\s*:\s*"([^"]+)"');
  for (final e in entries) {
    codes.addAll(e.entryTagsRaw.split(' '));
    if (includeHeadingTags) codes.addAll(e.headingTagsRaw.split(' '));
    for (final d in e.definitions) {
      if (!d.contains('part-of-speech-info')) continue;
      codes.addAll(code.allMatches(d).map((m) => m.group(1)!));
    }
  }
  return codes;
}

/// A word's conjugations: one row per form, columns plain, plain
/// negative, polite, polite negative.
class _ConjugationTable extends ConsumerWidget {
  const _ConjugationTable({required this.rows});

  final List<(String, String, String, String, String)> rows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appModel = ref.watch(appProvider);
    final color = Color(appModel.dictionaryFontColor);
    final muted = color.withValues(alpha: 0.6);
    final size = appModel.dictionaryFontSize * 0.75;

    Widget cell(String text, {bool label = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      child: Text(
        text,
        style: TextStyle(
          fontSize: label ? size * 0.8 : size,
          color: label ? muted : color,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder(
          horizontalInside: BorderSide(color: color.withValues(alpha: 0.12)),
        ),
        children: [
          TableRow(
            children: [
              cell('', label: true),
              cell(t.conjugation_plain, label: true),
              cell(t.conjugation_plain_negative, label: true),
              cell(t.conjugation_polite, label: true),
              cell(t.conjugation_polite_negative, label: true),
            ],
          ),
          for (final (name, a, b, c, d) in rows)
            TableRow(
              children: [
                cell(name, label: true),
                cell(a),
                cell(b),
                cell(c),
                cell(d),
              ],
            ),
        ],
      ),
    );
  }
}

/// A dictionary name short enough for a chip: release dates in brackets
/// and edition notes in parentheses are dropped ("Jitendex.org
/// [2026-10-03]" → "Jitendex.org").
String shortDictionaryName(String name) {
  String short = name
      .replaceAll(RegExp(r'\s*[\[［(（【].*?[\]］)）】]\s*'), ' ')
      .replaceAll(RegExp(r'[\s　]+'), ' ')
      .trim();
  if (short.isEmpty) short = name;
  return short.length > 16 ? '${short.substring(0, 15)}…' : short;
}

class _DictionaryTabs extends ConsumerWidget {
  const _DictionaryTabs({
    required this.heading,
    required this.entries,
    required this.onSearch,
    required this.onStash,
    required this.onShare,
  });

  final DictionaryHeading heading;

  /// Visible entries, already in the user's dictionary order.
  final List<DictionaryEntry> entries;
  final Function(String) onSearch;
  final Function(String) onStash;
  final Function(String) onShare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    AppModel appModel = ref.watch(appProvider);
    final Color color = Color(appModel.dictionaryFontColor);

    final Map<String, List<DictionaryEntry>> byDictionary = {};
    final Map<String, Dictionary> dictionaries = {};
    for (final entry in entries) {
      final dictionary = entry.dictionary.value!;
      byDictionary.putIfAbsent(dictionary.name, () => []).add(entry);
      dictionaries[dictionary.name] = dictionary;
    }

    // A verb or adjective gets a "活用" chip after the dictionaries,
    // selecting its conjugation table instead of a dictionary.
    final String? conjugationClass = JapaneseConjugation.classOf(
      partOfSpeechCodes(entries),
    );
    final conjugation = conjugationClass == null
        ? null
        : JapaneseConjugation.table(heading.term, conjugationClass);

    // Offline example sentences (when downloaded) behind a "例文" chip.
    final examples = ExampleSentences.forWord(
      appModel.database,
      heading.term,
      heading.reading,
    );

    String? selected = ref.watch(selectedDictionaryProvider(heading));
    final bool showConjugation =
        selected == _conjugationTab && conjugation != null;
    final bool showExamples = selected == _examplesTab && examples.isNotEmpty;
    if (showConjugation || showExamples) {
      // keep it
    } else if (selected == null || !byDictionary.containsKey(selected)) {
      selected =
          dictionaries.values
              .firstWhereOrNull(
                (d) => !d.isCollapsed(appModel.dictionaryLanguage),
              )
              ?.name ??
          byDictionary.keys.first;
    }

    final chips = byDictionary.keys.map((name) {
      final bool isSelected = name == selected;
      return GestureDetector(
        onTap: () =>
            ref.read(selectedDictionaryProvider(heading).notifier).state = name,
        onLongPressStart: (details) => _showDictionaryMenu(
          context: context,
          ref: ref,
          position: details.globalPosition,
          dictionary: dictionaries[name]!,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          decoration: BoxDecoration(
            color: isSelected ? color : Colors.transparent,
            border: Border.all(color: color.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            shortDictionaryName(name),
            style: TextStyle(
              fontSize: appModel.dictionaryFontSize * 0.62,
              color: isSelected ? Colors.black : color.withValues(alpha: 0.8),
            ),
          ),
        ),
      );
    }).toList();

    GestureDetector extraChip(String label, String tab, bool isSelected) =>
        GestureDetector(
          onTap: () =>
              ref.read(selectedDictionaryProvider(heading).notifier).state =
                  tab,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
            decoration: BoxDecoration(
              color: isSelected ? color : Colors.transparent,
              border: Border.all(color: color.withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: appModel.dictionaryFontSize * 0.62,
                color: isSelected ? Colors.black : color.withValues(alpha: 0.8),
              ),
            ),
          ),
        );
    if (conjugation != null) {
      chips.add(extraChip('活用', _conjugationTab, showConjugation));
    }
    if (examples.isNotEmpty) {
      chips.add(extraChip('例文 ${examples.length}', _examplesTab, showExamples));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            vertical: Spacing.of(context).spaces.extraSmall,
          ),
          // The selected dictionary's own entry tags (★, priority form…)
          // ride on the chip row instead of taking a row of their own.
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...chips.map((chip) => _TapBlock(child: chip)),
              if (!showConjugation && !showExamples)
                for (final tag in {
                  for (final e in byDictionary[selected]!) ...e.tags,
                })
                  JidoujishoTag(
                    text: tag.name,
                    message: tag.notes,
                    backgroundColor: tag.color,
                  ),
            ],
          ),
        ),
        if (showConjugation)
          _ConjugationTable(rows: conjugation)
        else if (showExamples)
          _ExampleList(term: heading.term, examples: examples)
        else
          ...byDictionary[selected]!.map(
            (entry) => DictionaryEntryPage(
              key: ValueKey(entry.id),
              entry: entry,
              heading: heading,
              onSearch: onSearch,
              onStash: onStash,
              onShare: onShare,
              compact: true,
              showTags: false,
            ),
          ),
      ],
    );
  }

  /// The single-dictionary quick actions (send this dictionary's meaning
  /// to Anki, …), formerly on the dictionary name tag's ⋮ menu.
  Future<void> _showDictionaryMenu({
    required BuildContext context,
    required WidgetRef ref,
    required Offset position,
    required Dictionary dictionary,
  }) async {
    AppModel appModel = ref.read(appProvider);
    CreatorModel creatorModel = ref.read(creatorProvider);

    final actions = appModel.lastSelectedMapping
        .getActions(appModel: appModel)
        .where((e) => e.showInSingleDictionary)
        .toList();
    if (actions.isEmpty) return;

    final QuickAction? chosen = await showMenu<QuickAction>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, 0, 0),
      color: Theme.of(context).popupMenuTheme.color,
      items: actions
          .map(
            (action) => PillMenuItem<QuickAction>(
              value: action,
              label: action.getLocalisedLabel(appModel),
              icon: action.icon,
              opens: action is CardCreatorAction,
            ),
          )
          .toList(),
    );
    if (chosen == null || !context.mounted) return;

    await chosen.executeAction(
      context: context,
      ref: ref,
      appModel: appModel,
      creatorModel: creatorModel,
      heading: heading,
      dictionaryName: dictionary.name,
    );
    ref.invalidate(quickActionColorProvider(heading));
  }
}

class _DictionaryTermActionsRow extends ConsumerStatefulWidget {
  const _DictionaryTermActionsRow({required this.heading});

  /// The result made from a dictionary database search.
  final DictionaryHeading heading;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _DictionaryTermActionsRowState();
}

class _DictionaryTermActionsRowState
    extends ConsumerState<_DictionaryTermActionsRow> {
  VisibilityInfo? visibilityInfo;

  @override
  Widget build(BuildContext context) {
    AppModel appModel = ref.read(appProvider);
    CreatorModel creatorModel = ref.read(creatorProvider);
    bool visibleOnce = ref.watch(visibleOnceProvider(widget.heading));

    Map<String, Color?> defaultColors = Map<String, Color?>.fromEntries(
      appModel.quickActions.values.map((e) => MapEntry(e.uniqueKey, null)),
    );

    if (!visibleOnce) {
      return VisibilityDetector(
        key: UniqueKey(),
        onVisibilityChanged: (info) {
          visibilityInfo = info;
          if (info.visibleFraction > 0) {
            ref.watch(visibleOnceProvider(widget.heading).notifier).state =
                true;
          }
        },
        child: buildRow(
          context: context,
          appModel: appModel,
          creatorModel: creatorModel,
          ref: ref,
          colors: defaultColors,
        ),
      );
    }

    AsyncValue<Map<String, Color?>> colors = ref.watch(
      quickActionColorProvider(widget.heading),
    );

    return colors.when(
      data: (colors) {
        return buildRow(
          context: context,
          appModel: appModel,
          creatorModel: creatorModel,
          ref: ref,
          colors: colors,
        );
      },
      loading: () => buildRow(
        context: context,
        appModel: appModel,
        creatorModel: creatorModel,
        ref: ref,
        colors: defaultColors,
      ),
      error: (_, _) => buildRow(
        context: context,
        appModel: appModel,
        creatorModel: creatorModel,
        ref: ref,
        colors: defaultColors,
      ),
    );
  }

  Widget buildRow({
    required BuildContext context,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required WidgetRef ref,
    required Map<String, Color?> colors,
  }) {
    List<Widget> buttons = [];
    for (int i = 0; i < appModel.maximumQuickActions; i++) {
      String? actionName = appModel.lastSelectedMapping.actions![i];
      QuickAction? quickAction;

      if (actionName != null) {
        quickAction = appModel.quickActions[actionName];
      }
      late Widget button;

      if (quickAction == null) {
        button = const SizedBox.shrink();
      } else {
        late Color enabledColor;
        Color defaultColor = Theme.of(context).brightness == Brightness.dark
            ? Color(appModel.dictionaryFontColor)
            : Colors.black;
        enabledColor = colors[quickAction.uniqueKey] ?? defaultColor;
        button = Padding(
          padding: Spacing.of(context).insets.onlyLeft.semiSmall,
          child: JidoujishoIconButton(
            busy: true,
            enabledColor: enabledColor,
            disabledColor: enabledColor.withValues(alpha: 0.5),
            shapeBorder: const RoundedRectangleBorder(),
            backgroundColor: Theme.of(context).brightness == Brightness.dark
                ? Colors.transparent
                : Colors.black.withValues(alpha: 0.05),
            size: Spacing.of(context).spaces.semiBig,
            tooltip: quickAction.getLocalisedLabel(appModel),
            icon: quickAction.icon,
            onTap: () async {
              await quickAction!.executeAction(
                context: context,
                ref: ref,
                appModel: appModel,
                creatorModel: creatorModel,
                heading: widget.heading,
                dictionaryName: null,
              );

              ref.invalidate(quickActionColorProvider(widget.heading));
            },
          ),
        );
      }

      buttons.add(button);
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: buttons.reversed.toList(),
    );
  }
}

class _DictionaryTermTopRow extends ConsumerWidget {
  const _DictionaryTermTopRow({
    required this.heading,
    required this.onSearch,
    required this.dictionaryNamesByHidden,
  });

  /// The result made from a dictionary database search.
  final DictionaryHeading heading;

  /// Action to be done upon selecting the search option.
  final Function(String) onSearch;

  /// Lists whether a dictionary is hidden.
  final Map<String, bool> dictionaryNamesByHidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FloatColumn(
      children: [
        Floatable(
          float: FCFloat.end,
          padding: EdgeInsets.only(
            left: Spacing.of(context).spaces.small,
            bottom: Spacing.of(context).spaces.extraSmall,
          ),
          child: _TapBlock(child: _DictionaryTermActionsRow(heading: heading)),
        ),
        _DictionaryTermHeaderLine(
          heading: heading,
          onSearch: onSearch,
          dictionaryNamesByHidden: dictionaryNamesByHidden,
        ),
      ],
    );
  }
}

/// The headword, its reading with the pitch drawn on it, and small muted
/// markers — the heading's own tags (★ etc.) and the top frequency rank —
/// on one wrapping line, instead of a tag row, a frequency row and a pitch
/// row stacked under the headword.
class _DictionaryTermHeaderLine extends ConsumerWidget {
  const _DictionaryTermHeaderLine({
    required this.heading,
    required this.onSearch,
    required this.dictionaryNamesByHidden,
  });

  final DictionaryHeading heading;
  final Function(String) onSearch;
  final Map<String, bool> dictionaryNamesByHidden;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    AppModel appModel = ref.watch(appProvider);
    final Color color = Theme.of(context).brightness == Brightness.dark
        ? Color(appModel.dictionaryFontColor)
        : Colors.black;
    final Color muted = color.withValues(alpha: 0.65);

    bool visible(Dictionary? d) =>
        d != null && !(dictionaryNamesByHidden[d.name] ?? true);

    // Distinct accent patterns across the pitch dictionaries, in order.
    final pitches =
        heading.pitches.where((p) => visible(p.dictionary.value)).toList()
          ..sort(
            (a, b) =>
                a.dictionary.value!.order.compareTo(b.dictionary.value!.order),
          );
    final downsteps = <int>[];
    for (final p in pitches) {
      if (!downsteps.contains(p.downstep)) downsteps.add(p.downstep);
    }

    // The top frequency dictionary's rank, its first figure only
    // ("1462, 33889㋕" → 1462).
    final frequencies =
        [
          ...heading.frequencies,
          ...appModel.getNoReadingFrequencies(heading: heading),
        ].where((f) => visible(f.dictionary.value)).toList()..sort(
          (a, b) =>
              a.dictionary.value!.order.compareTo(b.dictionary.value!.order),
        );
    final DictionaryFrequency? frequency = frequencies.firstOrNull;

    final bool showReading =
        heading.reading.isNotEmpty && heading.reading != heading.term;

    // Other written forms of this word, from the first visible dictionary
    // (in the user's order) that lists them — Jitendex's 犬、狗、イヌ.
    final List<String> otherForms = [];
    final visibleEntries =
        heading.entries.where((e) => visible(e.dictionary.value)).toList()
          ..sort(
            (a, b) =>
                a.dictionary.value!.order.compareTo(b.dictionary.value!.order),
          );
    for (final entry in visibleEntries) {
      final forms = extractWrittenForms(entry.definitions);
      if (forms.isEmpty) continue;
      for (final form in forms) {
        if (form != heading.term && !otherForms.contains(form)) {
          otherForms.add(form);
        }
      }
      break;
    }
    final double readingSize = appModel.dictionaryFontSize;

    Widget marker(String text, {String? tooltip}) {
      final widget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          border: Border.all(color: muted),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: readingSize * 0.55, color: muted),
        ),
      );
      return tooltip == null
          ? widget
          : Tooltip(message: tooltip, child: widget);
    }

    final List<Widget> children = [
      // The headword alone, large; its kanji stay tappable for lookup.
      if (showReading)
        _PlainHeadword(heading: heading, onSearch: onSearch)
      else
        appModel.dictionaryLanguage.getTermReadingOverrideWidget(
          context: context,
          appModel: appModel,
          heading: heading,
          onSearch: onSearch,
        ),
      if (otherForms.isNotEmpty)
        Text(
          '、${otherForms.join('、')}',
          style: TextStyle(fontSize: readingSize * 0.85, color: muted),
        ),
      if (downsteps.isNotEmpty)
        for (final downstep in downsteps.take(2))
          // The pitch widget prints the reading and its [n] itself.
          appModel.dictionaryLanguage.getPitchWidget(
            appModel: appModel,
            context: context,
            reading: heading.reading.isEmpty ? heading.term : heading.reading,
            downstep: downstep,
          )
      else if (showReading)
        Text(
          heading.reading,
          style: TextStyle(fontSize: readingSize, color: muted),
        ),
      // Several dictionaries (or both of a word's entries) can carry the
      // same tag; show each once.
      for (final tag in {for (final tag in heading.tags) tag.name: tag}.values)
        marker(tag.name, tooltip: tag.notes),
      if (frequency != null)
        marker(
          '#${frequency.displayValue.split(RegExp(r'[,，、\s]')).first}',
          tooltip: frequency.dictionary.value!.name,
        ),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: children,
    );
  }
}

/// The headword without furigana (the reading follows it, with its
/// pitch); tapping a kanji opens its kanji page.
class _PlainHeadword extends ConsumerWidget {
  const _PlainHeadword({required this.heading, required this.onSearch});

  final DictionaryHeading heading;
  final Function(String) onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    AppModel appModel = ref.watch(appProvider);
    final style = Theme.of(context).textTheme.titleLarge!.copyWith(
      fontWeight: FontWeight.bold,
      fontSize: appModel.dictionaryHeadingFontSize,
      fontFamily: appModel.dictionaryHeadingFontFamily.isEmpty
          ? null
          : appModel.dictionaryHeadingFontFamily,
      color: Color(appModel.dictionaryFontColor),
      height: 1.1,
    );
    return Text.rich(
      TextSpan(
        children: heading.term.characters.map((c) {
          final int code = c.runes.first;
          final bool kanji = code >= 0x3400 && code <= 0x9FFF;
          return kanji
              ? WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: _TapBlock(
                    child: GestureDetector(
                      onTap: () => KanjiPage.open(context, character: c),
                      // The line scales the widget; not its text once more.
                      child: Text(
                        c,
                        style: style,
                        textScaler: TextScaler.noScaling,
                      ),
                    ),
                  ),
                )
              : TextSpan(text: c, style: style);
        }).toList(),
      ),
    );
  }
}
