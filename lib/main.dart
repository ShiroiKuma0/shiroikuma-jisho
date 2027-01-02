import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/services.dart';
import 'package:flutter_logs/flutter_logs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:network_to_file_image/network_to_file_image.dart';
import 'package:receive_intent/receive_intent.dart' as intents;
import 'package:stack_trace/stack_trace.dart';
import 'package:spaces/spaces.dart';
import 'package:uri_to_file/uri_to_file.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/language.dart';
import 'package:shiroikumanojisho/media.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';
import 'package:shiroikumanojisho/src/utils/ui_settings/state_export.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Relay progress to 応用管理, re-sending the last figure every few
/// seconds for as long as [body] runs.
///
/// Some phases of an export are genuinely silent for half a minute at a
/// stretch — a collection dumped in one pass reports nothing until it
/// finishes — and 応用管理 fills that gap with "Waiting for the app".
/// Worse, it abandons a job that is BOTH silent and idle for ten
/// minutes, so an app that only reports at phase boundaries is relying
/// on its own CPU burn to stay alive. Repeating the last figure costs
/// nothing (the Java relay throttles by time, not content) and keeps
/// the line alive.
Future<T> _withProgressHeartbeat<T>(
  MethodChannel channel,
  Future<T> Function(void Function(String, int, int, String) report) body,
) async {
  var text = 'Working...';
  var current = 0;
  var total = 0;
  var unit = '';
  void send() {
    channel.invokeMethod('progress', {
      'text': text,
      'current': current,
      'total': total,
      'unit': unit,
    });
  }

  void report(String t, int c, int n, String u) {
    text = t;
    current = c;
    total = n;
    unit = u;
    send();
  }

  final heartbeat =
      Timer.periodic(const Duration(seconds: 5), (_) => send());
  try {
    return await body(report);
  } finally {
    heartbeat.cancel();
  }
}

/// Bring up a full [AppModel] inside an automation engine.
///
/// The 保存復元 door runs in a background FlutterEngine with no
/// Activity. That is enough for everything the export needs: plugins
/// are auto-registered by `new FlutterEngine(context)`, and
/// `HeadlessInAppWebView` — which is how TTU's IndexedDB is read —
/// falls back to the application context when there is no Activity.
/// Only the permission prompts need an Activity, and [headless] skips
/// them.
Future<AppModel> _automationAppModel() async {
  final appModel = AppModel();
  await appModel.initialise(headless: true);
  return appModel;
}

/// Build the cross-device bundle that carries the app's real data —
/// dictionaries, books, videos, reading progress, the TTU library —
/// for an automation export, or null when [ids] did not ask for it.
///
/// This is the same [AppExportImport.exportData] the in-app Export
/// panel runs, with no BuildContext: semantic records replayed on the
/// destination, which is what makes it valid across devices. A binary
/// snapshot of the data directory would not be — the WebView store
/// lives in a vendor-specific directory.
Future<File?> _buildAutomationBundle({
  required Set<String> ids,
  required MethodChannel channel,
  required AppModel appModel,
}) async {
  if (!ids.contains(StateExport.appDataId)) {
    return null;
  }
  return _withProgressHeartbeat(
    channel,
    (report) => AppExportImport.exportData(
      appModel: appModel,
      quiet: true,
      // Everything stays inside the app's own directories: the door
      // hands the finished archive to 応用管理 through a descriptor, so
      // nothing here needs shared storage — which is just as well,
      // because an app restored by 応用管理 has never been opened and
      // holds no runtime permissions at all. App documents rather than
      // the cache, so a trim cannot delete a multi-gigabyte archive
      // mid-run.
      outputDirectory: appModel.appDirectory.path,
      onProgress: report,
      // Isar's copyToFile freezes this isolate, so Java watches the
      // file grow instead — otherwise a multi-GB copy is entirely
      // silent and there is no way to tell how far along it is.
      onWatchFile: (path, totalBytes, label) async {
        await channel.invokeMethod('watchFile', {
          'path': path,
          'total': totalBytes,
          'label': label,
        });
      },
      onStopWatchFile: () async {
        await channel.invokeMethod('stopWatchFile');
      },
      // Once 応用管理 abandons a job it unlinks the staging file, and
      // our descriptor keeps accepting writes that go nowhere. The
      // cancel is the only signal we get, so it is honoured here too
      // and not only in the outer archive.
      shouldCancel: () async =>
          await channel.invokeMethod<bool>('isCancelled') ?? false,
    ),
  );
}

/// Headless entrypoint for the 保存復元 state-export automation
/// contract, started by [StateExportService]'s background Flutter
/// engine — no UI, no [runApp]. Asks Java for the request, runs the
/// shared [StateExport] core with real-count progress, and reports the
/// terminal result; Java owns the reply broadcast and teardown.
@pragma('vm:entry-point')
Future<void> stateExportMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('shiroikuma.jisho/state_export');
  Future<void> done(String result) =>
      channel.invokeMethod('done', {'result': result});
  try {
    final request =
        await channel.invokeMapMethod<String, dynamic>('getRequest');
    final pathExtra = request?['path'] as String?;
    final items = request?['items'] as String?;

    if (items != null && items.trim().isNotEmpty) {
      final unknown = StateExport.unknownItems(items);
      if (unknown.isNotEmpty) {
        await done('ERROR:unknown category in items: $items');
        return;
      }
    }

    await Hive.initFlutter();
    final box = await Hive.openBox('appModel');
    final directory = (pathExtra != null && pathExtra.isNotEmpty)
        ? pathExtra
        : box.get('ui_export_directory', defaultValue: '') as String;
    if (directory.isEmpty) {
      await done('ERROR:no-directory');
      return;
    }

    final ids = StateExport.resolveItems(items);
    final version = (await PackageInfo.fromPlatform()).version;
    final appModel = await _automationAppModel();
    final bundle = await _buildAutomationBundle(
      ids: ids,
      channel: channel,
      appModel: appModel,
    );
    final file = await StateExport.run(
      box: box,
      ids: ids,
      directory: directory,
      appVersion: version,
      embedBundle: bundle,
      onProgress: (text, current, total, unit) {
        channel.invokeMethod('progress', {
          'text': text,
          'current': current,
          'total': total,
          'unit': unit,
        });
      },
      // Polled between entries, never mid-write: CANCEL_EXPORT unwinds
      // the archive at a boundary and StateExport.run deletes its
      // `.part` on the way out.
      shouldCancel: () async =>
          await channel.invokeMethod<bool>('isCancelled') ?? false,
    );
    try {
      bundle?.deleteSync();
    } catch (_) {}
    final bytes = file.lengthSync();
    await channel.invokeMethod('progress', {
      'text': '完了 — ${StateExport.byteCount(bytes)}',
      'current': bytes,
      'total': bytes,
      'unit': 'bytes',
      'final': true,
    });
    // Say plainly whether the library is in there. A backup that
    // silently omits it looks identical to a good one — which is how
    // 1.5.0+031 produced an archive that restored cleanly onto an
    // empty app.
    await done('OK:${file.path}|$bytes|${StateExport.humanSize(bytes)}|'
        '${ids.length} categories|'
        '${bundle != null ? 'app data included' : 'NO app data — settings '
            'and artifacts only, this backup cannot restore your library'}');
  } on StateExportCancelled {
    // The terminal reply for the ORIGINAL request, sent even though
    // 自由作業盤 stopped listening the moment 白い熊 pressed 中止 — it is
    // what proves the run really ended rather than continuing unseen.
    await done('ERROR:cancelled');
  } catch (e) {
    await done('ERROR:$e');
  }
}

/// Headless entrypoint for the 保存復元 automation **data door**
/// (contract v2 §2a), started by [AutomationDataService]'s background
/// Flutter engine — no UI, no [runApp].
///
/// The door itself is native: [AutomationProvider] identifies the
/// caller, and the service bridges the caller's [ParcelFileDescriptor]
/// to a file in our cache. This entrypoint only ever sees a path — it
/// exports into a directory the service owns, or imports from an
/// archive the service already staged — so nothing here has to know
/// about descriptors, and the export core stays the single
/// implementation the contract requires.
@pragma('vm:entry-point')
Future<void> automationDataMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('shiroikuma.jisho/automation_data');
  Future<void> done(String result) =>
      channel.invokeMethod('done', {'result': result});
  try {
    final request =
        await channel.invokeMapMethod<String, dynamic>('getRequest');
    final mode = request?['mode'] as String? ?? 'export';
    final items = request?['items'] as String?;
    final directory = request?['directory'] as String?;
    final archive = request?['archive'] as String?;

    if (items != null && items.trim().isNotEmpty) {
      final unknown = StateExport.unknownItems(items);
      if (unknown.isNotEmpty) {
        await done('ERROR:unknown category in items: $items');
        return;
      }
    }

    await Hive.initFlutter();
    final box = await Hive.openBox('appModel');
    final ids = StateExport.resolveItems(items);

    if (mode == 'import') {
      if (archive == null || archive.isEmpty) {
        await done('ERROR:no archive');
        return;
      }
      final summary = await StateExport.import(
        box: box,
        archive: File(archive),
        ids: ids,
        // Runs last and replaces the app's data wholesale. It needs a
        // live AppModel, so it is built here rather than inside
        // StateExport — and only when an archive actually carries a
        // bundle, so a settings-only restore stays cheap.
        onAppData: (bundle) async {
          final appModel = await _automationAppModel();
          await _withProgressHeartbeat(
            channel,
            (report) => AppExportImport.importData(
              appModel: appModel,
              bundle: bundle,
              onProgress: report,
            ),
          );
        },
        onProgress: (text, current, total, unit) {
          channel.invokeMethod('progress', {
            'text': text,
            'current': current,
            'total': total,
            'unit': unit,
          });
        },
        // Polled between entries, never mid-write, exactly as the
        // export does.
        shouldCancel: () async =>
            await channel.invokeMethod<bool>('isCancelled') ?? false,
      );
      final restoredAppData =
          summary.containsKey(StateExport.appDataId);
      if (!restoredAppData) {
        // Force the box to disk before we answer: 応用管理 force-stops
        // us the instant we reply success, and an unflushed box would
        // be the import silently undoing itself. After an app-data
        // import the box has already been closed and rewritten by
        // AppExportImport, so flushing our stale handle would undo
        // exactly what was just restored.
        await box.flush();
      }
      final restored =
          summary.values.fold<int>(0, (sum, count) => sum + count);
      // The final report rides ahead of the terminal reply: the Java
      // relay throttles everything except `final`, so without this the
      // last number is the one most likely to be swallowed. It must
      // precede `done` — 応用管理 force-stops us on hearing success.
      await channel.invokeMethod('progress', {
        'text': '完了 — $restored 件',
        'current': restored,
        'total': restored,
        'unit': '件',
        'final': true,
      });
      final wantedAppData = ids.contains(StateExport.appDataId);
      await done('OK:$restored restored|${summary.length} categories'
          '${restoredAppData ? '|app data restored' : ''}'
          '${wantedAppData && !restoredAppData
              ? '|NO app data in this archive — it was taken by a build '
                  'that could not include it'
              : ''}');
      return;
    }

    if (directory == null || directory.isEmpty) {
      await done('ERROR:no-directory');
      return;
    }
    final version = (await PackageInfo.fromPlatform()).version;
    final appModel = await _automationAppModel();
    final bundle = await _buildAutomationBundle(
      ids: ids,
      channel: channel,
      appModel: appModel,
    );
    final file = await StateExport.run(
      box: box,
      ids: ids,
      directory: directory,
      appVersion: version,
      embedBundle: bundle,
      onProgress: (text, current, total, unit) {
        channel.invokeMethod('progress', {
          'text': text,
          'current': current,
          'total': total,
          'unit': unit,
        });
      },
      shouldCancel: () async =>
          await channel.invokeMethod<bool>('isCancelled') ?? false,
    );
    try {
      bundle?.deleteSync();
    } catch (_) {}
    final bytes = file.lengthSync();
    await channel.invokeMethod('progress', {
      'text': '完了 — ${StateExport.byteCount(bytes)}',
      'current': bytes,
      'total': bytes,
      'unit': 'bytes',
      'final': true,
    });
    // Say plainly whether the library is in there. A backup that
    // silently omits it looks identical to a good one — which is how
    // 1.5.0+031 produced an archive that restored cleanly onto an
    // empty app.
    await done('OK:${file.path}|$bytes|${StateExport.humanSize(bytes)}|'
        '${ids.length} categories|'
        '${bundle != null ? 'app data included' : 'NO app data — settings '
            'and artifacts only, this backup cannot restore your library'}');
  } on StateExportCancelled {
    await done('ERROR:cancelled');
  } catch (e) {
    await done('ERROR:$e');
  }
}

/// Headless entrypoint for the sister-app **lookup door**
/// (`docs/sister-app-contract-jisho-lookup.md`), started by
/// [LookupEngine] and kept running between batches — no UI, no
/// [runApp]. The AppModel is brought up once; Java then calls
/// `describe` and `lookup` on the channel for as long as the engine
/// lives (and `segment`, the compound cutter of [JishoSegment]), and
/// destroys it after a quiet minute.
@pragma('vm:entry-point')
Future<void> jishoLookupMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('shiroikuma.jisho/lookup');
  AppModel? appModel;
  Object? startupError;
  try {
    appModel = await _automationAppModel();
  } catch (e) {
    startupError = e;
  }
  channel.setMethodCallHandler((call) async {
    if (appModel == null) return 'ERROR:startup failed: $startupError';
    try {
      switch (call.method) {
        case 'describe':
          return 'OK:${jsonEncode(JishoLookup.describe(appModel))}';
        case 'lookup':
          final answer =
              await JishoLookup.lookup(appModel, call.arguments as String);
          return 'OK:${jsonEncode(answer)}';
        case 'segment':
          final answer =
              JishoSegment.segment(appModel, call.arguments as String);
          return 'OK:${jsonEncode(answer)}';
      }
      return 'ERROR:unknown method: ${call.method}';
    } on FormatException catch (e) {
      return 'ERROR:${e.message}';
    } catch (e) {
      return 'ERROR:$e';
    }
  });
  // Only now may Java send requests: the handler is in place.
  await channel.invokeMethod('ready');
}

/// Completes once MainActivity has configured this engine.
///
/// `AudioService` is an exported media service; when the system binds it
/// with the app not running, audio_service creates the engine itself,
/// caches it and runs [main] in it — with no activity, so none of the
/// channels MainActivity registers. Initialising there threw a
/// MissingPluginException on the first of them, [main] ended before
/// `runApp`, and the activity that later opened was handed that same
/// cached engine: the splash, forever.
///
/// So [main] waits here instead, for as long as it takes. A headless
/// start then costs an idle isolate rather than an open database, and
/// the launch that follows runs exactly like a cold one.
Future<void> _waitForActivity() async {
  while (true) {
    try {
      await AppModel.methodChannel.invokeMethod('ping');
      return;
    } on MissingPluginException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// Renames the "*.log" files of builds up to 1.6.0+033 to "*.txt", out
/// of reach of EMUI's nightly clean-up. A day that already has the new
/// file keeps both texts, the old one first.
Future<void> _renameOldLogFiles() async {
  try {
    final external = await getExternalStorageDirectory();
    if (external == null) {
      return;
    }
    final logs = Directory(path.join(external.path, 'Logs'));
    if (!logs.existsSync()) {
      return;
    }
    for (final entity in logs.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.log')) {
        continue;
      }
      final target = File(
          '${entity.path.substring(0, entity.path.length - 4)}.txt');
      if (target.existsSync()) {
        final newer = target.readAsBytesSync();
        target.writeAsBytesSync(entity.readAsBytesSync(), flush: true);
        target.writeAsBytesSync(newer, mode: FileMode.append, flush: true);
        entity.deleteSync();
      } else {
        entity.renameSync(target.path);
      }
    }
  } catch (e) {
    print('[startup] renaming old log files failed: $e');
  }
}

/// Application execution starts here.
void main() {
  /// Run and handle an error zone to customise the action performed upon
  /// an error or exception. This allows for error logging for debug purposes
  /// as well as communicating errors to Crashlytics if enabled.
  runZonedGuarded<Future<void>>(() async {
    /// Necessary to initialise Flutter when running native code before
    /// starting the application.
    final binding = WidgetsFlutterBinding.ensureInitialized();
    // Startup breadcrumbs: plain print() reaches logcat in release
    // builds, unlike the FlutterLogs-only zone handler below. Added
    // while chasing the 1.4.0+29 black-screen hang (toolchain
    // migration); cheap enough to keep.
    print('[startup] binding initialised');

    /// Install the broadcast-intent → Dart bridge so external
    /// tools (Tasker, etc.) can drive playback controls. The
    /// handler is idle until a reader audio toolbar mounts and
    /// registers its callbacks; intents that arrive before then
    /// are silently dropped (no-op), which is the correct
    /// behaviour — we do not want a stray broadcast to cold-start
    /// audio playback from no context.
    PlaybackIntentBridge.initialise();

    /// Initialise local file-based logging.
    print('[startup] initLogs...');
    await FlutterLogs.initLogs(
      logLevelsEnabled: [
        LogLevel.INFO,
        LogLevel.WARNING,
        LogLevel.ERROR,
        LogLevel.SEVERE
      ],
      timeStampFormat: TimeStampFormat.DATE_FORMAT_1,
      directoryStructure: DirectoryStructure.FOR_DATE,
      logTypesEnabled: ['device', 'network', 'errors'],
      // Never LOG: EMUI's nightly clean-up deletes every "*.log" file
      // under Android/data as junk.
      logFileExtension: LogFileExtension.TXT,
    );
    print('[startup] initLogs done');
    await _renameOldLogFiles();

    // audio_service starts this entry point without MainActivity when
    // the system binds its media service — at boot, say. Everything
    // below assumes the activity: its channels, the permission prompts,
    // the launch intent.
    await _waitForActivity();
    print('[startup] activity attached');

    /// Ensure no pop-in for the app icon.
    binding.addPostFrameCallback((_) async {
      final context = binding.rootElement;
      if (context != null) {
        precacheImage(const AssetImage('assets/meta/icon.png'), context);
      }
    });

    /// Ensure the top and bottom bars are shown at launch and wake prevention
    /// is disabled if not reverted from entering a media source.
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    /// Used in order to access and initialise an [AppModel] without requiring
    /// a [WidgetRef].
    final container = ProviderContainer();
    final appModel = container.read(appProvider);
    print('[startup] appModel.initialise...');
    await appModel.initialise();
    print('[startup] appModel.initialise done');
    await appModel.applyPlayerOrientation();

    /// Some packages propagate their [StackTrace] in an unusual format as
    /// opposed to the format generated by Dart. This function allows the
    /// Flutter framework to handle such formats so they can be displayed
    /// appropriately.
    FlutterError.demangleStackTrace = (stack) {
      if (stack is Trace) {
        return stack.vmTrace;
      }
      if (stack is Chain) {
        return stack.toTrace().vmTrace;
      }
      return stack;
    };

    /// Start the application, specifying the [ProviderContainer] with the
    /// already initialised [AppModel].
    runApp(
      UncontrolledProviderScope(
        container: container,
        child: const JidoujishoApp(),
      ),
    );
  }, (exception, stack) {
    /// Print error details to the console.
    final details = FlutterErrorDetails(exception: exception, stack: stack);

    /// Also print to logcat — FlutterLogs alone is a black hole when
    /// the error happens before (or because) FlutterLogs initialises,
    /// which made the 1.4.0+29 startup failure invisible.
    print('[zone-error] ${details.exceptionAsString()}\n$stack');

    /// Log the error.
    FlutterLogs.logError(
      'jidoujisho',
      details.exceptionAsString(),
      stack.toString(),
    );
  });
}

/// Encapsulates theming, spacing and other configurable options pertaining to
/// the entire app, with some parameters dependent on the [AppModel].
class JidoujishoApp extends ConsumerStatefulWidget {
  /// Initialises an instance of the app.
  const JidoujishoApp({super.key});

  @override
  ConsumerState<JidoujishoApp> createState() => _JidoujishoAppState();
}

class _JidoujishoAppState extends ConsumerState<JidoujishoApp>
    with WidgetsBindingObserver {
  final navigatorKey = GlobalKey<NavigatorState>();
  bool _isMainIntent = false;

  late final StreamSubscription _intentsSubscription;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    if (kLookupTrace) {
      SchedulerBinding.instance.addTimingsCallback((timings) {
        for (final f in timings) {
          lookupTrace('frame build=${f.buildDuration.inMilliseconds}ms '
              'raster=${f.rasterDuration.inMilliseconds}ms '
              'total=${f.totalSpan.inMilliseconds}ms');
        }
      });
    }

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      /// Receive all intents and parse them depending on which they are.
      intents.ReceiveIntent.getInitialIntent().then(
        (intent) => handleIntent(
          intent: intent,
          isInitial: true,
        ),
      );
      // Attach a listener to the stream for receiving intents.
      _intentsSubscription = intents.ReceiveIntent.receivedIntentStream.listen(
        (intent) => handleIntent(
          intent: intent,
          isInitial: false,
        ),
      );
    });
  }

  @override
  void dispose() {
    _intentsSubscription.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void handleIntent({
    required intents.Intent? intent,
    required bool isInitial,
  }) async {
    if (intent == null) {
      return;
    }

    debugPrint(jsonEncode(intent.toMap()));

    switch (intent.action) {
      case 'android.intent.action.MAIN':
        setState(() {
          _isMainIntent = true;
        });
        return;
      case 'android.intent.action.SEND_MULTIPLE':
        List<String> contentUris =
            List<String>.from(intent.extra!['android.intent.extra.STREAM']);
        List<String> paths = [];
        for (int i = 0; i < contentUris.length; i++) {
          paths.add((await toFile(contentUris[i])).path);
        }

        imageShareIntentAction(paths);
        break;
      case 'android.intent.action.SEND':
        String? data = intent.extra!['android.intent.extra.TEXT'];
        if (data != null) {
          textShareIntentAction(data, isColdStart: isInitial);
        } else {
          String contentUri = intent.extra!['android.intent.extra.STREAM'];
          String path = (await toFile(contentUri)).path;

          imageShareIntentAction([path]);
        }

        break;
      case 'android.intent.action.PROCESS_TEXT':
        String data = intent.extra!['android.intent.extra.PROCESS_TEXT'];
        textContextMenuAction(data, isColdStart: isInitial);
        return;
      case 'shiroikuma.jisho.action.OPEN_DICTIONARY':
        if (kLookupTrace) {
          lookupTrace('intent OPEN_DICTIONARY q=${intent.extra?['query']} '
              'initial=$isInitial');
        }
        // The 日本語辞書 launcher icon, text-selection entry and long-press
        // shortcut (all language=ja), or Tasker with any language code.
        openExternalDictionary(
          query: intent.extra?['query'] ?? '',
          languageCode: intent.extra?['language'],
          isColdStart: isInitial,
        );
        return;
      case 'android.intent.action.VIEW':
        if (ScreenEntry.isLink(intent.data)) {
          openEntryLink(intent.data!, isColdStart: isInitial);
          return;
        }
        String? subtitleUrl = intent.extra?['subtitles_location'];

        if (subtitleUrl == null) {
          if (intent.extra?['subs.enable'] != null) {
            try {
              List<String> subtitles =
                  List<String>.from(intent.extra?['subs.enable']);
              if (subtitles.isNotEmpty) {
                subtitleUrl = subtitles.first;
              }
            } finally {}
          }
        }
        String? title = intent.extra?['title'];
        int? position = intent.extra?['position'];
        if (position != null) {
          position = position ~/ 1000;
        }

        launchNetworkMediaAction(
          videoUrl: intent.data ?? '',
          extra: jsonEncode(intent.extra ?? {}),
          position: position,
          title: title,
        );
        return;
      case 'android.intent.action.WEB_SEARCH':
        String data = intent.extra!['query'];
        textContextMenuAction(data, isColdStart: isInitial);
        return;
      case 'shiroikuma.jisho.intent.action.STUDY_VIDEO':
        // Fired by shiroikuma-jiyudoga's "Study in jisho" button after it
        // downloads a video into the study folder — a single mkv with
        // embedded subtitle tracks since jiyudoga 0.25.1+22, final contract (the
        // subtitlePath extra arrives empty and is ignored); mp4 plus SRT
        // sidecars on older exports. Extras are plain absolute paths —
        // deliberately NOT run through toFile(), which copies to a temp
        // file outside the study folder and would break legacy sidecar
        // pairing. This app holds MANAGE_EXTERNAL_STORAGE, so File(path)
        // works directly.
        launchStudyVideoAction(
          videoPath: intent.extra?['path'] ?? '',
          studyDir: intent.extra?['studyDir'],
          title: intent.extra?['title'],
          isColdStart: isInitial,
        );
        return;
      case 'shiroikuma.jisho.intent.action.STUDY_AUDIO':
        // Fired by shiroikuma-jiyusagyoban's 「辞書で学ぶ」 button for one
        // 言語島 island: a single Ogg Opus stream of every sentence in the
        // island, with a same-basename .srt beside it (Japanese on the
        // first line, English on the second). Same plain-absolute-path
        // contract as STUDY_VIDEO above, and toFile() is avoided for the
        // same reason — it would copy the audio to a temp file away from
        // its subtitle, which is paired by basename. Unlike STUDY_VIDEO
        // this arrives as an implicit intent, hence the DEFAULT category
        // on its manifest filter.
        launchStudyAudioAction(
          audioPath: intent.extra?['path'] ?? '',
          title: intent.extra?['title'],
          isColdStart: isInitial,
        );
        return;
    }
  }

  /// Import a study video exported by jiyudoga into the "YouTube offline"
  /// player source and open it for playback immediately. Mirrors
  /// [launchNetworkMediaAction] in structure; killOnPop only on cold starts,
  /// where the root behind the player route is a blank [Scaffold] (see
  /// [home]) that the user should never land on.
  void launchStudyVideoAction({
    required String videoPath,
    required bool isColdStart,
    String? studyDir,
    String? title,
  }) async {
    PlayerYoutubeOfflineSource source = PlayerYoutubeOfflineSource.instance;

    if (studyDir != null && studyDir.isNotEmpty) {
      await source.setStudyDirectory(studyDir);
    }

    if (videoPath.isEmpty || !File(videoPath).existsSync()) {
      Fluttertoast.showToast(msg: t.study_video_missing);
      return;
    }

    MediaItem? item = appModel
        .getMediaSourceHistory(mediaSource: source)
        .firstWhereOrNull((item) => item.mediaIdentifier == videoPath);
    if (item == null) {
      item = source.getMediaItemFromPath(videoPath, title: title);
      await source.prepareThumbnail(appModel: appModel, item: item);
    }

    Navigator.popUntil(
        appModel.navigatorKey.currentContext!, (route) => route.isFirst);
    await appModel.openMedia(
      ref: ref,
      mediaSource: source,
      killOnPop: isColdStart,
      item: item,
    );
  }

  /// Import a 言語島 study island exported by 自由作業盤 into the local
  /// media player source and open it for playback immediately. Shaped like
  /// [launchStudyVideoAction], but into [PlayerLocalMediaSource] rather than
  /// the offline YouTube source, because that source pairs the island's
  /// sidecar `.srt` with the audio by basename on its own.
  void launchStudyAudioAction({
    required String audioPath,
    required bool isColdStart,
    String? title,
  }) async {
    PlayerLocalMediaSource source = PlayerLocalMediaSource.instance;

    if (audioPath.isEmpty || !File(audioPath).existsSync()) {
      Fluttertoast.showToast(msg: t.study_audio_missing);
      return;
    }

    MediaItem? item = appModel
        .getMediaSourceHistory(mediaSource: source)
        .firstWhereOrNull((item) => item.mediaIdentifier == audioPath);
    if (item == null) {
      item = source.getMediaItemFromPath(audioPath, title: title);
      await source.prepareThumbnail(appModel: appModel, item: item);
    }

    Navigator.popUntil(
        appModel.navigatorKey.currentContext!, (route) => route.isFirst);
    await appModel.openMedia(
      ref: ref,
      mediaSource: source,
      killOnPop: isColdStart,
      item: item,
    );
  }

  void textContextMenuAction(String data, {bool isColdStart = false}) {
    if (data.trim().isNotEmpty) {
      openExternalDictionary(query: data, isColdStart: isColdStart);
    }
  }

  /// Open the dictionary for a lookup that came from outside the app, on
  /// top of whatever the app has open (a book, a video) — closing it
  /// returns to the calling app and leaves that untouched.
  ///
  /// [languageCode] ("ja") searches in that language for this visit only,
  /// via [AppModel.dictionaryLanguage]; the app's own target language, and
  /// with it the book underneath, is never switched. Null or unknown
  /// searches in the target language. It opens on the home dictionary
  /// screen ([AppModel.openExternalDictionarySearch]); an empty [query]
  /// opens it ready to type.
  void openExternalDictionary({
    required String query,
    required bool isColdStart,
    String? languageCode,
  }) async {
    Language? language;
    if (languageCode != null && languageCode.isNotEmpty) {
      language = appModel.languageForCode(languageCode);
      if (language == null) {
        Fluttertoast.showToast(msg: 'No language installed for "$languageCode"');
      }
    }

    final Language? previousOverride = appModel.dictionaryLanguageOverride;
    await appModel.setDictionaryLanguageOverride(language);
    if (kLookupTrace) lookupTrace('override set, pushing route');
    try {
      await appModel.openExternalDictionarySearch(searchTerm: query);
    } finally {
      await appModel.setDictionaryLanguageOverride(previousOverride);
    }

    // A cold start has only a blank root under the dictionary; put the
    // home page there, so returning to the app later does not land on it.
    if (isColdStart && !_isMainIntent && mounted) {
      setState(() {
        _isMainIntent = true;
      });
    }
  }

  /// Open the entry a link names — `shiroikuma-jisho://entry?term=…
  /// &reading=…&kind=word|kanji&language=ja`, the `url` that the
  /// `screen_state` method gave for it
  /// (docs/sister-app-contract-jisho-screen-state.md). A word no
  /// dictionary has any more, or a kanji without a kanji entry, opens the
  /// search for the term instead. Language and Back behave as in
  /// [openExternalDictionary].
  void openEntryLink(String link, {required bool isColdStart}) async {
    final Uri? uri = Uri.tryParse(link);
    final String term = uri?.queryParameters['term']?.trim() ?? '';
    if (uri == null || uri.host != 'entry' || term.isEmpty) {
      return;
    }
    final String reading = uri.queryParameters['reading']?.trim() ?? '';
    final bool kanji = uri.queryParameters['kind'] == 'kanji';
    final String code = uri.queryParameters['language'] ?? '';
    final Language? language = code.isEmpty
        ? null
        : appModel.languageForCode(code);

    final Language? previousOverride = appModel.dictionaryLanguageOverride;
    await appModel.setDictionaryLanguageOverride(language);
    try {
      WidgetBuilder? page;
      if (kanji) {
        if (KanjiPage.has(appModel, term)) {
          page = (_) => KanjiPage(character: term);
        }
      } else {
        final DictionaryHeading? heading =
            await DictionaryEntryDetailPage.find(appModel, term, reading);
        if (heading != null) {
          page = (_) => DictionaryEntryDetailPage(heading: heading);
        }
      }
      if (page != null) {
        await appModel.openExternalEntry(builder: page);
      } else {
        await appModel.openExternalDictionarySearch(searchTerm: term);
      }
    } finally {
      await appModel.setDictionaryLanguageOverride(previousOverride);
    }

    // As in [openExternalDictionary]: no blank root to come back to.
    if (isColdStart && !_isMainIntent && mounted) {
      setState(() {
        _isMainIntent = true;
      });
    }
  }

  void textShareIntentAction(String data, {bool isColdStart = false}) {
    if (data.startsWith('https://') || data.startsWith('http://')) {
      String? videoId = VideoId.parseVideoId(data);
      if (videoId != null) {
        try {
          launchYoutubeMediaAction(data);
          return;
        } catch (e) {
          debugPrint('Not a YouTube video');
        }
      }

      if (data.toLowerCase().endsWith('.jpg') ||
          data.toLowerCase().endsWith('.jpeg') ||
          data.toLowerCase().endsWith('.png')) {
        appModel.openCreator(killOnPop: true, ref: ref);
        List<NetworkToFileImage> images = [NetworkToFileImage(url: data)];

        Future.delayed(const Duration(milliseconds: 100), () {
          ImageField.instance.setImages(
            appModel: appModel,
            creatorModel: creatorModel,
            cause: EnhancementTriggerCause.manual,
            newAutoCannotOverride: true,
            generateImages: () async {
              return images;
            },
          );
        });
      }
    } else {
      // Shared text is looked up, as from the text-selection menu; it used
      // to open the Anki card creator with the text as the sentence. A
      // card can still be made from the result.
      textContextMenuAction(data, isColdStart: isColdStart);
    }
  }

  void imageShareIntentAction(List<String> paths) {
    if (paths.isEmpty) {
      return;
    }

    appModel.openCreator(killOnPop: true, ref: ref);

    List<NetworkToFileImage> images = paths.map(
      (path) {
        return NetworkToFileImage(
          file: File(path),
        );
      },
    ).toList();

    Future.delayed(const Duration(milliseconds: 100), () {
      ImageField.instance.setImages(
        appModel: appModel,
        creatorModel: creatorModel,
        cause: EnhancementTriggerCause.manual,
        newAutoCannotOverride: true,
        generateImages: () async {
          return images;
        },
      );
    });
  }

  void launchYoutubeMediaAction(String url) async {
    MediaItem item =
        await PlayerYoutubeSource.instance.getMediaItemFromUrl(url);

    Navigator.popUntil(
        appModel.navigatorKey.currentContext!, (route) => route.isFirst);
    if (mounted) {
      await appModel.openMedia(
        ref: ref,
        mediaSource: PlayerYoutubeSource.instance,
        killOnPop: true,
        item: item,
      );
    }
  }

  void launchNetworkMediaAction({
    required String videoUrl,
    required String extra,
    int? position,
    String? title,
  }) async {
    MediaItem item = PlayerNetworkStreamSource.instance.getMediaItemFromUrl(
      videoUrl: videoUrl,
      extra: extra,
      position: position,
      title: title,
    );

    Navigator.popUntil(
        appModel.navigatorKey.currentContext!, (route) => route.isFirst);
    await appModel.openMedia(
      ref: ref,
      mediaSource: PlayerNetworkStreamSource.instance,
      killOnPop: true,
      item: item,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: appModel.navigatorKey,
      home: home,
      locale: locale,
      localizationsDelegates: const [
        JidoujishoLocalizationsDelegate(),
      ],
      supportedLocales: appModel.locales.values,
      themeMode: themeMode,
      theme: appModel.theme,
      darkTheme: appModel.darkTheme,
      // This is responsible for the initialising the global spacing across
      // the entire project, making use of the [spaces] package.
      builder: (context, child) => MediaQuery(
        // The phone's font size times the text size of the UI settings page.
        data: MediaQuery.of(context).copyWith(
          textScaler: UiThemeSettings.textScaler(
            MediaQuery.textScalerOf(context),
            appModel.uiTheme.fontScale,
          ),
        ),
        child: Spacing(
        dataBuilder: (context) {
          return SpacingData.generate(10);
        },
        // Stack the app's navigator output with a top-right
        // `Indexing:` overlay that paints above everything in the
        // Navigator — including in-page Stacks (half-screen dict
        // popup) and modal dialogs. Driven by the search worker's
        // `[WORKER-INDEX-PROGRESS]` messages via
        // `AppModel.indexBuildNotifier`.
        child: Stack(
          children: [
            child!,
            _IndexBuildOverlay(appModel: appModel),
          ],
        ),
        ),
      ),
    );
  }

  /// Responsible for managing global app-wide state.
  AppModel get appModel => ref.watch(appProvider);

  /// Responsible for managing card creator state.
  CreatorModel get creatorModel => ref.watch(creatorProvider);

  /// The application will open to this page upon startup. The non-MAIN
  /// cold-start root is a blank Scaffold behind the pushed media route —
  /// forced black so no light flash shows around media startup.
  Widget get home => _isMainIntent
      ? const HomePage()
      : const Scaffold(backgroundColor: Colors.black);

  /// The current theme mode, which by default is based on system setting
  /// and toggleable.
  ThemeMode get themeMode =>
      appModel.isDarkMode ? ThemeMode.dark : ThemeMode.light;

  /// The current locale, dependent on the active target language.
  Locale get locale => appModel.targetLanguage.locale;
}

/// Used to override certain strings.
class JidoujishoLocalizations extends DefaultMaterialLocalizations {
  @override
  String get licensesPageTitle => t.options_attribution;
}

/// Delegate for [JidoujishoLocalizations].
class JidoujishoLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  /// Initialise this delegate.
  const JidoujishoLocalizationsDelegate();
  @override
  bool isSupported(Locale locale) {
    return true;
  }

  @override
  Future<JidoujishoLocalizations> load(Locale locale) {
    return SynchronousFuture<JidoujishoLocalizations>(
        JidoujishoLocalizations());
  }

  @override
  bool shouldReload(JidoujishoLocalizationsDelegate old) => false;
}

/// Top-right indexing-progress overlay. Lives in the
/// `MaterialApp.builder` Stack so it paints above every route,
/// dialog, and in-page Stack — in particular above the reader's
/// half-screen dictionary popup which is rendered in the reader
/// page's own Stack and would otherwise occlude an in-page overlay.
///
/// Renders nothing when no builds are in flight. Otherwise renders
/// "Indexing:" as a header followed by one two-line block per
/// language currently being built — language display name on top,
/// `processed / total` underneath (or "Finalizing…" when processed
/// has caught up to total). This honestly reflects that multiple
/// builds run concurrently in the worker; smaller languages can
/// finish ahead of larger ones, and each one's row disappears when
/// its own build completes.
class _IndexBuildOverlay extends StatelessWidget {
  const _IndexBuildOverlay({required this.appModel});

  final AppModel appModel;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: MediaQuery.of(context).padding.top + 8,
      right: 8,
      child: IgnorePointer(
        // The overlay is purely informational — don't let it block
        // taps on the UI beneath it.
        child: ValueListenableBuilder<List<IndexBuildProgress>>(
          valueListenable: appModel.indexBuildNotifier,
          builder: (context, queue, _) {
            if (queue.isEmpty) return const SizedBox.shrink();
            return Material(
              // Material is needed here because we're above MaterialApp's
              // Navigator but outside any page's Scaffold; Text renders
              // with a red "missing material" underline otherwise.
              color: Colors.transparent,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Indexing (${queue.length} '
                      '${queue.length == 1 ? 'language' : 'languages'}):',
                      style: const TextStyle(
                        color: Color(0xFFFFFF00),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    for (final p in queue) ...[
                      const SizedBox(height: 4),
                      Text(
                        appModel.languageDisplayName(p.languageCode),
                        style: const TextStyle(
                          color: Color(0xFFFFFF00),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        (p.total > 0 && p.processed >= p.total)
                            ? 'Finalizing\u2026'
                            : '${_formatThousands(p.processed)} / '
                                '${_formatThousands(p.total)}',
                        style: const TextStyle(
                          color: Color(0xFFFFFF00),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Group a non-negative integer with spaces every 3 digits —
  /// "3 144 545" rather than "3144545". Keeps the progress readout
  /// scannable at a glance. Allocates a StringBuffer per call but
  /// the overlay only repaints a few times per second.
  static String _formatThousands(int n) {
    if (n < 0) return n.toString();
    final s = n.toString();
    if (s.length <= 3) return s;
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(' ');
      buf.write(s[i]);
    }
    return buf.toString();
  }
}
