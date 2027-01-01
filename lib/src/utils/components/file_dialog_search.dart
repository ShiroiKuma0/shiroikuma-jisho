part of 'file_dialog.dart';

// The search of the file dialog as it is seen: the field, the pills under it,
// the help with the tags, “How to search”, and the filters above what was
// found. What it finds, and how the text changes, is in `file_search.dart`.

/// The three ways to search.
enum _Way {
  name('Aa', DialogRole.searchName),
  tags('--', DialogRole.searchTags),
  regex('^…\$', DialogRole.searchRegex);

  const _Way(this.sign, this.role);

  final String sign;
  final DialogRole role;

  String get label => switch (this) {
    name => t.fs_name,
    tags => t.fs_tags,
    regex => t.fs_regex,
  };
}

/// What stands in the place of the path and the list while it is open.
enum _Panel { how, tags }

/// One search, from the tap on its tool until it ends.
class _Search {
  _Search(this._changed, this._lookAgain) {
    field.addListener(_typed);
  }

  final VoidCallback _changed;
  final VoidCallback _lookAgain;
  final _TagField field = _TagField();
  final FocusNode focus = FocusNode();
  FileSearch? _tree;
  SearchSpec? _last;
  String _text = '';

  _Panel? panel;
  bool regex = false;
  FileKind? kind;
  Set<String> tags = {};
  bool untagged = false;

  String get text => field.text;

  /// The tags are searched as soon as ` -- ` stands in the text.
  _Way get way => regex
      ? _Way.regex
      : SearchText.tagsFrom(text) >= 0
      ? _Way.tags
      : _Way.name;

  /// What is looked for; null with an empty field.
  SearchSpec? get spec => text.trim().isEmpty
      ? null
      : SearchSpec(
          regex ? text : text.trim(),
          regex: regex,
          kind: kind,
          tags: tags,
          untagged: untagged,
        );

  SearchFound? get found => _tree?.found;
  CountedTags get all => _tree?.all ?? CountedTags.none();

  /// Walk the tree under [at].
  void walk(String at, {required bool hidden}) {
    _tree?.dispose();
    _tree = FileSearch(at, hidden: hidden)..addListener(_changed);
  }

  void look(List<ListedTag> list, FileOrder order) =>
      unawaited(_tree?.look(spec, list, order));

  void _typed() {
    // The field also speaks when only its cursor moves.
    if (text == _text) return;
    _text = text;
    if (panel == _Panel.tags && way != _Way.tags) panel = null;
    update();
  }

  /// Look again if anything that is asked for has changed.
  void update() {
    field.inTags = way == _Way.tags;
    final now = spec;
    if (now != _last) {
      _last = now;
      _lookAgain();
    }
    _changed();
  }

  void write(String text) => field.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  void go(_Way to) {
    if (to != _Way.tags && panel == _Panel.tags) panel = null;
    if (to != way) {
      switch (to) {
        case _Way.name:
          regex = false;
          write(SearchText.toName(text));
        case _Way.tags:
          regex = false;
          write(SearchText.toTags(text));
        case _Way.regex:
          // A sign with nothing behind it was only the way of the tags.
          if (text.trimRight().endsWith('--')) write(SearchText.toName(text));
          regex = true;
      }
    }
    update();
  }

  void clearFilters() {
    kind = null;
    tags = {};
    untagged = false;
    update();
  }

  void clear() {
    regex = false;
    panel = null;
    write('');
    clearFilters();
  }

  void dispose() {
    _tree?.dispose();
    field.dispose();
    focus.dispose();
  }
}

/// The field's text with the part that asks for tags bold and in colour.
class _TagField extends TextEditingController {
  Color? color;
  bool inTags = false;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required bool withComposing,
    TextStyle? style,
  }) {
    final from = inTags ? SearchText.tagsFrom(text) : -1;
    if (from < 0 || (withComposing && value.isComposingRangeValid)) {
      return super.buildTextSpan(
        context: context,
        withComposing: withComposing,
        style: style,
      );
    }
    return TextSpan(
      style: style,
      children: [
        TextSpan(text: text.substring(0, from)),
        TextSpan(
          text: text.substring(from),
          style: TextStyle(color: color, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}

class _RoundTap extends StatelessWidget {
  const _RoundTap(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: InkResponse(
      onTap: onTap,
      radius: 20,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(
          icon,
          size: 20,
          color: dialogColor(context, DialogRole.fileTool),
        ),
      ),
    ),
  );
}

class _SearchField extends StatelessWidget {
  const _SearchField(this.s, {required this.onEnd});

  final _Search s;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    s.field.color = dialogColor(context, DialogRole.searchTags);
    final empty = s.text.isEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: StadiumBorder(
            side: BorderSide(color: p.frame, width: kPillRegularWidth),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            children: [
              Icon(
                Icons.search_rounded,
                size: 20,
                color: dialogColor(context, DialogRole.fileTool),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: s.field,
                  focusNode: s.focus,
                  autofocus: true,
                  autocorrect: false,
                  style: TextStyle(color: p.label, fontSize: 16),
                  cursorColor: p.frame,
                  decoration: _bare.copyWith(
                    hintText: t.fs_field,
                    hintStyle: TextStyle(color: p.note, fontSize: 16),
                  ),
                ),
              ),
              _RoundTap(
                Icons.close_rounded,
                empty ? t.fd_search_end : t.fs_empty,
                empty ? onEnd : s.clear,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small pill of the search: outlined, thick while it is [on].
class _Small extends StatelessWidget {
  const _Small({
    required this.on,
    required this.frame,
    required this.onTap,
    required this.children,
  });

  final bool on;
  final Color frame;
  final VoidCallback onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    child: Material(
      color: Colors.transparent,
      shape: StadiumBorder(
        side: BorderSide(
          color: frame,
          width: on ? kPillMainWidth : kPillRegularWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: children,
          ),
        ),
      ),
    ),
  );
}

Widget _word(String text, Color color, {bool bold = false, double size = 15}) =>
    Flexible(
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );

/// The ways to search and the way to the help, under the field.
class _SearchPills extends StatelessWidget {
  const _SearchPills(this.s);

  final _Search s;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final how = s.panel == _Panel.how;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final way in _Way.values)
            _Small(
              on: way == s.way,
              frame: p.frame,
              onTap: () => s.go(way),
              children: [
                _word(way.sign, dialogColor(context, way.role), bold: true),
                _word(way.label, p.label, bold: way == s.way),
              ],
            ),
          _Small(
            on: how,
            frame: p.frame,
            onTap: () {
              s.focus.unfocus();
              s
                ..panel = how ? null : _Panel.how
                ..update();
            },
            children: [
              Icon(
                Icons.menu_book_rounded,
                size: 18,
                color: dialogColor(context, DialogRole.searchHow),
              ),
              _word(t.fs_how, p.label, bold: how),
            ],
          ),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip(this.offer, {required this.onTap, this.on = false});

  final TagOffer offer;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final blue = dialogColor(context, DialogRole.searchTags);
    return _Small(
      on: on,
      frame: blue,
      onTap: onTap,
      children: [
        _word(offer.tag, p.label, bold: on, size: 14),
        if (offer.also.isNotEmpty) _word(offer.also, p.note, size: 13),
        _word('${offer.count}', blue, size: 13),
      ],
    );
  }
}

/// The tags that begin with the word being typed, and at the end of the line
/// the way to all of them.
class _TagOffers extends StatelessWidget {
  const _TagOffers(this.s, this.list);

  final _Search s;
  final List<ListedTag> list;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final open = s.panel == _Panel.tags;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 6,
                children: [
                  for (final o in SearchText.offers(s.text, s.all, list))
                    _TagChip(
                      o,
                      onTap: () => s.write(SearchText.completed(s.text, o.tag)),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _Small(
            on: open,
            frame: p.frame,
            onTap: () {
              s.focus.unfocus();
              s
                ..panel = open ? null : _Panel.tags
                ..update();
            },
            children: [
              _word(t.fs_all_tags, p.label, bold: open, size: 14),
              Icon(Icons.arrow_drop_down_rounded, size: 18, color: p.label),
            ],
          ),
        ],
      ),
    );
  }
}

/// What stands in the place of the path and the list, with its title and the
/// way out.
class _SearchPanel extends StatelessWidget {
  const _SearchPanel(this.s, this.list);

  final _Search s;
  final List<ListedTag> list;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final tags = s.panel == _Panel.tags;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: p.frame, width: 1.25),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 6, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        tags
                            ? t.fs_choose
                            : switch (s.way) {
                                _Way.name => t.fs_how_name,
                                _Way.tags => t.fs_how_tags,
                                _Way.regex => t.fs_how_regex,
                              },
                        style: TextStyle(
                          color: p.label,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  _RoundTap(Icons.close_rounded, t.fs_panel_close, () {
                    s
                      ..panel = null
                      ..update();
                  }),
                ],
              ),
            ),
            Expanded(child: tags ? _allTags(p) : _How(s)),
          ],
        ),
      ),
    );
  }

  static Widget _heading(PillTheme p, String text) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      text,
      style: TextStyle(
        color: p.note,
        fontSize: 14,
        fontWeight: FontWeight.bold,
      ),
    ),
  );

  Widget _allTags(PillTheme p) {
    final all = s.all;
    final parts = <(String, List<TagOffer>)>[
      (t.fs_chosen, SearchText.chosen(s.text, all, list)),
      for (final MapEntry(:key, :value) in SearchText.groups(all, list).entries)
        (key.isEmpty ? t.fs_group_tags : key, value),
      (t.fs_group_codes, SearchText.counted(all.codes, list)),
      (t.fs_group_years, SearchText.counted(all.years, list)),
      // Without a list every tag is only what was found.
      (
        list.isEmpty ? t.fs_group_tags : t.fs_unlisted,
        SearchText.counted(all.words, list, unlisted: true),
      ),
    ];
    // Laid in blocks, so that thousands of tags are not drawn at once.
    final blocks = <Widget Function()>[
      () =>
          Text(t.fs_choose_note, style: TextStyle(color: p.note, fontSize: 14)),
    ];
    for (final (name, of) in parts) {
      if (of.isEmpty) continue;
      blocks.add(() => _heading(p, name));
      for (var i = 0; i < of.length; i += 60) {
        final some = of.skip(i).take(60);
        blocks.add(
          () => Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final o in some)
                _TagChip(
                  o,
                  on: SearchText.has(s.text, o.tag, list),
                  onTap: () => s.write(SearchText.toggled(s.text, o.tag, list)),
                ),
            ],
          ),
        );
      }
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      itemCount: blocks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (_, i) => blocks[i](),
    );
  }
}

/// How the way in use is searched; a tap on an example puts it into the
/// field.
class _How extends StatelessWidget {
  const _How(this.s);

  final _Search s;

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    return LayoutBuilder(
      builder: (context, room) {
        Widget line(String text, [Color? color]) => Text(
          text,
          style: TextStyle(
            color: color ?? p.label,
            fontSize: 15,
            height: 20 / 15,
          ),
        );
        // Side by side, or on a narrow screen under each other.
        Widget explained(Widget what, String says) => room.maxWidth < 480
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  what,
                  Padding(
                    padding: const EdgeInsets.only(left: 12, top: 2),
                    child: Text(
                      says,
                      style: TextStyle(
                        color: p.label,
                        fontSize: 14,
                        height: 18 / 14,
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    flex: 35,
                    child: Align(alignment: Alignment.centerLeft, child: what),
                  ),
                  Expanded(
                    flex: 65,
                    child: Text(
                      says,
                      style: TextStyle(
                        color: p.label,
                        fontSize: 15,
                        height: 19 / 15,
                      ),
                    ),
                  ),
                ],
              );
        List<Widget> samples(DialogRole role, Map<String, String> of) => [
          _SearchPanel._heading(p, t.fs_examples),
          for (final MapEntry(key: sample, value: says) in of.entries)
            explained(
              _Small(
                on: false,
                frame: dialogColor(context, role),
                onTap: () {
                  s
                    ..panel = null
                    ..write(sample)
                    ..update();
                },
                children: [
                  _word(
                    sample,
                    dialogColor(context, role),
                    bold: true,
                    size: 14,
                  ),
                ],
              ),
              says,
            ),
        ];
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: switch (s.way) {
              _Way.name => [
                line(t.fs_name_1),
                line(t.fs_name_2),
                line(t.fs_name_3, p.note),
              ],
              _Way.tags => [
                line(t.fs_tags_1),
                line(t.fs_tags_2),
                ...samples(DialogRole.searchTags, {
                  'sumo -- 相撲': t.fs_eg_both,
                  '-- [227]': t.fs_eg_code,
                  '-- 2019': t.fs_eg_year,
                  '-- 相撲 歴史': t.fs_eg_and,
                  '-- 相撲|歴史': t.fs_eg_or,
                  '-- 相撲 -歴史': t.fs_eg_not,
                  '--': t.fs_eg_all,
                }),
                line(t.fs_tags_3, p.note),
                line(t.fs_tags_4, p.note),
              ],
              _Way.regex => [
                line(t.fs_regex_1),
                _SearchPanel._heading(p, t.fs_signs),
                for (final MapEntry(key: sign, value: says) in {
                  '.': t.fs_sign_any,
                  '.*': t.fs_sign_many,
                  r'^   $': t.fs_sign_ends,
                  '[abc]   [0-9]': t.fs_sign_set,
                  r'\d': t.fs_sign_digit,
                  '*   +   ?   {4}': t.fs_sign_times,
                  'a|b   ( )': t.fs_sign_or,
                  r'\.   \[   \(': t.fs_sign_self,
                }.entries)
                  explained(
                    Text(
                      sign,
                      style: TextStyle(
                        color: dialogColor(context, DialogRole.searchRegex),
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    says,
                  ),
                ...samples(DialogRole.searchRegex, {
                  r'\.pdf$': t.fs_eg_pdf,
                  '^IMG_2026': t.fs_eg_img,
                  r'\.(jpg|png)$': t.fs_eg_pictures,
                  r'\[227\]': t.fs_eg_contains,
                }),
              ],
            },
          ),
        );
      },
    );
  }
}

/// The app's filters over what was found; the bar of the shares steps aside
/// in [little] room, while the filters are folded.
class _SearchFilters extends StatelessWidget {
  const _SearchFilters(
    this.s,
    this.found, {
    required this.layout,
    required this.little,
    required this.most,
    required this.onOpenSettings,
  });

  final _Search s;
  final SearchFound found;
  final FilterLayout layout;
  final bool little;
  final double most;
  final VoidCallback onOpenSettings;

  static (String, DialogRole, IconData) _of(FileKind kind) => switch (kind) {
    FileKind.directories => (
      t.fs_kind_directories,
      DialogRole.foundDirectories,
      Icons.folder_rounded,
    ),
    FileKind.pictures => (
      t.fs_kind_pictures,
      DialogRole.foundPictures,
      Icons.image_rounded,
    ),
    FileKind.videos => (
      t.fs_kind_videos,
      DialogRole.foundVideos,
      Icons.movie_rounded,
    ),
    FileKind.audio => (
      t.fs_kind_audio,
      DialogRole.foundAudio,
      Icons.audio_file_rounded,
    ),
    FileKind.documents => (
      t.fs_kind_documents,
      DialogRole.foundDocuments,
      Icons.description_rounded,
    ),
    FileKind.archives => (
      t.fs_kind_archives,
      DialogRole.foundArchives,
      Icons.folder_zip_rounded,
    ),
    FileKind.apps => (
      t.fs_kind_apps,
      DialogRole.foundApps,
      Icons.android_rounded,
    ),
    FileKind.other => (
      t.fs_kind_other,
      DialogRole.foundOther,
      Icons.more_horiz_rounded,
    ),
  };

  void _toggle(FileKind kind) => s
    ..kind = s.kind == kind ? null : kind
    ..update();

  List<FilterChipSpec> _tagChips(
    List<(String, int)> of,
    bool Function(String tag) mine,
  ) {
    final there = {for (final (tag, _) in of) tag};
    return [
      // What is on stays in sight, although nothing that was found may carry
      // it any more.
      for (final (tag, n) in [
        for (final tag in s.tags)
          if (mine(tag) && !there.contains(tag)) (tag, 0),
        ...of.where((c) => s.tags.contains(c.$1)),
        ...of.where((c) => !s.tags.contains(c.$1)).take(80),
      ])
        FilterChipSpec(
          id: tag,
          label: tag,
          on: s.tags.contains(tag),
          count: n,
          explanation: t.fs_only_tag(tag: tag),
          onTap: () => s
            ..tags = s.tags.contains(tag)
                ? ({...s.tags}..remove(tag))
                : {...s.tags, tag}
            ..update(),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final p = PillTheme.of(context);
    final kinds = [
      for (final kind in FileKind.values)
        if ((found.kinds[kind] ?? 0) > 0 || kind == s.kind)
          (kind, found.kinds[kind] ?? 0, _of(kind)),
    ];
    bool isWord(String tag) => !Tags.isCode(tag) && !Tags.isYear(tag);
    final set = FilterSet(
      layout: layout,
      fixedFirstGroup: 'kind',
      onLayoutChanged: s._changed,
      onClearAll: s.clearFilters,
      onOpenSettings: onOpenSettings,
      groups: [
        FilterGroupSpec(
          id: 'kind',
          title: t.fs_group_kind,
          icon: Icons.category_rounded,
          role: MenuRole.view,
          color: dialogColor(context, DialogRole.foundKinds),
          fixedFirstChip: true,
          chips: [
            FilterChipSpec(
              id: 'all',
              label: t.filters_all,
              on: s.kind == null,
              token: false,
              count: kinds.fold<int>(0, (n, k) => n + k.$2),
              onTap: () => s
                ..kind = null
                ..update(),
            ),
            for (final (kind, n, (label, role, icon)) in kinds)
              FilterChipSpec(
                id: kind.name,
                label: label,
                on: s.kind == kind,
                icon: icon,
                color: dialogColor(context, role),
                count: n,
                explanation: t.fs_only(name: label),
                onTap: () => _toggle(kind),
              ),
          ],
        ),
        FilterGroupSpec(
          id: 'codes',
          title: t.fs_group_codes,
          icon: Icons.data_array_rounded,
          role: MenuRole.view,
          color: dialogColor(context, DialogRole.foundCodes),
          chips: _tagChips(found.tags.codes, Tags.isCode),
        ),
        FilterGroupSpec(
          id: 'years',
          title: t.fs_group_years,
          icon: Icons.calendar_month_rounded,
          role: MenuRole.view,
          color: dialogColor(context, DialogRole.foundYears),
          chips: _tagChips(found.tags.years, Tags.isYear),
        ),
        FilterGroupSpec(
          id: 'tags',
          title: t.fs_group_tags,
          icon: Icons.sell_rounded,
          role: MenuRole.view,
          color: dialogColor(context, DialogRole.searchTags),
          chips: [
            FilterChipSpec(
              id: '-',
              label: t.fs_untagged,
              on: s.untagged,
              count: found.tags.untagged,
              explanation: t.fs_only_untagged,
              onTap: () => s
                ..untagged = !s.untagged
                ..update(),
            ),
            ..._tagChips(found.tags.words, isWord),
          ],
        ),
      ].where((g) => g.chips.isNotEmpty).toList(),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!little || layout.open)
            FilterShareBar(
              shares: [
                for (final (kind, n, (label, role, icon)) in kinds)
                  FilterShare(
                    id: kind.name,
                    label: label,
                    count: n,
                    color: dialogColor(context, role),
                    icon: icon,
                  ),
              ],
              chosen: {?s.kind?.name},
              onTap: (id) => _toggle(FileKind.values.byName(id)),
            ),
          Row(
            children: [
              Text(
                '${found.count} / ${found.total}',
                style: TextStyle(color: p.note, fontSize: 14),
              ),
              const SizedBox(width: 6),
              Expanded(child: FilterRow(set: set)),
            ],
          ),
          if (layout.open)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: most),
              child: SingleChildScrollView(child: FilterFoldUnder(set: set)),
            ),
        ],
      ),
    );
  }
}
