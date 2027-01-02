import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:shiroikumanojisho/src/utils/misc/tag_names.dart';

/// What the file dialog lists and how it searches, without its looks.

/// The order of the list.
enum FileOrder {
  /// By name.
  name,

  /// Newest first.
  date,

  /// Largest first.
  size,

  /// By what the name ends in.
  kind,
}

/// The kinds of file, which choose an icon and narrow a search. The names
/// are stored with the pins of the filters: never rename them.
enum FileKind {
  /// Directories.
  directories({}),

  /// Pictures.
  pictures({
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'avif', //
    'svg', 'tif', 'tiff',
  }),

  /// Videos.
  videos({
    'mp4', 'mkv', 'webm', 'mov', 'avi', '3gp', 'm4v', 'flv', 'wmv', 'mpg', //
    'mpeg', 'ts', 'm2ts', 'ogv', 'vob',
  }),

  /// Sound.
  audio({
    'mp3', 'flac', 'ogg', 'opus', 'm4a', 'm4b', 'wav', 'aac', 'wma', 'oga', //
  }),

  /// Documents.
  documents({
    'pdf', 'epub', 'mobi', 'azw', 'azw3', 'djvu', 'fb2', 'cbz', 'doc', //
    'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp', 'rtf', 'txt',
    'md', 'org', 'json', 'xml', 'html', 'htm', 'csv', 'tsv', 'yaml', 'yml',
    'ini', 'conf', 'srt', 'ass', 'ssa', 'vtt',
  }),

  /// Archives.
  archives({'zip', '7z', 'rar', 'tar', 'gz', 'xz', 'bz2', 'zst'}),

  /// Packages.
  apps({'apk', 'apks', 'xapk'}),

  /// All else.
  other({});

  const FileKind(this.endings);

  /// What the names of this kind end in.
  final Set<String> endings;

  static final Map<String, FileKind> _byEnding = {
    for (final k in values)
      for (final e in k.endings) e: k,
  };

  /// The kind of a file by its [name].
  static FileKind of(String name, {required bool directory}) =>
      directory ? directories : _byEnding[endingOf(name)] ?? other;
}

/// What a name ends in, in small letters and without the dot.
String endingOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// A size in the unit that keeps it short: “1.15 MB”.
String shortSize(int bytes) {
  if (bytes < 1024) return '${bytes < 0 ? 0 : bytes} B';
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < 3) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(2)} ${const ['KB', 'MB', 'GB', 'TB'][unit]}';
}

/// An entry of the list; [path] leads to it from the open directory, where a
/// search may have found it further down.
class FileEntry {
  /// Create an entry whose facts are known.
  FileEntry(
    this.name, {
    required this.directory,
    String? path,
    int? size,
    DateTime? changed,
    String? full,
  }) : path = path ?? name,
       _full = full,
       _size = size,
       _changed = changed;

  /// The name.
  final String name;

  /// Whether it is a directory.
  final bool directory;

  /// The way to it from the open directory.
  final String path;

  // A search may find a hundred thousand names: the disk is asked for size
  // and time only when they are needed.
  final String? _full;
  int? _size;
  DateTime? _changed;

  void _ask() {
    if (_changed != null) return;
    final stat = FileStat.statSync(_full!);
    _size = directory ? 0 : stat.size;
    _changed = stat.modified;
  }

  /// The size in bytes; 0 for a directory.
  int get size {
    _ask();
    return _size ?? 0;
  }

  /// When it was changed last.
  DateTime get changed {
    _ask();
    return _changed!;
  }

  /// The name as the order by name reads it.
  late final String sortName = Tags.fold(name);

  /// Whether the name begins with neither a letter nor a digit.
  late final bool startsWithSign = !_letter.hasMatch(name);

  static final RegExp _letter = RegExp(r'^[\p{L}\p{Nd}]', unicode: true);
}

/// What lies in [dir]; null where it cannot be read. Read in an isolate: a
/// camera directory holds thousands of files.
Future<List<FileEntry>?> listDirectory(String dir) => Isolate.run(() {
  try {
    final out = <FileEntry>[];
    for (final entity in Directory(dir).listSync()) {
      final stat = entity.statSync();
      final directory = stat.type == FileSystemEntityType.directory;
      out.add(
        FileEntry(
          path.basename(entity.path),
          directory: directory,
          size: directory ? 0 : stat.size,
          changed: stat.modified,
        ),
      );
    }
    return out;
  } on FileSystemException {
    return null;
  }
});

/// [all] in [order], the directories always first; what is [suggested] comes
/// before the other files.
List<FileEntry> sortedEntries(
  Iterable<FileEntry> all,
  FileOrder order, {
  bool Function(FileEntry entry)? suggested,
}) {
  final first = suggested == null
      ? const <FileEntry>{}
      : {
          for (final e in all)
            if (!e.directory && suggested(e)) e,
        };
  int byName(FileEntry a, FileEntry b) {
    // Names that begin with a sign, such as 〇, stand before the letters.
    final signs = (b.startsWithSign ? 1 : 0) - (a.startsWithSign ? 1 : 0);
    if (signs != 0) return signs;
    final by = a.sortName.compareTo(b.sortName);
    return by != 0 ? by : a.name.compareTo(b.name);
  }

  int within(FileEntry a, FileEntry b) => switch (order) {
    FileOrder.name => 0,
    FileOrder.date => b.changed.compareTo(a.changed),
    FileOrder.size => b.size.compareTo(a.size),
    FileOrder.kind => (a.directory ? '' : endingOf(a.name)).compareTo(
      b.directory ? '' : endingOf(b.name),
    ),
  };

  return all.toList()..sort((a, b) {
    if (a.directory != b.directory) return a.directory ? -1 : 1;
    final ahead = first.contains(a);
    if (ahead != first.contains(b)) return ahead ? -1 : 1;
    final by = within(a, b);
    return by != 0 ? by : byName(a, b);
  });
}

/// The directories used last with [dir] put in front: a few more than are
/// shown, since some may be gone by then.
List<String> usedDirectories(List<String> before, String dir) =>
    [dir, ...before.where((d) => d != dir)].take(12).toList();

/// A path as it was typed or pasted, made plain; null where it is none.
/// `/sdcard` is the phone's own storage, [primary].
String? typedPath(String text, String primary) {
  var at = text.trim();
  if (at.startsWith('file://')) at = at.substring(7);
  if (!at.startsWith('/')) return null;
  at = path.normalize(at);
  for (final own in const ['/sdcard', '/storage/self/primary']) {
    if (at == own || at.startsWith('$own/')) {
      return primary + at.substring(own.length);
    }
  }
  return at;
}

/// What is looked for: the text, how it is read, and the filters that are on.
@immutable
class SearchSpec {
  /// Create the search.
  const SearchSpec(
    this.text, {
    this.regex = false,
    this.kind,
    this.tags = const {},
    this.untagged = false,
  });

  /// The text.
  final String text;

  /// Whether the text is a regular expression.
  final bool regex;

  /// The one kind that is shown.
  final FileKind? kind;

  /// The tags every shown name carries.
  final Set<String> tags;

  /// Whether only names without tags are shown.
  final bool untagged;

  @override
  bool operator ==(Object other) =>
      other is SearchSpec &&
      other.text == text &&
      other.regex == regex &&
      other.kind == kind &&
      other.untagged == untagged &&
      setEquals(other.tags, tags);

  @override
  int get hashCode =>
      Object.hash(text, regex, kind, untagged, Object.hashAllUnordered(tags));
}

/// Tags with the number of names that carry them, the most used first.
class CountedTags {
  /// Take over [counts] as they stand.
  CountedTags(TagCounts counts)
    : codes = TagCounts.sorted(counts.codes),
      years = TagCounts.sorted(counts.years),
      words = TagCounts.sorted(counts.words),
      untagged = counts.untagged;

  /// Nothing counted.
  CountedTags.none() : this(TagCounts());

  /// The codes.
  final List<(String, int)> codes;

  /// The years.
  final List<(String, int)> years;

  /// The words.
  final List<(String, int)> words;

  /// The names without tags.
  final int untagged;

  /// The number for every tag.
  late final Map<String, int> all = {
    for (final (tag, n) in [...words, ...codes, ...years]) tag: n,
  };
}

/// What a search found so far.
class SearchFound {
  /// Create the result.
  const SearchFound({
    required this.groups,
    required this.count,
    required this.total,
    required this.done,
    required this.kinds,
    required this.tags,
    this.error,
  });

  /// By directory below the searched one (“” for that one itself).
  final List<(String, List<FileEntry>)> groups;

  /// How many names were found, of how many looked at.
  final int count;

  /// How many names were looked at.
  final int total;

  /// Whether every name was looked at.
  final bool done;

  /// Counted before the kind narrows: the shares of the kinds.
  final Map<FileKind, int> kinds;

  /// The tags of what was found.
  final CountedTags tags;

  /// Why nothing can be found.
  final String? error;
}

class _Name {
  _Name(this.dir, this.name, this.directory);

  final String dir;
  final String name;
  final bool directory;
  FileEntry? entry;

  String get path => dir.isEmpty ? name : '$dir/$name';
}

/// One search under an open directory: the tree is walked once, in an
/// isolate, and its names kept in memory; every key and every filter narrows
/// that list. It tells its listeners when something new was found.
class FileSearch extends ChangeNotifier {
  /// Begin to walk the tree under [root].
  FileSearch(this.root, {required this.hidden}) {
    unawaited(_start());
  }

  /// The directory that is searched with all below it.
  final String root;

  /// Whether hidden files are found.
  final bool hidden;

  final List<_Name> _names = [];
  final TagCounts _counts = TagCounts();
  final ReceivePort _port = ReceivePort();
  Isolate? _isolate;
  bool _walked = false;
  bool _gone = false;
  int _run = 0;

  /// What was found; null while nothing is looked for.
  SearchFound? found;

  /// The tags of every name that was looked at.
  CountedTags all = CountedTags.none();

  Future<void> _start() async {
    _port.listen((message) {
      if (_gone) return;
      if (message is! List) {
        _walked = true;
        _port.close();
      } else {
        for (final (dir, name, directory)
            in message.cast<(String, String, bool)>()) {
          _names.add(_Name(dir, name, directory));
          if (name.contains(Tags.separator)) _counts.add(TagName.split(name));
        }
      }
      all = CountedTags(_counts);
      notifyListeners();
    });
    final isolate = await Isolate.spawn(_walk, (_port.sendPort, root, hidden));
    if (_gone) {
      isolate.kill(priority: Isolate.immediate);
    } else {
      _isolate = isolate;
    }
  }

  /// From the open directory outwards, so that what lies near is found first.
  /// A link is not followed: it may lead round in a ring.
  static void _walk((SendPort, String, bool) job) {
    final (port, root, hidden) = job;
    var open = [''];
    var batch = <(String, String, bool)>[];
    final since = Stopwatch()..start();
    while (open.isNotEmpty) {
      final next = <String>[];
      for (final dir in open) {
        final List<FileSystemEntity> here;
        try {
          here = Directory(
            dir.isEmpty ? root : '$root/$dir',
          ).listSync(followLinks: false);
        } on FileSystemException {
          continue;
        }
        for (final entity in here) {
          final name = path.basename(entity.path);
          if (!hidden && name.startsWith('.')) continue;
          final directory =
              entity is Directory ||
              entity is Link && FileSystemEntity.isDirectorySync(entity.path);
          batch.add((dir, name, directory));
          if (entity is Directory) next.add(dir.isEmpty ? name : '$dir/$name');
        }
        if (since.elapsedMilliseconds > 150) {
          port.send(batch);
          batch = [];
          since.reset();
        }
      }
      open = next;
    }
    port.send(batch);
    port.send(null);
  }

  /// Look for [spec], and go on as long as the walk brings names.
  Future<void> look(
    SearchSpec? spec,
    List<ListedTag> list,
    FileOrder order,
  ) async {
    final run = ++_run;
    if (spec == null) {
      found = null;
      return;
    }
    final query = TagQuery.parse(spec.text, regex: spec.regex, list: list);
    final tags = [for (final tag in spec.tags) Tags.fold(tag)];
    final groups = <String, List<FileEntry>>{};
    final kinds = <FileKind, int>{};
    final counts = TagCounts();
    var seen = 0;
    var count = 0;
    final slice = Stopwatch()..start();
    while (true) {
      // The end is asked for first: names that come later are seen next time.
      final end = _walked;
      final upTo = _names.length;
      for (; seen < upTo; seen++) {
        // A frame is never held up for long by a hundred thousand names.
        if (seen & 0x3F == 0 && slice.elapsedMilliseconds > 8) {
          await Future<void>.delayed(Duration.zero);
          if (_gone || run != _run) return;
          slice.reset();
        }
        final n = _names[seen];
        final facts = NameFacts(n.name);
        if (!query.matches(facts) ||
            spec.untagged && facts.parts.tags.isNotEmpty ||
            !tags.every(facts.hasTag)) {
          continue;
        }
        final kind = FileKind.of(n.name, directory: n.directory);
        kinds[kind] = (kinds[kind] ?? 0) + 1;
        if (spec.kind != null && spec.kind != kind) continue;
        final entry = n.entry ??= FileEntry(
          n.name,
          directory: n.directory,
          path: n.path,
          full: '$root/${n.path}',
        );
        if (order == FileOrder.date || order == FileOrder.size) entry._ask();
        (groups[n.dir] ??= []).add(entry);
        count++;
        counts.add(facts.parts);
      }
      final dirs = groups.keys.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      found = SearchFound(
        groups: [for (final d in dirs) (d, sortedEntries(groups[d]!, order))],
        count: count,
        total: seen,
        done: end,
        kinds: Map.of(kinds),
        tags: CountedTags(counts),
        error: query.error,
      );
      notifyListeners();
      if (end) return;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (_gone || run != _run) return;
    }
  }

  @override
  void dispose() {
    _gone = true;
    _isolate?.kill(priority: Isolate.immediate);
    _port.close();
    super.dispose();
  }
}

/// One tag that is offered: how it is written, another word for it, and how
/// many names carry it.
typedef TagOffer = ({String tag, String also, int count});

/// The text of a search as the pills, the suggestions and the panel of the
/// tags change it.
abstract final class SearchText {
  static String _before(String text) {
    final at = TagQuery.divider(text);
    return (at == null ? text : text.substring(0, at.start)).trim();
  }

  static List<String> _terms(String text) {
    final at = TagQuery.divider(text);
    if (at == null) return const [];
    return [
      for (final term in text.substring(at.end).split(TagQuery.breaks))
        if (term.isNotEmpty) term,
    ];
  }

  static String _build(String base, List<String> terms) =>
      '${base.isEmpty ? '-- ' : '$base -- '}${terms.map((t) => '$t ').join()}';

  /// Where the tag part begins, its ` -- ` included; -1 without one.
  static int tagsFrom(String text) => TagQuery.divider(text)?.start ?? -1;

  /// The text with a ` -- ` in it, ready for a tag to be typed.
  static String toTags(String text) =>
      tagsFrom(text) >= 0 ? text : _build(text.trim(), const []);

  /// The text without its tag part.
  static String toName(String text) => _before(text);

  /// The word being typed at the end of the tag part; null outside of it.
  static String? word(String text) {
    final at = TagQuery.divider(text);
    if (at == null) return null;
    final last = text.substring(at.end).split(TagQuery.breaks).last;
    final word = last.substring(last.lastIndexOf('|') + 1);
    return word.startsWith('-') ? word.substring(1) : word;
  }

  /// The word being typed replaced by the whole [tag].
  static String completed(String text, String tag) {
    final before = text.substring(0, text.length - (word(text)?.length ?? 0));
    return '$before${before.endsWith('--') ? ' ' : ''}$tag ';
  }

  static bool _means(String term, String tag, List<ListedTag> list) {
    final folded = Tags.fold(term);
    return folded == Tags.fold(tag) ||
        !Tags.isCode(tag) && TagList.forms(list, tag).contains(folded);
  }

  /// Whether the search asks for [tag], also by another word of the list.
  static bool has(String text, String tag, List<ListedTag> list) =>
      _terms(text).any(
        (term) =>
            !term.startsWith('-') &&
            term.split('|').any((t) => _means(t, tag, list)),
      );

  /// [tag] added to the search, or taken out of it.
  static String toggled(String text, String tag, List<ListedTag> list) {
    final had = has(text, tag, list);
    final rest = <String>[];
    for (final term in _terms(text)) {
      final out = term.startsWith('-');
      final left = (out ? term.substring(1) : term)
          .split('|')
          .where((t) => t.isNotEmpty && !_means(t, tag, list))
          .join('|');
      if (left.isNotEmpty) rest.add(out ? '-$left' : left);
    }
    return _build(_before(text), had ? rest : [...rest, tag]);
  }

  static TagOffer _offer(String tag, int count, List<ListedTag> list) => (
    tag: tag,
    also: list.where((t) => t.name == tag).firstOrNull?.also.firstOrNull ?? '',
    count: count,
  );

  /// The tags that begin with the word being typed, the most used first;
  /// with nothing typed the most used ones.
  static List<TagOffer> offers(
    String text,
    CountedTags all,
    List<ListedTag> list,
  ) {
    final typed = word(text);
    if (typed == null) return const [];
    final folded = Tags.fold(typed);
    final byName = {for (final tag in list) tag.name: tag};
    bool begins(String name) {
      final n = Tags.fold(name);
      return n.startsWith(folded) ||
          n.replaceFirst(RegExp(r'^[\[(]+'), '').startsWith(folded) ||
          (byName[name]?.also ?? const []).any(
            (a) => Tags.fold(a).startsWith(folded),
          );
    }

    final names = {...all.all.keys, if (folded.isNotEmpty) ...byName.keys};
    final out = [
      for (final name in names)
        if (folded.isEmpty ? !has(text, name, list) : begins(name))
          _offer(name, all.all[name] ?? 0, list),
    ]..sort((a, b) => b.count.compareTo(a.count));
    return out.take(24).toList();
  }

  /// The tags the search asks for, as they are written in the list.
  static List<TagOffer> chosen(
    String text,
    CountedTags all,
    List<ListedTag> list,
  ) {
    final names = <String>{};
    for (final term in _terms(text)) {
      if (term.startsWith('-')) continue;
      for (final t in term.split('|')) {
        if (t.isEmpty) continue;
        names.add(
          list.where((l) => _means(t, l.name, list)).firstOrNull?.name ??
              all.all.keys
                  .where((n) => Tags.fold(n) == Tags.fold(t))
                  .firstOrNull ??
              t,
        );
      }
    }
    return [for (final n in names) _offer(n, all.all[n] ?? 0, list)];
  }

  /// The groups of the tag list, each tag with its number.
  static Map<String, List<TagOffer>> groups(
    CountedTags all,
    List<ListedTag> list,
  ) {
    final out = <String, List<TagOffer>>{};
    for (final tag in list) {
      (out[tag.group] ??= []).add(
        _offer(tag.name, all.all[tag.name] ?? 0, list),
      );
    }
    return out;
  }

  /// Counted tags as offers; with [unlisted] only those the list lacks.
  static List<TagOffer> counted(
    List<(String, int)> of,
    List<ListedTag> list, {
    bool unlisted = false,
  }) {
    final listed = unlisted ? {for (final t in list) t.name} : const <String>{};
    return [
      for (final (tag, n) in of)
        if (!listed.contains(tag)) _offer(tag, n, list),
    ];
  }
}
