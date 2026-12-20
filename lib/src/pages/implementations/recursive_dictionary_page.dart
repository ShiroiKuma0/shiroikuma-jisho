import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/models.dart' show AppModel;
import 'package:shiroikumanojisho/src/models/app_model.dart' show AppModel;
import 'package:spaces/spaces.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/media.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/src/media/types/dictionary_media_type.dart';
import 'package:shiroikumanojisho/utils.dart';

/// The page shown after performing a recursive dictionary lookup.
class RecursiveDictionaryPage extends BasePage {
  /// Create an instance of this page.
  const RecursiveDictionaryPage({
    required this.searchTerm,
    required this.killOnPop,
    this.onUpdateQuery,
    this.openSearchDialog = false,
    super.key,
  });

  /// The initial search term that this page searches on initialisation.
  final String searchTerm;

  /// If true, the page was opened from outside the app (text selection,
  /// share, the 日本語辞書 icon): closing it hands the screen back to the app
  /// the lookup came from via [AppModel.leaveExternalDictionary], instead
  /// of revealing whatever this app had open underneath.
  final bool killOnPop;

  /// Open the search dialog straight away — for a launch with nothing to
  /// look up yet, such as the 日本語辞書 icon.
  final bool openSearchDialog;

  /// Used to track changes to the query.
  final Function(String)? onUpdateQuery;

  @override
  BasePageState<RecursiveDictionaryPage> createState() =>
      _RecursiveDictionaryPageState();
}

class _RecursiveDictionaryPageState
    extends BasePageState<RecursiveDictionaryPage> {
  /// Current search query. Replaces the FloatingSearchBarController
  /// from the previous design. A plain ValueNotifier is enough —
  /// the AppBar title rebuilds on change via a
  /// ValueListenableBuilder, and `search()` reads/writes it
  /// directly.
  final ValueNotifier<String> _queryNotifier = ValueNotifier<String>('');

  DictionarySearchResult? _result;

  bool _isSearching = false;
  late bool _isCreatorOpen;

  /// Whether the top bar's term is a text field being edited. It turns
  /// into one only on 白い熊's tap (or the 🔍), never by itself: a lookup
  /// from another app or a link must not raise the keyboard.
  bool _editing = false;
  final TextEditingController _termController = TextEditingController();
  final FocusNode _termFocus = FocusNode();

  /// Whether the keyboard was up at the last build — to leave editing
  /// when Back closes it.
  bool _keyboardWasUp = false;

  @override
  void initState() {
    super.initState();

    _isCreatorOpen = appModelNoUpdate.isCreatorOpen;

    _queryNotifier.value = widget.searchTerm;
    // The search starts after the first frame; until it does, the page is
    // searching, not empty — else that frame shows "no search results".
    _isSearching = widget.searchTerm.trim().isNotEmpty;
    if (kLookupTrace) lookupTrace('page initState q=${widget.searchTerm}');

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (kLookupTrace) lookupTrace('page first frame');
      appModel.addToSearchHistory(
        historyKey: DictionaryMediaType.instance.uniqueKey,
        searchTerm: widget.searchTerm,
      );

      appModelNoUpdate.dictionarySearchAgainNotifier.addListener(searchAgain);
      search(widget.searchTerm);

      if (widget.openSearchDialog && widget.searchTerm.trim().isEmpty) {
        _startEditing();
      }
    });
  }

  @override
  void dispose() {
    appModelNoUpdate.dictionarySearchAgainNotifier
        .removeListener(searchAgain);
    _queryNotifier.dispose();
    _termController.dispose();
    _termFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!appModel.isDatabaseOpen) {
      return const SizedBox.shrink();
    }

    Color? backgroundColor = theme.colorScheme.surface;
    if (appModel.overrideDictionaryColor != null && !_isCreatorOpen) {
      if ((appModel.overrideDictionaryTheme ?? theme).brightness ==
          Brightness.dark) {
        backgroundColor =
            JidoujishoColor.lighten(appModel.overrideDictionaryColor!, 0.025);
      } else {
        backgroundColor =
            JidoujishoColor.darken(appModel.overrideDictionaryColor!, 0.025);
      }
    }

    final Widget page = Theme(
      data: _withDictionaryLanguage(
          !_isCreatorOpen ? appModel.overrideDictionaryTheme ?? theme : theme),
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: backgroundColor,
        appBar: _buildMinimalAppBar(),
        body: SafeArea(
          top: false,
          child: _buildBody(),
        ),
      ),
    );

    // Back while the term is edited closes the keyboard (the system does
    // that) and then leaves editing. Leaving it the first way too: the
    // keyboard going down ends editing.
    final bool keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (_editing && _keyboardWasUp && !keyboardUp) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _stopEditing());
    }
    _keyboardWasUp = keyboardUp;

    // Always wrapped, so that starting to edit does not change the tree
    // above the Scaffold (which would rebuild the results and lose their
    // scroll position). With killOnPop, system back leaves for the
    // calling app too; popping this route alone would show what this
    // app had open underneath.
    return PopScope(
      canPop: !_editing && !widget.killOnPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          return;
        }
        if (_editing) {
          _stopEditing();
        } else if (widget.killOnPop) {
          appModel.leaveExternalDictionary();
        }
      },
      child: page,
    );
  }

  ThemeData _withDictionaryLanguage(ThemeData data) =>
      withDictionaryLanguage(appModel, data);


  /// Lean top bar: a title showing the current search term, a
  /// half-screen toggle, and a magnifying glass that opens a
  /// search dialog. No embedded text field — the page is a
  /// result viewer, not an input surface. Refining the search is
  /// an explicit gesture (tap magnifying glass → dialog) so the
  /// soft keyboard only rises when the user actually asks for it.
  ///
  /// Replaces the old FloatingSearchBar-based top bar. That
  /// package auto-focused its internal TextField on open, raising
  /// the keyboard unbidden on every word lookup; and its
  /// multi-stage WillPopScope handling required two back presses
  /// to exit. Both issues are structurally gone with this simpler
  /// Shared handler for the two close buttons in [_buildMinimalAppBar]
  /// (one on the leading side next to Back and Forward, one on the
  /// actions side next to the half-screen toggle). Pops every screen of
  /// the look-up chain (see [ScreenTrail]) off the navigator in a single
  /// operation, landing on whatever pushed the first one -- reader,
  /// player, creator, the home search. When the chain started outside the app
  /// (text selection, share, the 日本語辞書 icon) the source to return to
  /// is that other app, so [AppModel.leaveExternalDictionary] takes over.
  void _closeAllDictionaryPages() {
    if (appModel.isExternalDictionaryOpen) {
      appModel.leaveExternalDictionary();
    } else {
      ScreenTrail.closeAll(context);
    }
  }

  /// AppBar design.
  PreferredSizeWidget _buildMinimalAppBar() {
    return AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      automaticallyImplyLeading: false,
      // Two icons in the leading slot side-by-side: Back and Close.
      // Back behaves like the OS back gesture (pop one). Close pops
      // every recursive-dictionary route at once, returning to
      // whatever pushed the first dict (reader, player, creator).
      // Together they give the user a one-tap way to either step
      // back through a lookup chain or abandon it entirely. The
      // Close icon is duplicated on the right side of the AppBar
      // too (in actions) so the user has a reachable close target
      // regardless of which hand is holding the phone; the two
      // copies share the same handler via _closeAllDictionaryPages.
      // leadingWidth is widened from the AppBar default of 56 so
      // both icons fit without clipping; the extra SizedBox between
      // them prevents visual crowding.
      leadingWidth: 148,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          JidoujishoIconButton(
            tooltip: t.back,
            icon: Icons.arrow_back,
            onTap: () {
              if (widget.killOnPop) {
                appModel.leaveExternalDictionary();
              } else {
                Navigator.pop(context);
              }
            },
          ),
          const SizedBox(width: 4),
          // Reopens the screen last left with Back; dimmed when there
          // is none.
          ValueListenableBuilder<int>(
            valueListenable: ScreenTrail.forwardCount,
            builder: (context, count, _) => JidoujishoIconButton(
              tooltip: t.trail_forward,
              icon: Icons.arrow_forward,
              enabled: count > 0,
              onTap: () => ScreenTrail.forward(context),
            ),
          ),
          const SizedBox(width: 4),
          JidoujishoIconButton(
            tooltip: t.hm_close_dictionary,
            icon: Icons.close,
            onTap: _closeAllDictionaryPages,
          ),
        ],
      ),
      // A tap on the term turns it into a text field in the same place —
      // the way to change a term that came from outside (a tap in
      // 自由作業盤, a text selection) without retyping it.
      title: _editing
          ? TextField(
              controller: _termController,
              focusNode: _termFocus,
              textInputAction: TextInputAction.search,
              style: TextStyle(
                fontSize: textTheme.titleMedium?.fontSize,
                fontWeight: FontWeight.bold,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: t.search_ellipsis,
              ),
              onSubmitted: _submitTerm,
              onTapOutside: (_) => _stopEditing(),
            )
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _startEditing,
              child: ValueListenableBuilder<String>(
                valueListenable: _queryNotifier,
                builder: (context, query, _) {
                  return JidoujishoMarquee(
                    text: query.isEmpty ? t.search_ellipsis : query,
                    style: TextStyle(
                      fontSize: textTheme.titleMedium?.fontSize,
                      fontWeight: FontWeight.bold,
                    ),
                  );
                },
              ),
            ),
      bottom: _isSearching
          ? const PreferredSize(
              preferredSize: Size.fromHeight(2),
              child: LinearProgressIndicator(minHeight: 2),
            )
          : null,
      actions: [
        JidoujishoIconButton(
          tooltip: t.hm_close_dictionary,
          icon: Icons.close,
          onTap: _closeAllDictionaryPages,
        ),
        // Six times the 4px gap used on the leading side between
        // Back and Close. Big enough that the right-side Close
        // reads as a standalone escape hatch rather than a member
        // of the half-screen/search cluster; small enough that the
        // icon still lives inside the actions strip.
        const SizedBox(width: 24),
        JidoujishoIconButton(
          tooltip: t.hm_switch_to_half_screen,
          icon: Icons.fullscreen_exit,
          onTap: () {
            appModel.toggleAutoFullScreenDictionary();
            if (widget.killOnPop) {
              appModel.leaveExternalDictionary();
            } else {
              Navigator.pop(context);
            }
          },
        ),
        JidoujishoIconButton(
          tooltip: t.search,
          icon: Icons.search,
          onTap: _startEditing,
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  /// Builds the body: results, search history, placeholders, or a
  /// bare progress indicator depending on state. Mirrors the
  /// previous `buildFloatingSearchBody` dispatch logic but without
  /// the FloatingSearchBar transition parameter — we are no
  /// longer inside a FloatingSearchBar.
  Widget _buildBody() {
    if (appModel.dictionaries.isEmpty) {
      return buildImportDictionariesPlaceholderMessage();
    }
    final String currentQuery = _queryNotifier.value;
    if (currentQuery.isEmpty) {
      if (appModel
          .getSearchHistory(historyKey: DictionaryMediaType.instance.uniqueKey)
          .isEmpty) {
        return buildEnterSearchTermPlaceholderMessage();
      } else {
        return JidoujishoSearchHistory(
          uniqueKey: DictionaryMediaType.instance.uniqueKey,
          onSearchTermSelect: (searchTerm) {
            _queryNotifier.value = searchTerm;
            search(searchTerm);
          },
          onUpdate: () {
            setState(() {});
          },
        );
      }
    }
    if (_isSearching) {
      if (_result != null) {
        if (_result!.headings.isNotEmpty) {
          return buildSearchResult();
        } else {
          return buildNoSearchResultsPlaceholderMessage();
        }
      } else {
        return const SizedBox.shrink();
      }
    }
    if (_result == null || _result!.headings.isEmpty) {
      return buildNoSearchResultsPlaceholderMessage();
    }

    return buildSearchResult();
  }

  /// Turns the term in the top bar into a text field holding it, the
  /// cursor at the end, and raises the keyboard. Only ever called from a
  /// tap (or for an empty start, where there is nothing to show).
  void _startEditing() {
    final String query = _queryNotifier.value;
    _termController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing) {
        _termFocus.requestFocus();
      }
    });
  }

  /// Back to the term as text, the keyboard down; nothing searched.
  void _stopEditing() {
    if (!_editing || !mounted) {
      return;
    }
    _termFocus.unfocus();
    setState(() => _editing = false);
  }

  /// Enter or the keyboard's search key: search for [value].
  void _submitTerm(String value) {
    final String term = value.trim();
    _stopEditing();
    if (term.isNotEmpty) {
      _queryNotifier.value = term;
      search(term);
    }
  }

  void searchAgain() {
    _result = null;
    search(_queryNotifier.value);
  }

  Duration get historyDelay => Duration.zero;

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

  void search(
    String query, {
    int? overrideMaximumTerms,
  }) async {
    if (lastQuery == query && overrideMaximumTerms == null) {
      return;
    } else {
      lastQuery = query;
    }

    overrideMaximumTerms ??= appModel.maximumTerms;

    if (mounted) {
      setState(() {
        _isSearching = true;
      });
    }

    try {
      if (kLookupTrace) lookupTrace('page search start q=$query');
      _result = await appModel.searchDictionary(
        searchTerm: query,
        searchWithWildcards: true,
        overrideMaximumTerms: overrideMaximumTerms,
      );
      if (kLookupTrace) {
        lookupTrace('page search done q=$query '
            'headings=${_result?.headings.length}');
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => lookupTrace('page result frame q=$query'));
      }
    } finally {
      if (_result != null) {
        if (query == _queryNotifier.value) {
          if (mounted) {
            setState(() {
              _isSearching = false;
              _showMore = _result!.headings.length < overrideMaximumTerms!;
            });
          }
          Future.delayed(historyDelay, () async {
            if (query == _queryNotifier.value) {
              appModel.addToSearchHistory(
                historyKey: DictionaryMediaType.instance.uniqueKey,
                searchTerm: _queryNotifier.value,
              );
            }
            if (_result!.headings.isNotEmpty) {
              appModel.addToDictionaryHistory(result: _result!);
            }
          });
        }
      }
    }
  }

  @override
  void onSearch(String searchTerm, {String? sentence = ''}) async {
    await appModel.openRecursiveDictionarySearch(
      searchTerm: searchTerm,
      killOnPop: false,
      onUpdateQuery: widget.onUpdateQuery,
    );
  }

  void showDeleteSearchHistoryPrompt() async {
    Widget alertDialog = PillDialog(
      title: Text(t.clear_search_title),
      content: Text(t.clear_browser_description),
      actions: <Widget>[
        TextButton(
          child: Text(
            t.dialog_clear,
            style: TextStyle(
              color: theme.colorScheme.primary,
            ),
          ),
          onPressed: () async {
            appModel.clearSearchHistory(
                historyKey: DictionaryMediaType.instance.uniqueKey);
            _queryNotifier.value = '';

            if (mounted) {
              Navigator.pop(context);
              setState(() {});
            }
          },
        ),
        TextButton(
          child: Text(t.dialog_cancel),
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );

    await showDialog(
      context: context,
      builder: (context) => alertDialog,
    );
  }

  Widget buildSearchResult() {
    Color? cardColor;
    if (!_isCreatorOpen) {
      cardColor = appModel.overrideDictionaryColor?.withValues(alpha: 1);
    }

    return DictionaryResultPage(
      cardColor: cardColor,
      onSearch: onSearch,
      onStash: onStash,
      onShare: onShare,
      result: _result!,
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
                      _queryNotifier.value,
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

  /// Get padding meant for a placeholder message in a floating body.
  EdgeInsets get floatingBodyPadding => EdgeInsets.only(
        top: (MediaQuery.of(context).size.height / 2) -
            (AppBar().preferredSize.height * 2),
      );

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
        icon: Icons.auto_stories_rounded,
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

/// [data] with the text in [AppModel.dictionaryLanguage]'s font and
/// locale, when a 日本語辞書 launch made that differ from the app's
/// language. The app-wide theme carries the target language's, and the
/// locale also decides which CJK glyph forms are drawn.
ThemeData withDictionaryLanguage(AppModel appModel, ThemeData data) {
  if (!appModel.hasDictionaryLanguageOverride) {
    return data;
  }
  final language = appModel.dictionaryLanguage;
  final String? fontFamily = appModel.uiTheme.fontFamily.isEmpty
      ? language.defaultFontFamily
      : null;
  TextStyle? relocale(TextStyle? style) => style?.copyWith(
        fontFamily: fontFamily,
        locale: language.locale,
        textBaseline: language.textBaseline,
      );
  final TextTheme tt = data.textTheme;
  return data.copyWith(
    textTheme: tt.copyWith(
      displayLarge: relocale(tt.displayLarge),
      displayMedium: relocale(tt.displayMedium),
      displaySmall: relocale(tt.displaySmall),
      headlineLarge: relocale(tt.headlineLarge),
      headlineMedium: relocale(tt.headlineMedium),
      headlineSmall: relocale(tt.headlineSmall),
      titleLarge: relocale(tt.titleLarge),
      titleMedium: relocale(tt.titleMedium),
      titleSmall: relocale(tt.titleSmall),
      bodyLarge: relocale(tt.bodyLarge),
      bodyMedium: relocale(tt.bodyMedium),
      bodySmall: relocale(tt.bodySmall),
      labelLarge: relocale(tt.labelLarge),
      labelMedium: relocale(tt.labelMedium),
      labelSmall: relocale(tt.labelSmall),
    ),
  );
}
