import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The label of [wordClass] in the filter dialog.
String wordClassLabel(WordClass wordClass) => switch (wordClass) {
  WordClass.noun => t.search_filter_class_noun,
  WordClass.verb => t.search_filter_class_verb,
  WordClass.iAdjective => t.search_filter_class_i_adjective,
  WordClass.naAdjective => t.search_filter_class_na_adjective,
  WordClass.adverb => t.search_filter_class_adverb,
  WordClass.expression => t.search_filter_class_expression,
  WordClass.other => t.search_filter_class_other,
};

/// Let the person narrow and order the results. Returns the chosen
/// filters, or null when the dialog was dismissed without a choice.
Future<SearchFilters?> showSearchFiltersDialog(
  BuildContext context, {
  required SearchFilters current,
  required List<Dictionary> dictionaries,
}) {
  SearchFilters filters = current;
  return showDialog<SearchFilters>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final pills = PillTheme.of(context);
        final double size = IconPill.defaultSize(context) * 0.88;
        void set(SearchFilters next) => setState(() => filters = next);

        Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(
            text,
            style: TextStyle(
              color: pills.label,
              fontWeight: FontWeight.bold,
              decoration: TextDecoration.underline,
              decorationColor: pills.label,
            ),
          ),
        );
        Widget chips(List<Widget> children) =>
            Wrap(spacing: 6, runSpacing: 6, children: children);
        Widget chip(String label, bool selected, VoidCallback onTap) =>
            SelectChip(
              label: label,
              selected: selected,
              size: size,
              pills: pills,
              onTap: onTap,
            );

        return PillDialog(
          title: Text(t.search_filters_title),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t.search_filter_common,
                        style: TextStyle(color: pills.label),
                      ),
                    ),
                    PillSwitch(
                      value: filters.commonOnly,
                      onChanged: (value) =>
                          set(filters.copyWith(commonOnly: value)),
                    ),
                  ],
                ),
                heading(t.search_filter_class),
                chips([
                  for (final c in WordClass.values)
                    chip(wordClassLabel(c), filters.classes.contains(c), () {
                      final next = {...filters.classes};
                      if (!next.remove(c)) next.add(c);
                      set(filters.copyWith(classes: next));
                    }),
                ]),
                heading(t.search_filter_pitch),
                chips([
                  chip(
                    t.search_filter_any,
                    filters.pitch == null,
                    () => set(filters.copyWith(pitch: () => null)),
                  ),
                  for (int n = 0; n <= 5; n++)
                    chip(
                      n == 0 ? t.search_filter_pitch_heiban : '[$n]',
                      filters.pitch == n,
                      () => set(filters.copyWith(pitch: () => n)),
                    ),
                ]),
                heading(t.search_filter_dictionary),
                chips([
                  chip(
                    t.search_filter_any,
                    filters.dictionaryId == null,
                    () => set(filters.copyWith(dictionaryId: () => null)),
                  ),
                  for (final d in dictionaries)
                    chip(
                      d.name,
                      filters.dictionaryId == d.id,
                      () => set(filters.copyWith(dictionaryId: () => d.id)),
                    ),
                ]),
                heading(t.search_filter_sort),
                chips([
                  chip(
                    t.search_filter_sort_relevance,
                    filters.sort == SearchSort.relevance,
                    () => set(filters.copyWith(sort: SearchSort.relevance)),
                  ),
                  chip(
                    t.search_filter_sort_frequency,
                    filters.sort == SearchSort.frequency,
                    () => set(filters.copyWith(sort: SearchSort.frequency)),
                  ),
                  chip(
                    t.search_filter_sort_length,
                    filters.sort == SearchSort.length,
                    () => set(filters.copyWith(sort: SearchSort.length)),
                  ),
                ]),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, const SearchFilters()),
              child: Text(t.search_filters_reset),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, filters),
              child: Text(t.search_filters_apply),
            ),
          ],
        );
      },
    ),
  );
}

/// Full-text search of the example sentences, Japanese and English. A
/// tap on a sentence opens it split into its words.
class ExampleSearchPage extends ConsumerStatefulWidget {
  /// Create the page; [onSearch] looks a word up in the dictionary.
  const ExampleSearchPage({required this.onSearch, super.key});

  /// Searches the dictionary for a word.
  final Function(String) onSearch;

  /// Open the page.
  static Future<void> open(
    BuildContext context, {
    required Function(String) onSearch,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => ExampleSearchPage(onSearch: onSearch)),
  );

  @override
  ConsumerState<ExampleSearchPage> createState() => _ExampleSearchPageState();
}

class _ExampleSearchPageState extends ConsumerState<ExampleSearchPage> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<ExampleSentence>? _found;
  bool? _installed;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    ExampleSentences.isInstalled().then((value) {
      if (mounted) setState(() => _installed = value);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(text));
  }

  Future<void> _search(String text) async {
    final int run = ++_run;
    final String query = text.trim();
    if (query.isEmpty) {
      setState(() => _found = null);
      return;
    }
    final found = await ref.read(appProvider).searchExampleSentences(query);
    if (mounted && run == _run) setState(() => _found = found);
  }

  @override
  Widget build(BuildContext context) {
    final appModel = ref.watch(appProvider);
    final pills = PillTheme.of(context);
    final double size = appModel.dictionaryFontSize;
    final found = _found;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(title: Text(t.example_search)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _onChanged,
              onSubmitted: _search,
              style: TextStyle(color: pills.label, fontSize: size),
              cursorColor: pills.frame,
              decoration: InputDecoration(
                hintText: t.example_search_hint,
                hintStyle: TextStyle(color: pills.note),
                prefixIcon: Icon(Icons.search, color: pills.frame),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: pills.frame),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: pills.frame, width: 2),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Text(
              _installed == false
                  ? t.example_search_not_installed
                  : found == null
                  ? t.example_search_note
                  : found.isEmpty
                  ? t.example_search_none
                  : t.example_search_count(n: found.length),
              style: TextStyle(color: pills.note, fontSize: size * 0.7),
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
              itemCount: found?.length ?? 0,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: pills.switchOff),
              itemBuilder: (context, index) {
                final sentence = found![index];
                return InkWell(
                  onTap: () => SentencePage.open(
                    context,
                    text: sentence.japanese,
                    translation: sentence.english,
                    onSearch: (word) {
                      Navigator.of(context).pop();
                      widget.onSearch(word);
                    },
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sentence.japanese,
                          style: TextStyle(
                            color: pills.label,
                            fontSize: size,
                            fontFamily: appModel.targetLanguage.defaultFontFamily,
                          ),
                        ),
                        Text(
                          sentence.english,
                          style: TextStyle(
                            color: pills.note,
                            fontSize: size * 0.75,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A sentence split into its words: type or paste one, and tap a word to
/// look it up.
class SentencePage extends ConsumerStatefulWidget {
  /// Create the page, optionally with a sentence already in the field.
  const SentencePage({
    required this.onSearch,
    this.text = '',
    this.translation,
    super.key,
  });

  /// Searches the dictionary for a word.
  final Function(String) onSearch;

  /// The sentence the page opens with.
  final String text;

  /// A translation shown under the sentence, when one is known.
  final String? translation;

  /// Open the page.
  static Future<void> open(
    BuildContext context, {
    required Function(String) onSearch,
    String text = '',
    String? translation,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => SentencePage(
        onSearch: onSearch,
        text: text,
        translation: translation,
      ),
    ),
  );

  @override
  ConsumerState<SentencePage> createState() => _SentencePageState();
}

class _SentencePageState extends ConsumerState<SentencePage> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.text,
  );

  /// Letters of any script or digits: a token without one is punctuation.
  static final RegExp _wordLike = RegExp(r'[\p{L}\p{N}]', unicode: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<String> _words(AppModel appModel) {
    final String text = _controller.text.replaceAll('\n', ' ').trim();
    if (text.isEmpty) return const [];
    try {
      return appModel.targetLanguage
          .textToWords(text)
          .map((w) => w.trim())
          .where((w) => w.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final appModel = ref.watch(appProvider);
    final pills = PillTheme.of(context);
    final double size = appModel.dictionaryFontSize;
    final words = _words(appModel);
    final translation = widget.translation;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(title: Text(t.sentence_split)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          TextField(
            controller: _controller,
            autofocus: widget.text.isEmpty,
            minLines: 2,
            maxLines: 6,
            onChanged: (_) => setState(() {}),
            style: TextStyle(
              color: pills.label,
              fontSize: size,
              fontFamily: appModel.targetLanguage.defaultFontFamily,
            ),
            cursorColor: pills.frame,
            decoration: InputDecoration(
              hintText: t.sentence_split_hint,
              hintStyle: TextStyle(color: pills.note),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: pills.frame),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: pills.frame, width: 2),
              ),
            ),
          ),
          if (translation != null && _controller.text == widget.text)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                translation,
                style: TextStyle(color: pills.note, fontSize: size * 0.8),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              t.sentence_split_note,
              style: TextStyle(color: pills.note, fontSize: size * 0.7),
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final word in words)
                if (_wordLike.hasMatch(word))
                  IconPill(
                    label: word,
                    fontSize: size,
                    onTap: () {
                      Navigator.of(context).pop();
                      widget.onSearch(word);
                    },
                  )
                else
                  Text(
                    word,
                    style: TextStyle(color: pills.note, fontSize: size),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}
