import 'package:shiroikumanojisho/src/utils/misc/fold_table.dart';

/// The tags of a file name, without Flutter, so that the rules can be tested
/// by themselves.
///
/// 白い熊 names files `Title (Author) -- [codes] (year) tags.ext`: everything
/// after the last ` -- ` and before the extension is the tag part. The rules
/// are ported from 白い熊 書類管理's `skui/SkTagNames.kt` and are the same in
/// every 白い熊 app: change them there first, never here alone.
///
/// - Tags are separated by spaces; a comma is read as a space. `_` is the
///   sign of a sub-tag: `dogs_ficek` is found by `dogs`.
/// - Brackets without a space between them are one code: `[06][277]` is not
///   `[06]`.
/// - Years: `(2023)`, `(2020~2023)`, `(2020~)`, and the older `(2020-2023)`.
/// - Matching ignores case and the marks above Latin letters, never those of
///   Kana.
abstract final class Tags {
  /// What divides a name from its tags.
  static const String separator = ' -- ';

  static const Map<String, String> _fullWidth = {
    '/': '／',
    r'\': '＼',
    ':': '：',
    '*': '＊',
    '?': '？',
    '"': '＂',
    '<': '＜',
    '>': '＞',
    '|': '｜',
  };
  static final RegExp _control = RegExp(r'[\u0000-\u001F\u007F-\u009F]');
  static final RegExp _forbidden = RegExp(r'[/\\:*?"<>|]');
  static final RegExp _spaces = RegExp(r'\s+');
  static final RegExp _beyondAscii = RegExp(r'[^\u0000-\u007F]');

  static final Map<int, int> _plain = {
    for (var i = 0; i < foldFrom.length; i++)
      foldFrom.codeUnitAt(i): foldTo.codeUnitAt(i),
  };
  static final Map<String, int> _kana = {
    for (var i = 0; i < kanaWhole.length; i++)
      kanaParts.substring(2 * i, 2 * i + 2): kanaWhole.codeUnitAt(i),
  };

  /// One tag is one word: what is inside it is joined by `-`.
  static String clean(String tag) => tag
      .replaceAll(_control, ' ')
      .replaceAllMapped(_forbidden, (m) => _fullWidth[m[0]]!)
      .replaceAll(_spaces, ' ')
      .replaceAll(separator, ' – ')
      .trim()
      .replaceFirst(RegExp(r'^\.+'), '')
      .replaceAll(' ', '-')
      .replaceAll(',', '');

  /// Lower case and without the marks above Latin letters, so that “sumo”
  /// finds “Sumō”.
  static String fold(String text) {
    if (!text.contains(_beyondAscii)) return text.toLowerCase();
    final out = <int>[];
    for (final unit in text.codeUnits) {
      if (unit >= 0x300 && unit <= 0x36F) continue;
      if ((unit == 0x3099 || unit == 0x309A) && out.isNotEmpty) {
        final whole = _kana[String.fromCharCodes([out.last, unit])];
        if (whole != null) {
          out.last = whole;
          continue;
        }
      }
      out.add(_plain[unit] ?? unit);
    }
    return String.fromCharCodes(out).toLowerCase();
  }

  /// Whether [tag] is a code.
  static bool isCode(String tag) => tag.startsWith('[');

  /// Whether [tag] is a year or a span of years.
  static bool isYear(String tag) => Years.ofTag(tag) != null;

  /// The tag itself and what stands before each `_` of it.
  static List<String> heads(String tag) {
    final heads = [tag];
    var end = tag.lastIndexOf('_');
    while (end > 0) {
      heads.add(tag.substring(0, end));
      end = tag.lastIndexOf('_', end - 1);
    }
    return heads;
  }

  /// Whether the tag [folded] is [form], or a sub-tag of it.
  static bool fits(String folded, String form) =>
      folded == form || folded.startsWith('${form}_');
}

/// A year, or a span of years; an open end is the least or greatest number.
class Years {
  /// Create the span.
  const Years(this.from, this.to);

  static const int _open = 1 << 31;
  static final RegExp _span = RegExp(
    r'^(\d{4})?(?:\s*([~\-–〜～])\s*(\d{4})?)?$',
  );

  /// The first year.
  final int from;

  /// The last year.
  final int to;

  /// Whether the two spans share a year.
  bool overlaps(Years other) => from <= other.to && other.from <= to;

  /// A tag of a name: `(2023)`, `(2020~2023)`, `(2020-2023)`, `(2020~)`.
  static Years? ofTag(String tag) =>
      tag.length > 2 && tag.startsWith('(') && tag.endsWith(')')
      ? _of(tag.substring(1, tag.length - 1))
      : null;

  /// A term of a query: as a tag, or bare.
  static Years? ofTerm(String term) => ofTag(term) ?? _of(term);

  static Years? _of(String text) {
    final match = _span.firstMatch(text);
    if (match == null) return null;
    final first = int.tryParse(match[1] ?? '');
    final last = int.tryParse(match[3] ?? '');
    if (first == null && last == null) return null;
    if (match[2] == null) return Years(first!, first);
    final span = Years(first ?? -_open, last ?? _open);
    return span.from <= span.to ? span : null;
  }
}

/// A file name taken apart: what stands before ` -- `, the tags, and the
/// extension.
class TagName {
  /// Create the parts.
  const TagName(this.base, this.tags, this.extension);

  /// Take [name] apart.
  factory TagName.split(String name) {
    final dot = _extensionStart(name);
    final stem = name.substring(0, dot);
    final extension = name.substring(dot);
    final at = stem.lastIndexOf(Tags.separator);
    if (at < 0) return TagName(stem, const [], extension);
    return TagName(stem.substring(0, at), [
      for (final tag
          in stem.substring(at + Tags.separator.length).split(TagQuery.breaks))
        if (tag.isNotEmpty) tag,
    ], extension);
  }

  /// What stands before the tags.
  final String base;

  /// The tags as written.
  final List<String> tags;

  /// The extension with its dot, or nothing.
  final String extension;

  static final RegExp _ending = RegExp(r'^[\p{L}\p{Nd}]{1,8}$', unicode: true);
  static final RegExp _letter = RegExp(r'\p{L}', unicode: true);

  // At the last dot, when what follows is a short run of letters and digits
  // with a letter in it: “v1.2” at the end of a name is none. “.tar.gz” and
  // its kin count as one.
  static int _extensionStart(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return name.length;
    final ending = name.substring(dot + 1);
    if (!_ending.hasMatch(ending) || !_letter.hasMatch(ending)) {
      return name.length;
    }
    final before = name.lastIndexOf('.', dot - 1);
    return before > 0 && name.substring(before, dot).toLowerCase() == '.tar'
        ? before
        : dot;
  }
}

/// A name with what the search needs of it, worked out once and on demand.
class NameFacts {
  /// Wrap [name].
  NameFacts(this.name);

  /// The name.
  final String name;

  /// The whole name, folded.
  late final String folded = Tags.fold(name);

  /// The name taken apart.
  late final TagName parts = TagName.split(name);

  /// What stands before the tags, folded.
  late final String foldedBase = Tags.fold(parts.base);

  /// The tags, folded.
  late final List<String> foldedTags = [
    for (final t in parts.tags) Tags.fold(t),
  ];

  /// The years among the tags.
  late final List<Years> years = [for (final t in parts.tags) ?Years.ofTag(t)];

  /// Whether the name has this tag (folded), or a sub-tag of it.
  bool hasTag(String form) => foldedTags.any((t) => Tags.fits(t, form));
}

/// One tag of the list: the form written into names, and the other words
/// that find it.
class ListedTag {
  /// Create the tag.
  const ListedTag(this.name, [this.also = const [], this.group = '']);

  /// The form written into names.
  final String name;

  /// The other words that find it.
  final List<String> also;

  /// The headline it stands under.
  final String group;
}

/// The tag list, an Org file all 白い熊 apps read:
///
///     * Subjects
///     - 哲学 :: philosophy
///     - 相撲 :: Sumō sumo
abstract final class TagList {
  /// The tags of the file's [text].
  static List<ListedTag> parse(String text) {
    var group = '';
    final out = <String, ListedTag>{};
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('* ') || line.startsWith('** ')) {
        group = line.replaceFirst(RegExp(r'^\*+'), '').trim();
      } else if (line.startsWith('- ') || line.startsWith('+ ')) {
        final item = line.substring(2).trim();
        final at = item.indexOf('::');
        final name = Tags.clean((at < 0 ? item : item.substring(0, at)).trim());
        if (name.isEmpty) continue;
        final also = at < 0
            ? const <String>[]
            : [
                for (final word
                    in item.substring(at + 2).split(RegExp('[ ,、\u3000]')))
                  if (word.trim().isNotEmpty) word.trim(),
              ];
        out.putIfAbsent(name, () => ListedTag(name, also, group));
      }
    }
    return out.values.toList();
  }

  /// Every folded form that means the same as [term]: itself, and its tag's
  /// other words.
  static Set<String> forms(List<ListedTag> list, String term) {
    final folded = Tags.fold(term);
    final forms = {folded};
    for (final tag in list) {
      final all = [Tags.fold(tag.name), for (final a in tag.also) Tags.fold(a)];
      if (all.contains(folded)) forms.addAll(all);
    }
    return forms;
  }
}

class _Choice {
  const _Choice(this.forms, this.years);

  final Set<String> forms;
  final Years? years;
}

class _Term {
  const _Term(this.excludes, this.choices);

  final bool excludes;
  final List<_Choice> choices;
}

/// A search as it is typed. Written like a name: `sumo -- [227] 2019 相撲`.
/// What stands before ` -- ` must be part of the name's part before its
/// ` -- `; what stands after it is matched against the tags only, each term a
/// whole tag or the head of one before `_`:
///
/// - several terms must all fit; `-term` must not; `a|b` is either;
/// - a year (`2019`) finds `(2019)` and every span that holds it;
/// - a word is matched through the tag list: `sumo` finds `相撲`;
/// - ` -- ` with nothing after it finds everything that is tagged.
///
/// Without ` -- ` the whole name is searched; as a regular expression the
/// whole query is one expression over the whole name.
class TagQuery {
  TagQuery._({
    this.expression,
    this.plain,
    this.base = '',
    List<_Term> terms = const [],
    this.error,
  }) : _terms = terms;

  /// Read [query].
  factory TagQuery.parse(
    String query, {
    required bool regex,
    required List<ListedTag> list,
  }) {
    if (regex) {
      try {
        return TagQuery._(expression: RegExp(query, caseSensitive: false));
      } on FormatException catch (e) {
        return TagQuery._(error: e.message);
      }
    }
    final divide = divider(query);
    if (divide == null) return TagQuery._(plain: Tags.fold(query));
    final terms = <_Term>[];
    for (final word in query.substring(divide.end).split(breaks)) {
      if (word.isEmpty || word == '-') continue;
      final excludes = word.startsWith('-');
      final choices = [
        for (final c in (excludes ? word.substring(1) : word).split('|'))
          if (c.isNotEmpty) _choice(c, list),
      ];
      if (choices.isNotEmpty) terms.add(_Term(excludes, choices));
    }
    return TagQuery._(
      base: Tags.fold(query.substring(0, divide.start).trim()),
      terms: terms,
    );
  }

  /// The sign ` -- ` as a query has it, also at its ends.
  static final RegExp _divide = RegExp(r'(?:^|[ \t\r\n])--(?:[ \t\r\n]|$)');

  /// What separates two tags.
  static final RegExp breaks = RegExp('[\\s,、\u3000]+');

  /// Where the last ` -- ` of [query] stands, with the blanks beside it.
  static Match? divider(String query) => _divide.allMatches(query).lastOrNull;

  /// The regular expression, when the query is one.
  final RegExp? expression;

  /// What is looked for in the whole name, when the query has no ` -- `.
  final String? plain;

  /// What is looked for before the tags.
  final String base;

  /// Why nothing can be found: an expression that cannot be read.
  final String? error;

  final List<_Term> _terms;

  static _Choice _choice(String text, List<ListedTag> list) {
    // A code is a whole tag, and nothing else.
    if (Tags.isCode(text)) return _Choice({Tags.fold(text)}, null);
    final years = Years.ofTerm(text);
    // A bare number may also be a word tag; a year in parentheses is a year.
    return _Choice(
      years != null && text.startsWith('(')
          ? const {}
          : TagList.forms(list, text),
      years,
    );
  }

  /// Whether the query finds [facts].
  bool matches(NameFacts facts) {
    if (error != null) return false;
    if (expression != null) return expression!.hasMatch(facts.name);
    if (plain != null) return facts.folded.contains(plain!);
    if (!facts.name.contains(Tags.separator) || facts.parts.tags.isEmpty) {
      return false;
    }
    if (base.isNotEmpty && !facts.foldedBase.contains(base)) return false;
    return _terms.every(
      (term) => term.choices.any((c) => _fits(facts, c)) != term.excludes,
    );
  }

  static bool _fits(NameFacts facts, _Choice choice) =>
      choice.forms.any(facts.hasTag) ||
      (choice.years != null &&
          facts.years.any((y) => y.overlaps(choice.years!)));
}

/// Counts of the tags of many names; each word counts once for a name.
class TagCounts {
  /// How many names carry each code.
  final Map<String, int> codes = {};

  /// How many names carry each year.
  final Map<String, int> years = {};

  /// How many names carry each word, a sub-tag also counted for its head.
  final Map<String, int> words = {};

  /// How many names have no tags.
  int untagged = 0;

  /// Count the tags of one name.
  void add(TagName parts) {
    if (parts.tags.isEmpty) {
      untagged++;
      return;
    }
    final here = <String>{};
    for (final tag in parts.tags.toSet()) {
      if (Tags.isCode(tag)) {
        _count(codes, tag);
      } else if (Tags.isYear(tag)) {
        _count(years, tag);
      } else {
        here.addAll(Tags.heads(tag));
      }
    }
    for (final word in here) {
      _count(words, word);
    }
  }

  static void _count(Map<String, int> counts, String tag) =>
      counts[tag] = (counts[tag] ?? 0) + 1;

  /// The most used first; of equally used ones the earlier in the alphabet.
  static List<(String, int)> sorted(Map<String, int> counts) =>
      [for (final e in counts.entries) (e.key, e.value)]..sort((a, b) {
        final by = b.$2.compareTo(a.$2);
        return by != 0 ? by : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
      });
}
