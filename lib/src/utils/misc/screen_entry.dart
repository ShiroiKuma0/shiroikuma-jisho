import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tells the Android side which dictionary entry is on the screen, for
/// the `screen_state` method of the automation provider
/// (docs/sister-app-contract-jisho-screen-state.md): 自由作業盤 asks at the
/// moment of a screenshot and keeps the answer with the picture.
///
/// Nothing is pushed to Android. The provider asks through the channel
/// when it is called, and the answer is read from the screen then: the
/// page whose [ScreenEntryMark] sits on the navigator's top route. A
/// search list, the settings, or a dialog or menu over an entry answer
/// nothing, which the provider reports as "no entry on the screen".
class ScreenEntry {
  ScreenEntry._();

  /// The scheme of a link that opens one entry.
  static const String scheme = 'shiroikuma-jisho';

  static const MethodChannel _channel = MethodChannel(
    'shiroikuma.jisho/screen_state',
  );

  static final List<_ScreenEntryMarkState> _marks = [];
  static bool _listening = false;

  static void _add(_ScreenEntryMarkState mark) {
    _marks.add(mark);
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'entry') throw MissingPluginException();
      for (final mark in _marks.reversed) {
        final Map<String, String>? answer = mark._answer();
        if (answer != null) return answer;
      }
      return null;
    });
  }

  /// The link that opens the entry [term] again: a word read [reading]
  /// (kind `word`) or a single kanji (kind `kanji`), looked up in
  /// [language] (a bare code, "ja").
  static String link({
    required String term,
    required String reading,
    required String kind,
    required String language,
  }) {
    String q(String value) => Uri.encodeQueryComponent(value).replaceAll('+', '%20');
    return '$scheme://entry?term=${q(term)}&reading=${q(reading)}'
        '&kind=${q(kind)}&language=${q(language)}';
  }

  /// Whether [data], the data of a VIEW intent, is a link of ours.
  static bool isLink(String? data) =>
      data != null && data.toLowerCase().startsWith('$scheme:');
}

/// Marks a page as showing one dictionary entry; see [ScreenEntry].
class ScreenEntryMark extends StatefulWidget {
  /// Create the mark around the page [child].
  const ScreenEntryMark({
    required this.term,
    required this.reading,
    required this.kind,
    required this.language,
    required this.child,
    this.fromText = '',
    this.fromTitle = '',
    this.fromApp = '',
    super.key,
  });

  /// The headword as the page shows it.
  final String term;

  /// Its reading in kana; may be empty.
  final String reading;

  /// `word` or `kanji`.
  final String kind;

  /// The language of the headword, a bare code ("ja").
  final String language;

  /// The sentence the entry was opened from, when it is known.
  final String fromText;

  /// The title of the book, video or page that sentence stands in.
  final String fromTitle;

  /// The package that sentence was read in.
  final String fromApp;

  /// The page.
  final Widget child;

  @override
  State<ScreenEntryMark> createState() => _ScreenEntryMarkState();
}

class _ScreenEntryMarkState extends State<ScreenEntryMark> {
  @override
  void initState() {
    super.initState();
    ScreenEntry._add(this);
  }

  @override
  void dispose() {
    ScreenEntry._marks.remove(this);
    super.dispose();
  }

  /// The answer of this page, or null when it is not the screen in front.
  Map<String, String>? _answer() {
    if (!mounted || widget.term.isEmpty) return null;
    if (ModalRoute.of(context)?.isCurrent != true) return null;
    return {
      'title': widget.term,
      'reading': widget.reading,
      'entry_kind': widget.kind,
      'language': widget.language,
      'url': ScreenEntry.link(
        term: widget.term,
        reading: widget.reading,
        kind: widget.kind,
        language: widget.language,
      ),
      if (widget.fromText.isNotEmpty) 'from_text': widget.fromText,
      if (widget.fromText.isNotEmpty && widget.fromTitle.isNotEmpty)
        'from_title': widget.fromTitle,
      if (widget.fromText.isNotEmpty && widget.fromApp.isNotEmpty)
        'from_app': widget.fromApp,
    };
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
