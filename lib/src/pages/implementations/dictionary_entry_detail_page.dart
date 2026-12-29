part of 'dictionary_term_page.dart';

/// Marks a part of a result card that has a tap of its own (a button, a
/// chip, a kanji), so that a tap there does not also open the entry page
/// — see [_CardTap].
class _TapBlock extends StatelessWidget {
  const _TapBlock({required this.child});

  final Widget child;

  static const Object _mark = Object();

  @override
  Widget build(BuildContext context) => MetaData(metaData: _mark, child: child);
}

/// Opens the entry page on a tap anywhere on a result card that does
/// nothing else: the translation, the white space, the headword line
/// outside a kanji.
///
/// A plain [GestureDetector] cannot do this: the meanings sit in a
/// selection area whose own tap recogniser is deeper and wins the arena,
/// so a tap on the translation never reached the card. This watches the
/// raw pointer instead and asks the hit test what lies under the finger:
/// a part marked [_TapBlock], or a text span with a recogniser (a
/// Japanese word in a meaning, a link), keeps the tap for itself.
class _CardTap extends StatefulWidget {
  const _CardTap({required this.onOpen, required this.child});

  final VoidCallback onOpen;
  final Widget child;

  @override
  State<_CardTap> createState() => _CardTapState();
}

class _CardTapState extends State<_CardTap> {
  final GlobalKey _key = GlobalKey();
  int _pointers = 0;
  int? _pointer;
  Offset _down = Offset.zero;
  Duration _downTime = Duration.zero;
  bool _candidate = false;
  bool _flash = false;

  void _onDown(PointerDownEvent event) {
    _pointers++;
    // A tap that stops a moving list, or a second finger (a pinch), is
    // not a tap on the card.
    final bool scrolling =
        Scrollable.maybeOf(context)?.position.isScrollingNotifier.value ??
        false;
    _candidate = _pointers == 1 && !scrolling;
    _pointer = event.pointer;
    _down = event.position;
    _downTime = event.timeStamp;
  }

  void _onUp(PointerUpEvent event) {
    _pointers = (_pointers - 1).clamp(0, 10);
    final bool tap =
        _candidate &&
        event.pointer == _pointer &&
        (event.position - _down).distance < kTouchSlop &&
        event.timeStamp - _downTime < kLongPressTimeout;
    _candidate = false;
    if (!tap || !_free(event)) return;
    // Show at once that the tap was taken, and open the page after that
    // frame: the page's first frame may take a moment.
    setState(() => _flash = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onOpen();
    });
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      if (mounted) setState(() => _flash = false);
    });
  }

  /// Whether nothing under the finger has a tap of its own.
  bool _free(PointerUpEvent event) {
    final RenderObject? self = _key.currentContext?.findRenderObject();
    if (self == null) return false;
    final HitTestResult result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, event.position, event.viewId);
    for (final HitTestEntry entry in result.path) {
      final HitTestTarget target = entry.target;
      if (identical(target, self)) return true;
      if (target is RenderMetaData &&
          identical(target.metaData, _TapBlock._mark)) {
        return false;
      }
      if (target is TextSpan && target.recognizer != null) return false;
    }
    // The card is not under the finger at all (something lies over it).
    return false;
  }

  @override
  Widget build(BuildContext context) => Listener(
    key: _key,
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onDown,
    onPointerUp: _onUp,
    onPointerCancel: (_) {
      _pointers = (_pointers - 1).clamp(0, 10);
      _candidate = false;
    },
    child: _flash
        ? Container(
            foregroundDecoration: BoxDecoration(
              color: PillTheme.of(context).frame.withValues(alpha: 0.18),
            ),
            child: widget.child,
          )
        : widget.child,
  );
}

/// One section of the entry page.
class _EntrySection {
  const _EntrySection({
    required this.key,
    required this.title,
    required this.icon,
    required this.role,
    required this.body,
    this.count,
    this.busy = false,
  });

  /// Whether the content is still being fetched: a spinner stands where
  /// the count will.
  final bool busy;

  final String key;
  final String title;
  final IconData icon;

  /// The colour of the icon, on heading and chip alike.
  final MenuRole role;
  final int? count;
  final Widget Function() body;
}

/// Everything about one entry on one page: the meanings of every
/// dictionary, the conjugation, all example sentences, the kanji, related
/// words and the word lists it is on.
///
/// Opened by a tap on a result card ([_CardTap]). Under the header a row
/// of chips, one per section, jumps to a section and unfolds it; a held
/// chip is dragged to reorder the sections. Each section folds on a tap
/// on its heading. Order and fold state are remembered
/// ([AppModel.entryPageSectionOrder], [AppModel.entryPageOpenSections]).
///
/// A screen of the look-up chain (see [ScreenTrail]).
class DictionaryEntryDetailPage extends ConsumerStatefulWidget {
  /// Create the page for [heading].
  const DictionaryEntryDetailPage({
    required this.heading,
    this.onStash,
    this.onShare,
    super.key,
  });

  /// The entry shown.
  final DictionaryHeading heading;

  /// The stash action of the card the page was opened from.
  final Function(String)? onStash;

  /// The share action of the card the page was opened from.
  final Function(String)? onShare;

  /// Open the page for [heading] over the current screen.
  static Future<void> open(
    BuildContext context, {
    required DictionaryHeading heading,
    Function(String)? onStash,
    Function(String)? onShare,
  }) {
    Route<void> create() => TrailMaterialRoute<void>(
      reopen: create,
      builder: (_) => DictionaryEntryDetailPage(
        heading: heading,
        onStash: onStash,
        onShare: onShare,
      ),
    );
    return ScreenTrail.push<void>(Navigator.of(context), create);
  }

  /// Open the page for the word [term] read [reading] (any reading when
  /// empty); when no dictionary has exactly that word, search for it
  /// instead.
  static Future<void> openFor(
    BuildContext context,
    AppModel appModel,
    String term,
    String reading,
  ) async {
    final DictionaryHeading? heading = await find(appModel, term, reading);
    if (!context.mounted) return;
    if (heading == null) {
      await appModel.openRecursiveDictionarySearch(
        searchTerm: term,
        killOnPop: false,
      );
      return;
    }
    await open(context, heading: heading);
  }

  /// The heading of the word [term] read [reading] (any reading when
  /// empty); null when no dictionary has exactly that word.
  static Future<DictionaryHeading?> find(
    AppModel appModel,
    String term,
    String reading,
  ) async {
    final result = await appModel.searchDictionary(
      searchTerm: term,
      searchWithWildcards: false,
    );
    final same = result.headings.where((h) => h.term == term);
    return same.firstWhereOrNull(
          (h) => reading.isEmpty || h.reading == reading,
        ) ??
        same.firstOrNull;
  }

  @override
  ConsumerState<DictionaryEntryDetailPage> createState() =>
      _DictionaryEntryDetailPageState();
}

class _DictionaryEntryDetailPageState
    extends ConsumerState<DictionaryEntryDetailPage> {
  static const List<String> _defaultOrder = [
    'meanings',
    'conjugation',
    'examples',
    'kanji',
    'related',
    'lists',
  ];

  late List<String> _order;
  late Set<String> _open;
  final Map<String, GlobalKey> _keys = {
    for (final k in _defaultOrder) k: GlobalKey(),
  };

  /// (term, reading) of words beginning with the headword, containing it
  /// and read the same; null until computed.
  List<(String, String)>? _begins;
  List<(String, String)>? _contains;
  List<(String, String)>? _sameReading;

  /// How many dictionaries of the meanings are laid out so far.
  int _meaningsShown = 0;
  bool _meaningStepPending = false;

  /// The related word being fetched after a tap on its pill.
  String? _opening;

  // Read once, when the page opens — not on every rebuild.
  late final Map<String, bool> _hidden;
  late final Map<String, List<DictionaryEntry>> _byDictionary;
  late final List<(String, String, String, String, String)>? _conjugation;
  late final List<ExampleSentence> _examples;
  late final List<String> _characters;
  late final List<DictionaryFrequency> _frequencies;

  /// The language the entry was looked up in, and the sentence it was
  /// opened from with the title of its source — read once, as the page
  /// opens, for the screenshot answer ([ScreenEntryMark]).
  late final String _language;
  late final String _fromText;
  late final String _fromTitle;

  DictionaryHeading get heading => widget.heading;

  void _prepare(AppModel appModel) {
    _hidden = {
      for (final d in appModel.dictionaries)
        d.name: d.isHidden(appModel.dictionaryLanguage),
    };
    final Map<String, int> order = {
      for (final d in appModel.dictionaries) d.name: d.order,
    };
    final entries =
        heading.entries
            .where((e) => !(_hidden[e.dictionary.value!.name] ?? false))
            .toList()
          ..sort(
            (a, b) => (order[a.dictionary.value!.name] ?? 0).compareTo(
              order[b.dictionary.value!.name] ?? 0,
            ),
          );
    _byDictionary = {};
    for (final e in entries) {
      _byDictionary.putIfAbsent(e.dictionary.value!.name, () => []).add(e);
    }
    final String? conjugationClass = JapaneseConjugation.classOf(
      partOfSpeechCodes(entries),
    );
    _conjugation = conjugationClass == null
        ? null
        : JapaneseConjugation.table(heading.term, conjugationClass);
    _examples = ExampleSentences.forWord(
      appModel.database,
      heading.term,
      heading.reading,
      limit: 200,
    );
    _characters = [];
    for (final c in heading.term.characters) {
      if (KanjiBreakdown.isKanji(c) && c != '々' && !_characters.contains(c)) {
        _characters.add(c);
      }
    }
    _frequencies = [
      ...heading.frequencies,
      ...appModel.getNoReadingFrequencies(heading: heading),
    ].where((f) => !(_hidden[f.dictionary.value?.name] ?? false)).toList();
  }

  /// Fetch the related word of a pill and open its page; the pill shows
  /// a spinner meanwhile.
  Future<void> _openWord((String, String) word) async {
    if (_opening != null) return;
    setState(() => _opening = word.$1);
    final AppModel appModel = ref.read(appProvider);
    final DictionaryHeading? found = await DictionaryEntryDetailPage.find(
      appModel,
      word.$1,
      word.$2,
    );
    if (!mounted) return;
    setState(() => _opening = null);
    if (found == null) {
      await appModel.openRecursiveDictionarySearch(
        searchTerm: word.$1,
        killOnPop: false,
      );
    } else {
      await DictionaryEntryDetailPage.open(context, heading: found);
    }
  }

  @override
  void initState() {
    super.initState();
    final AppModel appModel = ref.read(appProvider);
    final stored = appModel.entryPageSectionOrder;
    _order = [
      ...stored.where(_defaultOrder.contains),
      ..._defaultOrder.where((k) => !stored.contains(k)),
    ];
    _open = appModel.entryPageOpenSections;
    _prepare(appModel);
    _language = appModel.dictionaryLanguage.languageCode;
    final (String, String) from = appModel.lookupSentence();
    _fromText = from.$1;
    _fromTitle = from.$2;
    // After the first frame: the list of words containing the headword
    // is read from a file the first time.
    WidgetsBinding.instance.addPostFrameCallback((_) => _findRelated());
  }

  /// Find the related words off the main isolate: the database answers
  /// from its own, the scan for words containing the headword runs in a
  /// worker.
  Future<void> _findRelated() async {
    if (!mounted) return;
    final AppModel appModel = ref.read(appProvider);
    final Isar db = appModel.database;
    final Map<int, Dictionary> dictionaries = {
      for (final d in appModel.dictionaries) d.id: d,
    };
    bool visible(int id) =>
        dictionaries[id] != null &&
        !dictionaries[id]!.isHidden(appModel.dictionaryLanguage);
    final String term = heading.term;
    final String reading = heading.reading;

    List<(String, String)> distinct(Iterable<DictionaryEntry> entries) {
      final seen = <String>{};
      final out = <(String, String)>[];
      for (final e in entries) {
        if (e.term == term || !visible(e.dictionaryId)) continue;
        if (seen.add(e.term)) out.add((e.term, e.reading));
      }
      out.sort((a, b) => a.$1.length.compareTo(b.$1.length));
      return out.take(30).toList();
    }

    final containing = appModel.termsContaining(term);
    final begins = distinct(
      await db.dictionaryEntrys
          .where()
          .termStartsWith(term)
          .limit(600)
          .findAll(),
    );
    final sameReading = reading.isEmpty
        ? const <(String, String)>[]
        : distinct(
            await db.dictionaryEntrys
                .where()
                .readingEqualTo(reading)
                .limit(300)
                .findAll(),
          );
    final contains = [
      for (final found in await containing)
        if (found != term && !found.startsWith(term)) (found, ''),
    ].take(30).toList();

    if (!mounted) return;
    setState(() {
      _begins = begins;
      _sameReading = sameReading;
      _contains = contains;
    });
  }

  void _toggle(String key) {
    setState(() {
      if (!_open.remove(key)) _open.add(key);
    });
    ref.read(appProvider).entryPageOpenSections = _open;
  }

  /// Unfold [key] and bring its heading into view.
  void _jump(String key) {
    if (!_open.contains(key)) {
      setState(() => _open.add(key));
      ref.read(appProvider).entryPageOpenSections = _open;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = _keys[key]?.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Move the chip [key] to where the chip [before] is, live.
  void _move(String key, String before) {
    if (key == before) return;
    final int from = _order.indexOf(key);
    final int to = _order.indexOf(before);
    if (from < 0 || to < 0) return;
    setState(() {
      _order
        ..removeAt(from)
        ..insert(to, key);
    });
  }

  void _storeOrder() => ref.read(appProvider).entryPageSectionOrder = _order;

  @override
  Widget build(BuildContext context) {
    final AppModel appModel = ref.watch(appProvider);
    final PillTheme pills = PillTheme.of(context);
    final Color color = Color(appModel.dictionaryFontColor);
    final Color muted = color.withValues(alpha: 0.65);
    final double size = appModel.dictionaryFontSize;
    final Color divider = Color.lerp(pills.background, pills.frame, 0.7)!;

    void onSearch(String term) => appModel.openRecursiveDictionarySearch(
      searchTerm: term,
      killOnPop: false,
    );
    void onStash(String term) => widget.onStash != null
        ? widget.onStash!(term)
        : appModel.addToStash(terms: [term]);
    void onShare(String term) => widget.onShare != null
        ? widget.onShare!(term)
        : SharePlus.instance.share(ShareParams(text: term));

    final hidden = _hidden;
    final byDictionary = _byDictionary;
    final conjugation = _conjugation;
    final examples = _examples;
    final characters = _characters;
    final frequencies = _frequencies;

    // The meanings come one dictionary a frame: laying out seven long
    // definitions in the first frame kept the page from appearing.
    final int meaningsShown = _meaningsShown.clamp(0, byDictionary.length);
    if (meaningsShown < byDictionary.length && !_meaningStepPending) {
      _meaningStepPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _meaningStepPending = false;
        if (mounted) setState(() => _meaningsShown++);
      });
    }
    final lists = WordLists.all(appModel.database);
    final onLists = WordLists.listsContaining(
      appModel.database,
      heading.term,
      heading.reading,
    );
    final int? relatedCount = _begins == null
        ? null
        : _begins!.length + _contains!.length + _sameReading!.length;

    TextStyle text(double scale, {Color? c, FontWeight? weight}) => TextStyle(
      fontSize: size * scale,
      color: c ?? color,
      fontWeight: weight,
    );

    Widget busy(double side) => SizedBox(
      width: side,
      height: side,
      child: CircularProgressIndicator(strokeWidth: 2, color: pills.frame),
    );

    Widget wordPill((String, String) word) => InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => _openWord(word),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          border: Border.all(color: pills.frame, width: kPillRegularWidth),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _opening == word.$1 ? '${word.$1} ' : '${word.$1} ›',
              style: text(0.8, c: pills.label),
            ),
            // The word is being fetched.
            if (_opening == word.$1) busy(size * 0.6),
          ],
        ),
      ),
    );

    Widget wordGroup(String label, List<(String, String)>? words) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: text(0.7, c: muted, weight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          if (words == null)
            const SizedBox.shrink()
          else if (words.isEmpty)
            Text(t.entry_none, style: text(0.8, c: muted))
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: words.map(wordPill).toList(),
            ),
        ],
      ),
    );

    final sections = <String, _EntrySection>{
      'meanings': _EntrySection(
        key: 'meanings',
        title: t.entry_meanings,
        icon: Icons.translate,
        role: MenuRole.view,
        count: byDictionary.length,
        body: () => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final name in byDictionary.keys.take(meaningsShown)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      shortDictionaryName(name),
                      style: text(0.7, c: muted, weight: FontWeight.bold),
                    ),
                    for (final tag in {
                      for (final e in byDictionary[name]!) ...e.tags,
                    })
                      JidoujishoTag(
                        text: tag.name,
                        message: tag.notes,
                        backgroundColor: tag.color,
                      ),
                  ],
                ),
              ),
              for (final entry in byDictionary[name]!)
                DictionaryEntryPage(
                  key: ValueKey(entry.id),
                  entry: entry,
                  heading: heading,
                  onSearch: onSearch,
                  onStash: onStash,
                  onShare: onShare,
                  compact: true,
                  showTags: false,
                ),
            ],
          ],
        ),
      ),
      if (conjugation != null)
        'conjugation': _EntrySection(
          key: 'conjugation',
          title: t.entry_conjugation,
          icon: Icons.account_tree_outlined,
          role: MenuRole.call,
          body: () => _ConjugationTable(rows: conjugation),
        ),
      if (examples.isNotEmpty)
        'examples': _EntrySection(
          key: 'examples',
          title: t.entry_examples,
          icon: Icons.format_quote,
          role: MenuRole.contact,
          count: examples.length,
          body: () => _ExampleList(term: heading.term, examples: examples),
        ),
      if (characters.isNotEmpty)
        'kanji': _EntrySection(
          key: 'kanji',
          title: t.entry_kanji,
          icon: Icons.grid_view,
          role: MenuRole.message,
          count: characters.length,
          body: () => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final c in characters) _kanjiRow(appModel, c, text, muted),
            ],
          ),
        ),
      'related': _EntrySection(
        key: 'related',
        title: t.entry_related,
        icon: Icons.hub_outlined,
        role: MenuRole.share,
        count: relatedCount,
        busy: relatedCount == null,
        body: () => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            wordGroup(t.entry_begins(term: heading.term), _begins),
            wordGroup(t.entry_contains(term: heading.term), _contains),
            if (heading.reading.isNotEmpty)
              wordGroup(
                t.entry_same_reading(reading: heading.reading),
                _sameReading,
              ),
          ],
        ),
      ),
      'lists': _EntrySection(
        key: 'lists',
        title: t.word_lists,
        icon: Icons.star,
        role: MenuRole.view,
        count: onLists.isEmpty ? null : onLists.length,
        body: () => lists.isEmpty
            ? Text(t.entry_no_lists, style: text(0.8, c: muted))
            : Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final list in lists)
                    _listChip(
                      appModel,
                      pills,
                      list,
                      onLists.contains(list.id),
                      text,
                    ),
                ],
              ),
      ),
    };
    final shown = _order.where(sections.containsKey).toList();

    Widget chip(_EntrySection s) {
      final Widget face = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: pills.background,
          border: Border.all(color: pills.frame, width: kPillRegularWidth),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(s.icon, size: size * 0.9, color: pills.role(s.role)),
            const SizedBox(width: 6),
            Text(
              s.count == null ? s.title : '${s.title} ${s.count}',
              style: text(0.75, c: pills.label),
            ),
            if (s.busy) ...[const SizedBox(width: 6), busy(size * 0.6)],
          ],
        ),
      );
      return DragTarget<String>(
        onWillAcceptWithDetails: (details) {
          _move(details.data, s.key);
          return true;
        },
        onAcceptWithDetails: (_) => _storeOrder(),
        builder: (context, _, _) => LongPressDraggable<String>(
          data: s.key,
          // The tick that says the chip is ready to move.
          onDragStarted: HapticFeedback.vibrate,
          onDragEnd: (_) => _storeOrder(),
          onDraggableCanceled: (_, _) => _storeOrder(),
          feedback: Material(type: MaterialType.transparency, child: face),
          childWhenDragging: Opacity(opacity: 0.35, child: face),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => _jump(s.key),
            child: face,
          ),
        ),
      );
    }

    Widget section(_EntrySection s) {
      final bool open = _open.contains(s.key);
      return Column(
        key: _keys[s.key],
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 1, color: divider),
          InkWell(
            onTap: () => _toggle(s.key),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(s.icon, size: size * 1.25, color: pills.role(s.role)),
                  const SizedBox(width: 8),
                  Text(
                    s.title,
                    style: text(1, c: pills.label, weight: FontWeight.bold)
                        .copyWith(
                          decoration: TextDecoration.underline,
                          decorationColor: pills.label,
                        ),
                  ),
                  if (s.count != null) ...[
                    const SizedBox(width: 8),
                    Text('${s.count}', style: text(0.8, c: muted)),
                  ],
                  if (s.busy) ...[const SizedBox(width: 8), busy(size * 0.7)],
                  const Spacer(),
                  Icon(
                    open ? Icons.expand_more : Icons.chevron_right,
                    size: size * 1.25,
                    color: pills.label,
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: s.body(),
            ),
        ],
      );
    }

    return ScreenEntryMark(
      term: heading.term,
      reading: heading.reading,
      kind: 'word',
      language: _language,
      fromText: _fromText,
      fromTitle: _fromTitle,
      fromApp: _fromText.isEmpty ? '' : 'shiroikuma.jisho',
      child: Scaffold(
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
        title: Text(heading.term),
        actions: [
          IconButton(
            tooltip: t.search,
            icon: const Icon(Icons.search),
            onPressed: () => onSearch(heading.term),
          ),
          IconButton(
            tooltip: t.trail_close,
            icon: const Icon(Icons.close),
            onPressed: () => appModel.closeLookupChain(context),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The chip index stays in view: it is not part of what scrolls.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final k in shown) chip(sections[k]!)],
            ),
          ),
          Container(height: 1, color: divider),
          Expanded(
            // Pinch to resize, as on the result list; the size is shared.
            child: DictionaryFontPinch(
              builder: (context, pinching) => SingleChildScrollView(
                physics: pinching ? const NeverScrollableScrollPhysics() : null,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _DictionaryTermTopRow(
                      heading: heading,
                      onSearch: onSearch,
                      dictionaryNamesByHidden: hidden,
                    ),
                    if (frequencies.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          '${t.entry_frequency}  ${frequencies.map((f) => '${f.dictionary.value?.name ?? ''} #${f.displayValue}').join(' · ')}',
                          style: text(0.7, c: muted),
                        ),
                      ),
                    const SizedBox(height: 8),
                    for (final k in shown) section(sections[k]!),
                    Container(height: 1, color: divider),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  /// One kanji with its meanings, readings and stroke count; opens its
  /// kanji page.
  Widget _kanjiRow(
    AppModel appModel,
    String character,
    TextStyle Function(double, {Color? c, FontWeight? weight}) text,
    Color muted,
  ) {
    final DictionaryKanji? k = appModel.database.dictionaryKanjis
        .where()
        .characterEqualTo(character)
        .findFirstSync();
    final String? strokes = k?.stat('strokes');
    final details = [
      if (k != null && k.meanings.isNotEmpty) k.meanings.take(3).join('; '),
      if (k != null && k.onyomi.isNotEmpty) k.onyomi.join('、'),
      if (k != null && k.kunyomi.isNotEmpty) k.kunyomi.join('、'),
      if (strokes != null) t.entry_strokes(n: strokes),
    ];
    final PillTheme pills = PillTheme.of(context);
    // A box of its own per kanji; the kanji is as tall as its lines.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => KanjiPage.open(context, character: character),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: pills.frame, width: kPillRegularWidth),
            borderRadius: BorderRadius.circular(14),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: appModel.dictionaryFontSize * 2.4,
                  ),
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: Text(
                      character,
                      // Minchō, unless a heading font is set.
                      style: text(1, weight: FontWeight.bold).copyWith(
                        height: 1,
                        fontFamily: appModel.dictionaryHeadingFontFamily.isEmpty
                            ? 'NotoSerifJP'
                            : appModel.dictionaryHeadingFontFamily,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(details.join('\n'), style: text(0.8, c: muted)),
                  ),
                ),
                Center(
                  child: Text('›', style: text(1.2, c: pills.label)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A word list as a chip: on it (thick frame, bold, filled star) or
  /// not; a tap puts the word on the list or takes it off.
  Widget _listChip(
    AppModel appModel,
    PillTheme pills,
    WordList list,
    bool on,
    TextStyle Function(double, {Color? c, FontWeight? weight}) text,
  ) => InkWell(
    borderRadius: BorderRadius.circular(999),
    onTap: () {
      WordLists.set(
        appModel.database,
        list.id!,
        heading.term,
        heading.reading,
        present: !on,
      );
      setState(() {});
    },
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(
          color: pills.frame,
          width: on ? pills.filterOnWidth : pills.filterOffWidth,
        ),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            on ? Icons.star : Icons.star_border,
            size: appModel.dictionaryFontSize * 0.9,
            color: pills.role(MenuRole.view),
          ),
          const SizedBox(width: 6),
          Text(
            list.name,
            style: text(
              0.8,
              c: pills.label,
              weight: on ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ],
      ),
    ),
  );
}
