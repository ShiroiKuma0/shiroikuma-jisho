import 'dart:async';

import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/material.dart';
import 'package:material_floating_search_bar_2/material_floating_search_bar_2.dart';
import 'package:spaces/spaces.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/media.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The body content for the Dictionary tab in the main menu.
class HomeDictionaryPage extends BaseTabPage {
  /// Create an instance of this page.
  const HomeDictionaryPage({super.key});

  @override
  BaseTabPageState<BaseTabPage> createState() => _HomeDictionaryPageState();
}

class _HomeDictionaryPageState<T extends BaseTabPage> extends BaseTabPageState {
  @override
  MediaType get mediaType => DictionaryMediaType.instance;

  DictionarySearchResult? _result;

  /// Drives the search bar's progress indicator. A notifier rather than
  /// a `setState` field so starting a search does not rebuild the page
  /// (and the result list under the text field) on every keystroke.
  final ValueNotifier<bool> _searching = ValueNotifier<bool>(false);
  bool get _isSearching => _searching.value;

  bool _lastOpenedState = false;

  @override
  void initState() {
    super.initState();
    appModelNoUpdate.dictionarySearchAgainNotifier.addListener(searchAgain);
    appModelNoUpdate.dictionaryEntriesNotifier.addListener(() {
      if (mediaType.floatingSearchBarController.isClosed) {
        if (!appModel.isMediaOpen &&
            DictionaryMediaType.instance ==
                appModel.mediaTypes.values
                    .toList()[appModel.currentHomeTabIndex]) {
          if (mounted) {
            setState(() {});
          }
        }
      }
    });
  }

  @override
  void dispose() {
    _searching.dispose();
    super.dispose();
  }

  bool get shouldPlaceholderBeShown => appModel.dictionaryHistory.isEmpty;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        if (shouldPlaceholderBeShown)
          buildPlaceholder()
        else
          buildDictionaryHistory(),
        buildFloatingSearchBar(),
      ],
    );
  }

  /// This is shown as the body when [shouldPlaceholderBeShown] is true.
  Widget buildPlaceholder() {
    return Center(
      child: JidoujishoPlaceholderMessage(
        icon: mediaType.outlinedIcon,
        message: t.info_empty_home_tab,
      ),
    );
  }

  Widget buildDictionaryHistory() {
    return RawScrollbar(
      thumbVisibility: true,
      thickness: 3,
      controller: DictionaryMediaType.instance.scrollController,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: Spacing.of(context).spaces.normal,
        ),
        child: DictionaryHistoryPage(
          headerWidget: buildSearchToolsSliver(),
          onSearch: onSearch,
          onStash: onStash,
          onShare: onShare,
        ),
      ),
    );
  }

  /// The search bar to show at the topmost of the tab body. When selected,
  /// [buildSearchBarBody] will take the place of the remainder tab body, or
  /// the elements below the search bar when unselected.
  @override
  Widget buildFloatingSearchBar() {
    return FloatingSearchBar(
      isScrollControlled: true,
      hint: t.search_ellipsis,
      controller: mediaType.floatingSearchBarController,
      builder: buildFloatingSearchBody,
      borderRadius: appModel.isDarkMode
          ? BorderRadius.circular(8)
          : BorderRadius.zero,
      border: appModel.isDarkMode
          ? BorderSide(color: appModel.dictionaryFrameColor, width: 1.5)
          : null,
      elevation: 0,
      backgroundColor: appModel.isDarkMode
          ? Colors.black
          : const Color.fromARGB(255, 229, 229, 229),
      backdropColor: appModel.isDarkMode ? Colors.black : Colors.white,
      accentColor: theme.colorScheme.primary,
      scrollPadding: const EdgeInsets.only(top: 6, bottom: 56),
      transitionDuration: Duration.zero,
      margins: const EdgeInsets.symmetric(horizontal: 6),
      width: double.maxFinite,
      transition: SlideFadeFloatingSearchBarTransition(),
      automaticallyImplyBackButton: false,
      progress: _searching,
      onFocusChanged: (focused) => onFocusChanged(focused: focused),
      onQueryChanged: onQueryChanged,
      onSubmitted: search,
      debounceDelay: Duration(milliseconds: appModel.searchDebounceDelay),
      leadingActions: [buildDictionaryButton(), buildBackButton()],
      actions: [
        buildWordListsButton(),
        buildDictionarySettingsButton(),
        buildClearButton(),
        buildSearchClearButton(),
        buildSearchButton(),
      ],
    );
  }

  @override
  void onFocusChanged({required bool focused}) async {
    if (mediaType.floatingSearchBarController.isOpen != _lastOpenedState) {
      _lastOpenedState = mediaType.floatingSearchBarController.isOpen;
      if (!_lastOpenedState) {
        setState(() {});
      }
    }
  }

  void searchAgain() {
    _result = null;
    search(mediaType.floatingSearchBarController.query);
  }

  Duration get historyDelay => const Duration(milliseconds: 500);

  void onQueryChanged(String query) async {
    if (!appModel.autoSearchEnabled) {
      return;
    }

    if (mounted) {
      search(query);
    }
  }

  bool _showMore = false;
  String lastQuery = '';

  /// Whether a search is currently running. Only one runs at a time;
  /// anything typed meanwhile waits in [_pendingSearch].
  bool _searchInFlight = false;

  /// The newest search requested while another was running. Each new
  /// request replaces the previous one, so after a burst of typing only
  /// the final query is searched — the intermediate ones never are.
  ({String query, int? overrideMaximumTerms})? _pendingSearch;

  String get _currentQuery => mediaType.floatingSearchBarController.query;

  void search(String query, {int? overrideMaximumTerms}) async {
    if (lastQuery == query && overrideMaximumTerms == null) {
      return;
    } else {
      lastQuery = query;
    }

    if (_searchInFlight) {
      _pendingSearch = (
        query: query,
        overrideMaximumTerms: overrideMaximumTerms,
      );
      return;
    }

    _runSearch(query, overrideMaximumTerms: overrideMaximumTerms);
  }

  void _runSearch(String query, {int? overrideMaximumTerms}) async {
    final int maximumTerms = overrideMaximumTerms ?? appModel.maximumTerms;

    _searchInFlight = true;
    _searching.value = true;

    DictionarySearchResult? result;
    try {
      final DictionarySearchMode mode = appModel.patternSearchAvailable
          ? _searchMode
          : DictionarySearchMode.auto;
      String? note;
      if (query.trim().isNotEmpty && appModel.patternSearchAvailable) {
        if (mode == DictionarySearchMode.regex &&
            TermPatternIndex.compile(mode, query.trim()) == null) {
          note = t.search_regex_invalid;
        } else if (mode != DictionarySearchMode.auto ||
            TermPatternIndex.hasWildcards(query)) {
          await ensurePatternIndex();
        }
      }
      if (mounted && note != _patternNote) {
        setState(() => _patternNote = note);
      }
      result = note != null
          ? DictionarySearchResult(searchTerm: query)
          : await appModel.searchDictionary(
              searchTerm: query,
              searchWithWildcards: true,
              searchMode: mode,
              overrideMaximumTerms: maximumTerms,
              isStale: () => _pendingSearch != null || query != _currentQuery,
            );
    } finally {
      _searchInFlight = false;

      final pending = _pendingSearch;
      _pendingSearch = null;
      if (pending != null && mounted) {
        // Superseded while running: throw this result away unseen and
        // go straight to the newest query.
        _runSearch(
          pending.query,
          overrideMaximumTerms: pending.overrideMaximumTerms,
        );
      } else {
        if (mounted) {
          _searching.value = false;
        }
        if (result != null && query == _currentQuery && mounted) {
          final DictionarySearchResult shown = result;
          setState(() {
            _result = shown;
            _showMore = shown.headings.length < maximumTerms;
          });
          Future.delayed(historyDelay, () async {
            if (query == _currentQuery) {
              appModel.addToSearchHistory(
                historyKey: mediaType.uniqueKey,
                searchTerm: _currentQuery,
              );
              if (shown.headings.isNotEmpty) {
                appModel.addToDictionaryHistory(result: shown);
              }
            }
          });
        }
      }
    }
  }

  Widget buildDictionaryButton() {
    return FloatingSearchBarAction(
      child: JidoujishoIconButton(
        size: textTheme.titleLarge?.fontSize,
        tooltip: t.dictionaries,
        icon: Icons.auto_stories,
        onTap: appModel.showDictionaryMenu,
      ),
    );
  }

  Widget buildClearButton() {
    return FloatingSearchBarAction(
      child: JidoujishoIconButton(
        size: textTheme.titleLarge?.fontSize,
        tooltip: t.clear_dictionary_title,
        icon: Icons.delete_sweep,
        onTap: showDeleteDictionaryHistoryPrompt,
      ),
    );
  }

  Widget buildSearchButton() {
    return FloatingSearchBarAction(
      showIfOpened: true,
      builder: (context, animation) {
        final bar = FloatingSearchAppBar.of(context)!;

        return ValueListenableBuilder<String>(
          valueListenable: bar.queryNotifer,
          builder: (context, query, _) {
            final isEmpty = query.isEmpty;

            return SearchToClear(
              isEmpty: isEmpty,
              size: textTheme.titleLarge!.fontSize!,
              color: bar.style.iconColor,
              duration: const Duration(milliseconds: 900) * 0.5,
              onTap: () {
                if (!isEmpty) {
                  bar.clear();
                } else {
                  bar.isOpen =
                      !bar.isOpen || (!bar.hasFocus && bar.isAlwaysOpened);
                }

                setState(() {});
              },
              searchButtonSemanticLabel: t.search,
              clearButtonSemanticLabel: t.clear,
            );
          },
        );
      },
    );
  }

  Widget buildSearchClearButton() {
    return FloatingSearchBarAction(
      showIfOpened: true,
      showIfClosed: false,
      child: JidoujishoIconButton(
        size: textTheme.titleLarge?.fontSize,
        tooltip: t.clear_search_title,
        icon: Icons.manage_search,
        onTap: showDeleteSearchHistoryPrompt,
      ),
    );
  }

  /// Opens the named word lists.
  Widget buildWordListsButton() {
    return FloatingSearchBarAction(
      showIfOpened: true,
      child: JidoujishoIconButton(
        size: Theme.of(context).textTheme.titleLarge?.fontSize,
        tooltip: t.word_lists,
        icon: Icons.star,
        onTap: () => WordListsPage.open(context),
      ),
    );
  }

  /// Open the kanji finder; a kanji chosen there is appended to the
  /// query, a word looked up from there replaces it.
  Future<void> openKanjiFinder({required bool radicalsOpen}) async {
    final controller = mediaType.floatingSearchBarController;
    final String? kanji = await KanjiFinderPage.open(
      context,
      radicalsOpen: radicalsOpen,
      onSearch: (term) {
        controller.query = term;
        controller.open();
        search(term);
      },
    );
    if (kanji == null || !mounted) return;
    controller.query = controller.query + kanji;
    controller.open();
  }

  /// The search tools of this build, in their default order.
  List<SearchTool> get searchTools => [
    SearchTool(
      id: 'kanji_finder',
      label: t.kanji_finder,
      glyph: '漢',
      role: MenuRole.contact,
      main: false,
      onTap: () => openKanjiFinder(radicalsOpen: false),
    ),
    SearchTool(
      id: 'radicals',
      label: t.kanji_finder_radicals,
      icon: Icons.grid_view,
      role: MenuRole.call,
      onTap: () => openKanjiFinder(radicalsOpen: true),
    ),
    SearchTool(
      id: 'filters',
      label: _filters.count == 0
          ? t.search_filters
          : t.search_filters_n(n: _filters.count),
      icon: Icons.tune,
      role: MenuRole.call,
      // Thick and bold while a filter narrows the results.
      main: _filters.isActive,
      onTap: openSearchFilters,
    ),
    SearchTool(
      id: 'examples',
      label: t.example_search,
      icon: Icons.format_quote,
      role: MenuRole.message,
      onTap: () => ExampleSearchPage.open(context, onSearch: searchWord),
    ),
    SearchTool(
      id: 'sentence',
      label: t.sentence_split,
      icon: Icons.segment,
      role: MenuRole.share,
      onTap: () => SentencePage.open(
        context,
        text: _currentQuery,
        onSearch: searchWord,
      ),
    ),
  ];

  /// The row of search-tool pills, as a sliver heading a result list.
  Widget buildSearchToolsSliver() =>
      SliverToBoxAdapter(child: buildSearchHeader());

  /// The tool pills and, for Japanese, the search-mode chips.
  Widget buildSearchHeader() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SearchToolsRow(tools: searchTools),
      if (appModel.patternSearchAvailable)
        SearchModeChips(
          mode: _searchMode,
          note: _patternNote,
          onChanged: setSearchMode,
        ),
    ],
  );

  /// What the results are narrowed to; chosen in the filter dialog.
  SearchFilters _filters = const SearchFilters();

  /// Put [word] in the search bar and search it.
  void searchWord(String word) {
    mediaType.floatingSearchBarController.query = word;
    search(word);
  }

  /// Open the filter dialog and search again under what was chosen.
  Future<void> openSearchFilters() async {
    final SearchFilters? chosen = await showSearchFiltersDialog(
      context,
      current: _filters,
      dictionaries: appModel.dictionaries
          .where(
            (d) =>
                !d.hiddenLanguages.contains(
                  appModel.targetLanguage.languageCode,
                ),
          )
          .toList(),
    );
    if (chosen == null || !mounted) return;
    setState(() => _filters = chosen);
    lastQuery = '';
    _result = null;
    search(_currentQuery);
  }

  /// How the query is matched; chosen with the chips, auto at start.
  DictionarySearchMode _searchMode = DictionarySearchMode.auto;

  /// Why the present query was not searched, shown under the chips.
  String? _patternNote;

  /// Whether building the list for pattern searches failed this session;
  /// it is not tried again on every key.
  bool _patternIndexFailed = false;

  /// Select [mode] and search the present query under it.
  void setSearchMode(DictionarySearchMode mode) {
    if (mode == _searchMode) return;
    setState(() {
      _searchMode = mode;
      _patternNote = null;
    });
    lastQuery = '';
    _result = null;
    search(_currentQuery);
  }

  /// Build the list pattern searches scan, behind the progress dialog
  /// that cannot be dismissed. Returns whether the list is there.
  Future<bool> ensurePatternIndex() async {
    if (appModel.termPatternIndexCurrent) return true;
    if (_patternIndexFailed || !mounted) return false;

    final ValueNotifier<String> progressNotifier = ValueNotifier<String>(
      t.import_start,
    );
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => DictionaryDialogImportPage(
        progressNotifier: progressNotifier,
        countNotifier: ValueNotifier<int?>(null),
        totalNotifier: ValueNotifier<int?>(null),
      ),
    );
    final bool done = await appModel.buildTermPatternIndex(
      progressNotifier: progressNotifier,
    );
    if (mounted) Navigator.pop(context);
    if (!done) {
      _patternIndexFailed = true;
      Fluttertoast.showToast(
        msg: t.pattern_index_failed,
        toastLength: Toast.LENGTH_LONG,
      );
    }
    return done;
  }

  /// [body] under the row of search-tool pills, for the states that
  /// show no list of their own.
  Widget buildUnderSearchTools(Widget body) => Column(
    children: [
      SizedBox(height: Spacing.of(context).spaces.normal),
      buildSearchHeader(),
      Expanded(child: body),
    ],
  );

  /// Dictionary settings bar action.
  Widget buildDictionarySettingsButton() {
    return FloatingSearchBarAction(
      showIfOpened: true,
      child: JidoujishoIconButton(
        size: Theme.of(context).textTheme.titleLarge?.fontSize,
        tooltip: t.dictionary_settings,
        icon: Icons.settings,
        onTap: () async {
          double oldFontSize = appModel.dictionaryFontSize;

          await showDialog(
            context: context,
            builder: (context) => const DictionarySettingsDialogPage(),
          );

          if (appModel.dictionaryFontSize != oldFontSize) {
            appModel.refresh();
          }
        },
      ),
    );
  }

  void showDeleteSearchHistoryPrompt() async {
    Widget alertDialog = PillDialog(
      title: Text(t.clear_search_title),
      content: Text(t.clear_search_description),
      actions: <Widget>[
        TextButton(
          child: Text(
            t.dialog_clear,
            style: TextStyle(color: theme.colorScheme.primary),
          ),
          onPressed: () async {
            appModel.clearSearchHistory(
              historyKey: DictionaryMediaType.instance.uniqueKey,
            );
            mediaType.floatingSearchBarController.clear();

            setState(() {});
            Navigator.pop(context);
          },
        ),
        TextButton(
          child: Text(t.dialog_cancel),
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );

    await showDialog(context: context, builder: (context) => alertDialog);
  }

  void showDeleteDictionaryHistoryPrompt() async {
    Widget alertDialog = PillDialog(
      title: Text(t.clear_dictionary_title),
      content: Text(t.clear_dictionary_description),
      actions: <Widget>[
        TextButton(
          child: Text(
            t.dialog_clear,
            style: TextStyle(color: theme.colorScheme.primary),
          ),
          onPressed: () async {
            Navigator.pop(context);
            await appModel.clearDictionaryHistory();

            setState(() {});
          },
        ),
        TextButton(
          child: Text(t.dialog_cancel),
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );

    await showDialog(context: context, builder: (context) => alertDialog);
  }

  Widget buildFloatingSearchBody(
    BuildContext context,
    Animation<double> transition,
  ) {
    if (appModel.dictionaries.isEmpty) {
      return buildImportDictionariesPlaceholderMessage();
    }
    if (mediaType.floatingSearchBarController.query.isEmpty) {
      if (appModel.getSearchHistory(historyKey: mediaType.uniqueKey).isEmpty) {
        return buildUnderSearchTools(buildEnterSearchTermPlaceholderMessage());
      } else {
        return buildUnderSearchTools(
          JidoujishoSearchHistory(
            uniqueKey: mediaType.uniqueKey,
            onSearchTermSelect: (searchTerm) {
              setState(() {
                mediaType.floatingSearchBarController.query = searchTerm;
                search(searchTerm);
                FocusManager.instance.primaryFocus?.unfocus();
              });
            },
            onUpdate: () {
              setState(() {});
            },
          ),
        );
      }
    }
    if (_isSearching) {
      if (_result != null && _result!.headings.isNotEmpty) {
        return buildSearchResult();
      } else {
        return const SizedBox.shrink();
      }
    }

    if (_result == null || _result!.headings.isEmpty) {
      return buildUnderSearchTools(buildNoSearchResultsPlaceholderMessage());
    }

    return buildSearchResult();
  }

  Widget buildSearchResult() {
    return DictionaryResultPage(
      onSearch: onSearch,
      onStash: onStash,
      onShare: onShare,
      result: _result!,
      headerWidget: buildSearchToolsSliver(),
      footerWidget: footerWidget,
    );
  }

  Widget? get footerWidget {
    if (_showMore) {
      return null;
    }

    return SliverToBoxAdapter(
      child: Padding(
        padding: Spacing.of(context).insets.all.small,
        child: Tooltip(
          message: t.show_more,
          child: InkWell(
            onTap: _isSearching
                ? null
                : () async {
                    search(
                      mediaType.floatingSearchBarController.query,
                      overrideMaximumTerms:
                          _result!.headingIds.length + appModel.maximumTerms,
                    );
                  },
            child: Container(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.transparent
                  : Colors.black.withValues(alpha: 0.05),
              width: double.maxFinite,
              child: Padding(
                padding: Spacing.of(context).insets.all.normal,
                child: Text(
                  t.show_more,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: (textTheme.labelMedium?.fontSize)! * 0.9,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildEnterSearchTermPlaceholderMessage() {
    return Center(
      child: JidoujishoPlaceholderMessage(
        icon: Icons.search,
        message: t.enter_search_term,
      ),
    );
  }

  Widget buildImportDictionariesPlaceholderMessage() {
    return Center(
      child: JidoujishoPlaceholderMessage(
        icon: mediaType.outlinedIcon,
        message: t.dictionaries_menu_empty,
      ),
    );
  }

  Widget buildNoSearchResultsPlaceholderMessage() {
    return Center(
      child: JidoujishoPlaceholderMessage(
        icon: Icons.search_off,
        message: t.no_search_results,
      ),
    );
  }
}
