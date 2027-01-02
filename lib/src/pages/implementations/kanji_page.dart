import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar_community/isar.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';

/// Everything about one kanji: its readings, meanings and stats from the
/// kanji dictionaries (KANJIDIC), its frequency rank, and the most common
/// words that begin with it. Opened by tapping a kanji in a headword, in
/// a result's kanji breakdown or in the kanji finder.
///
/// It is a screen of the look-up chain (see [ScreenTrail]): a word looked
/// up from here opens on top of it, so back returns here.
class KanjiPage extends ConsumerWidget {
  /// Create the page for [character].
  const KanjiPage({required this.character, super.key});

  /// The kanji shown.
  final String character;

  /// Open the page for [character] over the current screen.
  static Future<void> open(BuildContext context, {required String character}) {
    Route<void> create() => TrailMaterialRoute<void>(
      reopen: create,
      builder: (_) => KanjiPage(character: character),
    );
    return ScreenTrail.push<void>(Navigator.of(context), create);
  }

  /// The reading a kanji is named by: its first on'yomi, else its first
  /// kun'yomi without the marks of okurigana and affixes (た.べる, -ど).
  static String mainReading(DictionaryKanji kanji) {
    final String first =
        kanji.onyomi.firstOrNull ?? kanji.kunyomi.firstOrNull ?? '';
    return first.replaceAll(RegExp(r'[.\-‐－・]'), '').trim();
  }

  /// Whether a visible kanji dictionary has [character].
  static bool has(AppModel appModel, String character) {
    final Map<int, Dictionary> dictionaries = {
      for (final d in appModel.dictionaries) d.id: d,
    };
    return appModel.database.dictionaryKanjis
        .where()
        .characterEqualTo(character)
        .findAllSync()
        .any(
          (k) =>
              dictionaries[k.dictionaryId] != null &&
              !dictionaries[k.dictionaryId]!.isHidden(
                appModel.dictionaryLanguage,
              ),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppModel appModel = ref.watch(appProvider);
    final Isar db = appModel.database;
    final Color color = Color(appModel.dictionaryFontColor);
    final Color muted = color.withValues(alpha: 0.65);
    final double size = appModel.dictionaryFontSize;

    final Map<int, Dictionary> dictionaries = {
      for (final d in appModel.dictionaries) d.id: d,
    };
    bool visible(int id) =>
        dictionaries[id] != null &&
        !dictionaries[id]!.isHidden(appModel.dictionaryLanguage);

    final kanji =
        db.dictionaryKanjis
            .where()
            .characterEqualTo(character)
            .findAllSync()
            .where((k) => visible(k.dictionaryId))
            .toList()
          ..sort(
            (a, b) => dictionaries[a.dictionaryId]!.order.compareTo(
              dictionaries[b.dictionaryId]!.order,
            ),
          );
    final DictionaryKanji? main = kanji.firstOrNull;

    final frequencies = db.dictionaryFrequencys
        .where()
        .termEqualTo(character)
        .findAllSync()
        .where((f) => f.reading.isEmpty && visible(f.dictionaryId))
        .toList();

    final words = _commonWords(
      db,
      visible,
      (id) => dictionaries[id]?.order ?? 1 << 30,
    );

    // A look-up opens on top of this page.
    void onSearch(String term) => appModel.openRecursiveDictionarySearch(
      searchTerm: term,
      killOnPop: false,
    );

    TextStyle text(double scale, {Color? c, FontWeight? weight}) => TextStyle(
      fontSize: size * scale,
      color: c ?? color,
      fontWeight: weight,
    );

    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label  ',
              style: text(0.7, c: muted),
            ),
            TextSpan(text: value, style: text(0.9)),
          ],
        ),
      ),
    );

    final stats = <String>[
      if (main?.stat('strokes') != null) '${main!.stat('strokes')} strokes',
      if (main?.stat('grade') != null) 'grade ${main!.stat('grade')}',
      if (main?.stat('jlpt') != null) 'JLPT N${main!.stat('jlpt')}',
      if (main?.stat('freq') != null) 'newspaper #${main!.stat('freq')}',
      for (final f in frequencies)
        '${dictionaries[f.dictionaryId]?.name ?? ''} #${f.displayValue}',
      if (main?.stat('skip') != null) 'SKIP ${main!.stat('skip')}',
    ];

    return ScreenEntryMark(
      term: character,
      reading: main == null ? '' : mainReading(main),
      kind: 'kanji',
      language: appModel.dictionaryLanguage.languageCode,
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
        title: Text(character),
        actions: [
          IconButton(
            tooltip: t.search,
            icon: const Icon(Icons.search),
            onPressed: () => onSearch(character),
          ),
          IconButton(
            tooltip: t.trail_close,
            icon: const Icon(Icons.close),
            onPressed: () => appModel.closeLookupChain(context),
          ),
        ],
      ),
      // Pinch to resize, as on the result list; the size is shared.
      body: DictionaryText(child: DictionaryFontPinch(
        builder: (context, pinching) => ListView(
          physics: pinching ? const NeverScrollableScrollPhysics() : null,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  character,
                  style: TextStyle(
                    fontSize: size * 4,
                    height: 1.1,
                    color: color,
                    // Minchō, unless a heading font is set.
                    fontWeight: FontWeight.bold,
                    fontFamily: appModel.dictionaryHeadingFontFamily.isEmpty
                        ? 'NotoSerifJP'
                        : appModel.dictionaryHeadingFontFamily,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (main == null)
                        _KanjiDataMissing(color: color)
                      else ...[
                        if (main.meanings.isNotEmpty)
                          Text(
                            main.meanings.join('; '),
                            style: text(1, weight: FontWeight.w600),
                          ),
                        const SizedBox(height: 4),
                        if (main.onyomi.isNotEmpty)
                          line('音', main.onyomi.join('、')),
                        if (main.kunyomi.isNotEmpty)
                          line('訓', main.kunyomi.join('、')),
                      ],
                      if (stats.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            stats.join(' · '),
                            style: text(0.65, c: muted),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _StrokeOrderSection(
                character: character,
                color: color,
                size: size * 6,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (label, pattern) in [
                    (t.kanji_page_words_begin(kanji: character), '$character*'),
                    (t.kanji_page_words_end(kanji: character), '*$character'),
                    (
                      t.kanji_page_words_contain(kanji: character),
                      '*$character*',
                    ),
                  ])
                    IconPill(
                      label: label,
                      icon: Icons.search,
                      role: MenuRole.view,
                      opens: true,
                      onTap: () => onSearch(pattern),
                    ),
                ],
              ),
            ),
            if (words.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Text(
                  t.kanji_page_words(kanji: character),
                  style: text(0.7, c: muted),
                ),
              ),
              for (final (term, reading, gloss) in words)
                InkWell(
                  onTap: () => onSearch(term),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: term, style: text(1)),
                          if (reading.isNotEmpty && reading != term)
                            TextSpan(
                              text: '  $reading',
                              style: text(0.75, c: muted),
                            ),
                          if (gloss.isNotEmpty)
                            TextSpan(text: '  $gloss', style: text(0.75)),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
          ],
        ),
      )),
    ),
    );
  }

  /// Up to 40 words beginning with the kanji, most frequent first, each
  /// with a meaning: the first English gloss of the first of its entries
  /// — in the order of the dictionaries — that the gloss index knows, or
  /// else the beginning of its first definition.
  List<(String, String, String)> _commonWords(
    Isar db,
    bool Function(int) visible,
    int Function(int) order,
  ) {
    final entries =
        db.dictionaryEntrys
            .where()
            .termStartsWith(character)
            .limit(600)
            .findAllSync()
            .where((e) => e.term != character && visible(e.dictionaryId))
            .toList()
          ..sort(
            (a, b) => order(a.dictionaryId).compareTo(order(b.dictionaryId)),
          );
    if (entries.isEmpty) return const [];

    final Map<String, List<DictionaryEntry>> byWord = {};
    for (final e in entries) {
      byWord.putIfAbsent('${e.term}\u0001${e.reading}', () => []).add(e);
    }

    final terms = entries.map((e) => e.term).toSet().toList();
    final Map<String, double> rank = {};
    for (final f
        in db.dictionaryFrequencys
            .where()
            .anyOf<String, String>(terms, (q, term) => q.termEqualTo(term))
            .findAllSync()) {
      if (!visible(f.dictionaryId)) continue;
      for (final entry in byWord.entries) {
        final e = entry.value.first;
        if (e.term == f.term && (f.reading.isEmpty || f.reading == e.reading)) {
          final previous = rank[entry.key];
          if (previous == null || f.value < previous) rank[entry.key] = f.value;
        }
      }
    }

    final keys = byWord.keys.toList()
      ..sort(
        (a, b) =>
            (rank[a] ?? double.infinity).compareTo(rank[b] ?? double.infinity),
      );

    String indexed(DictionaryEntry e) {
      final row = db.dictionaryGloss
          .where()
          .entryIdEqualTo(e.id!)
          .findFirstSync();
      if (row == null || row.glosses.isEmpty) return '';
      final g = row.glosses.first;
      return g.substring(g.indexOf('\t') + 1);
    }

    String defined(DictionaryEntry e) {
      try {
        return DictionaryGloss.firstText(
          DefinitionCodec.decodeSync(e.compressedDefinitions),
        );
      } on FormatException {
        return '';
      }
    }

    final out = <(String, String, String)>[];
    for (final key in keys.take(40)) {
      final sameWord = byWord[key]!;
      var gloss = '';
      for (final e in sameWord) {
        gloss = indexed(e);
        if (gloss.isNotEmpty) break;
      }
      for (final e in sameWord) {
        if (gloss.isNotEmpty) break;
        gloss = defined(e);
      }
      out.add((sameWord.first.term, sameWord.first.reading, gloss));
    }
    return out;
  }
}

/// The kanji of a headword with each one's first meaning — 犬 dog ·
/// 小 small · 屋 roof — each opening its [KanjiPage].
class KanjiBreakdown extends ConsumerWidget {
  /// Create the breakdown of [term].
  const KanjiBreakdown({required this.term, super.key});

  /// The headword.
  final String term;

  /// Whether [c] is a CJK ideograph.
  static bool isKanji(String c) {
    final int code = c.runes.first;
    return (code >= 0x4E00 && code <= 0x9FFF) ||
        (code >= 0x3400 && code <= 0x4DBF) ||
        (code >= 0xF900 && code <= 0xFAFF) ||
        code == 0x3005;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppModel appModel = ref.watch(appProvider);
    final characters = <String>[];
    for (final c in term.characters) {
      if (isKanji(c) && c != '々' && !characters.contains(c)) characters.add(c);
    }
    if (characters.isEmpty) return const SizedBox.shrink();

    final Color color = Color(appModel.dictionaryFontColor);
    final double size = appModel.dictionaryFontSize * 0.7;
    final rows = appModel.database.dictionaryKanjis;

    final spans = <Widget>[];
    for (final c in characters) {
      final k = rows.where().characterEqualTo(c).findFirstSync();
      final meaning = k?.meanings.firstOrNull ?? '';
      spans.add(
        InkWell(
          onTap: () => KanjiPage.open(context, character: c),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: c,
                  style: TextStyle(fontSize: size * 1.15, color: color),
                ),
                if (meaning.isNotEmpty)
                  TextSpan(
                    text: ' $meaning',
                    style: TextStyle(
                      fontSize: size,
                      color: color.withValues(alpha: 0.65),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(spacing: 12, runSpacing: 0, children: spans),
    );
  }
}

/// The stroke order of a kanji, or a button to download the KanjiVG data
/// when it is not there yet.
class _StrokeOrderSection extends StatefulWidget {
  const _StrokeOrderSection({
    required this.character,
    required this.color,
    required this.size,
  });

  final String character;
  final Color color;

  /// Size of the animated drawing; follows the text size, so a pinch
  /// resizes it too.
  final double size;

  @override
  State<_StrokeOrderSection> createState() => _StrokeOrderSectionState();
}

class _StrokeOrderSectionState extends State<_StrokeOrderSection> {
  final ValueNotifier<String> _progress = ValueNotifier('');
  bool _downloading = false;
  String? _error;
  late Future<(bool, List<String>?)> _load = _read();

  Future<(bool, List<String>?)> _read() async => (
    await KanjiStrokes.isInstalled(),
    await KanjiStrokes.strokesFor(widget.character),
  );

  Future<void> _download() async {
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      await KanjiStrokes.download(_progress);
    } catch (e) {
      _error = '$e';
    }
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _load = _read();
    });
  }

  @override
  Widget build(BuildContext context) {
    final muted = widget.color.withValues(alpha: 0.65);
    return FutureBuilder<(bool, List<String>?)>(
      future: _load,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null) return const SizedBox.shrink();
        final (installed, strokes) = data;

        if (_downloading) {
          return ValueListenableBuilder<String>(
            valueListenable: _progress,
            builder: (_, value, __) =>
                Text(value, style: TextStyle(color: muted)),
          );
        }
        if (!installed) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.download),
                label: Text(t.kanji_stroke_order_download),
                onPressed: _download,
              ),
              if (_error != null)
                Text(_error!, style: TextStyle(color: muted, fontSize: 12)),
            ],
          );
        }
        if (strokes == null || strokes.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            KanjiStrokeOrder(
              strokes: strokes,
              color: widget.color,
              size: widget.size,
            ),
            const SizedBox(height: 2),
            Text(
              KanjiStrokes.attribution,
              style: TextStyle(color: muted, fontSize: 9),
            ),
          ],
        );
      },
    );
  }
}

/// Shown when no kanji dictionary has kanji data: either none is
/// installed, or KANJIDIC was imported before its kanji data was kept.
/// Offers to fetch KANJIDIC again, in place of the old copy.
class _KanjiDataMissing extends ConsumerStatefulWidget {
  const _KanjiDataMissing({required this.color});

  final Color color;

  @override
  ConsumerState<_KanjiDataMissing> createState() => _KanjiDataMissingState();
}

class _KanjiDataMissingState extends ConsumerState<_KanjiDataMissing> {
  Future<void> _update(CatalogDictionary entry, Dictionary? old) async {
    final appModel = ref.read(appProvider);
    final progress = ValueNotifier<String>(t.import_start);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => DictionaryDialogImportPage(
        progressNotifier: progress,
        countNotifier: ValueNotifier<int?>(null),
        totalNotifier: ValueNotifier<int?>(null),
      ),
    );
    if (old != null) {
      progress.value = t.delete_dictionary_data;
      await appModel.deleteDictionary(old);
    }
    await appModel.downloadAndImportCatalogDictionary(
      entry: entry,
      progressNotifier: progress,
      onImportSuccess: () {},
    );
    if (!mounted) return;
    Navigator.pop(context);
    // Rebuild the page around the new data.
    appModel.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final appModel = ref.watch(appProvider);
    final muted = widget.color.withValues(alpha: 0.65);
    final entry = japaneseDictionaryCatalog.firstWhere(
      (e) => e.titlePrefix == 'KANJIDIC',
    );
    final Dictionary? installed = appModel.dictionaries
        .where((d) => entry.matches(d.name))
        .firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          installed == null
              ? t.kanji_page_no_data
              : t.kanji_page_outdated(name: installed.name),
          style: TextStyle(
            color: muted,
            fontSize: appModel.dictionaryFontSize * 0.7,
          ),
        ),
        TextButton.icon(
          icon: const Icon(Icons.download),
          label: Text(
            installed == null
                ? t.kanji_page_download_kanjidic
                : t.kanji_page_update_kanjidic,
          ),
          onPressed: () => _update(entry, installed),
        ),
      ],
    );
  }
}
