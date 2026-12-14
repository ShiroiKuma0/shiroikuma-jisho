import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:audio_service/audio_service.dart' as ag;
import 'package:audio_session/audio_session.dart';
import 'package:collection/collection.dart';
import 'package:filesystem_picker/filesystem_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:fluttertoast/fluttertoast.dart';
// import 'package:google_fonts/google_fonts.dart';
import 'package:multi_value_listenable_builder/multi_value_listenable_builder.dart';
import 'package:path_provider/path_provider.dart';
import 'package:receive_intent/receive_intent.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spaces/spaces.dart';
import 'package:subtitle/subtitle.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/media.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/src/pages/implementations/player_comments_page.dart';
import 'package:shiroikumanojisho/src/utils/ocr/ocr_engine.dart';
import 'package:shiroikumanojisho/src/utils/ocr/subtitle_ocr.dart';
import 'package:shiroikumanojisho/src/utils/player/subtitle_writer.dart';
import 'package:shiroikumanojisho/utils.dart';
import 'package:path/path.dart' as path;

/// The media page used for the [PlayerMediaSource].
class PlayerSourcePage extends BaseSourcePage {
  /// Create an instance of this page.
  const PlayerSourcePage({
    required this.source,
    required this.useHistory,
    super.item,
    super.key,
  });

  /// The media source used for this page.
  final MediaSource source;

  /// Whether or not to add media items to history.
  final bool useHistory;

  @override
  BaseSourcePageState createState() => _PlayerSourcePageState();
}

class _PlayerSourcePageState extends BaseSourcePageState<PlayerSourcePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final VlcPlayerController _playerController;
  late SubtitleItem _subtitleItem;
  late SubtitleItem _secondarySubtitleItem;
  late SubtitleItem _emptySubtitleItem;
  late List<SubtitleItem> _subtitleItems;

  late AnimationController _playPauseAnimationController;

  final ValueNotifier<Duration> _positionNotifier =
      ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<Duration> _durationNotifier =
      ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<bool> _playingNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<bool> _endedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _bufferingNotifier = ValueNotifier<bool>(false);

  final ValueNotifier<bool> _isMenuHidden = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _isMenuShownPermanent = ValueNotifier<bool>(false);

  late final ValueNotifier<Subtitle?> _currentSubtitle;
  final ValueNotifier<Subtitle?> _currentSecondarySubtitle = ValueNotifier<Subtitle?>(null);

  final ValueNotifier<Subtitle?> _shadowingSubtitle =
      ValueNotifier<Subtitle?>(null);
  final ValueNotifier<Subtitle?> _listeningSubtitle =
      ValueNotifier<Subtitle?>(null);
  final ValueNotifier<bool> _subtitleItemNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _transcriptOpenNotifier =
      ValueNotifier<bool>(false);
  final ValueNotifier<bool> _transcriptBackgroundNotifier =
      ValueNotifier<bool>(false);

  late final ValueNotifier<BlurOptions> _blurOptionsNotifier;
  late final ValueNotifier<SubtitleOptions> _subtitleOptionsNotifier;
  late final ValueNotifier<SecondarySubtitleOptions> _secondarySubtitleOptionsNotifier;
  late final ValueNotifier<PlayerBasicOptions> _playerBasicOptionsNotifier;

  StreamSubscription<void>? _playPauseSubscription;
  StreamSubscription<Duration>? _seekSubscription;
  StreamSubscription<void>? _rewindSubscription;
  StreamSubscription<void>? _fastForwardSubscription;

  Timer? _notPlayingTimer;

  /// The cue being edited inline after a right-click on the subtitle, or
  /// null while the subtitle is shown normally.
  final ValueNotifier<Subtitle?> _editingSubtitle =
      ValueNotifier<Subtitle?>(null);
  final TextEditingController _subtitleEditController =
      TextEditingController();
  late final FocusNode _subtitleEditFocusNode =
      FocusNode(onKeyEvent: onSubtitleEditKey);

  /// Whether playback was running when the edit began, so it resumes when
  /// the edit ends.
  bool _resumeAfterSubtitleEdit = false;

  /// Saves into the video run one at a time, in edit order: each one
  /// rewrites the whole container.
  Future<void> _subtitleSaveChain = Future.value();

  /// Edits per embedded track still waiting in [_subtitleSaveChain]. Only
  /// the last one of a burst rewrites the video — it carries them all.
  final Map<int, int> _pendingTrackEdits = {};

  /// Session copies of edited embedded tracks, by subtitle ordinal, with
  /// their timestamps as stored: extracted once, then edited and muxed
  /// back on every save.
  final Map<int, File> _trackWorkingFiles = {};

  /// How much later the player's cues of a track sit than the stored
  /// ones, by subtitle ordinal — see [SubtitleWriter.extractTrack].
  final Map<int, Duration> _trackCueShifts = {};

  /// Set while [reloadRewrittenVideo] swaps the player onto the rewritten
  /// file: the listener ignores the ticks of that swap (the restart at the
  /// open-time `--start-time`, the stop), so cue tracking, auto-pause and
  /// history never see them.
  bool _reloadingMedia = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// Action to perform within the source page upon closing the media.
  @override
  Future<void> onSourcePagePop() async {
    if (_playerInitialised) {
      await _playerController.stop();
    }
  }

  @override
  void dispose() async {
    _playPauseSubscription?.cancel();
    _seekSubscription?.cancel();
    _rewindSubscription?.cancel();
    _fastForwardSubscription?.cancel();

    _autoPauseTimer?.cancel();

    WidgetsBinding.instance.removeObserver(this);

    _subtitleEditController.dispose();
    _subtitleEditFocusNode.dispose();

    _playerController.dispose();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.resumed:
        _lifecycleActive = true;

        if (!appModel.playerBackgroundPlay) {
          _session.setActive(true);
        } else {
          appModel.audioHandler?.mediaItem.add(
            appModel.audioHandler?.mediaItem.value?.copyWith.call(
              artist: widget.item!.author,
            ),
          );
        }

        if (mounted && appModel.isMediaOpen) {
          appModel.applyPlayerOrientation();
          WakelockPlus.enable();
        }

        break;
      case AppLifecycleState.inactive:
        _lifecycleActive = false;
        if (!appModel.playerBackgroundPlay) {
          _session.setActive(false);
        } else {
          if (appModel.showSubtitlesInNotification &&
              _currentSubtitle.value != null) {
            appModel.audioHandler?.mediaItem.add(
              appModel.audioHandler?.mediaItem.value?.copyWith.call(
                artist: _currentSubtitle.value?.data,
              ),
            );
          }
        }

        if (source is PlayerNetworkStreamSource) {
          await ReceiveIntent.setResult(
            kActivityResultOk,
            action: 'is.xyz.mpv.MPVActivity.result',
            data: {
              'position': _positionNotifier.value.inMilliseconds,
              'duration': _durationNotifier.value.inMilliseconds,
            },
          );
          appModel.shutdown();
        }
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _lifecycleActive = false;
        if (!appModel.playerBackgroundPlay) {
          _session.setActive(false);
        }
        break;
    }
  }

  /// Controls height of bottom menu.
  static const double _menuHeight = 48;

  /// Allows customisation of opacity of dictionary entries.
  @override
  double get dictionaryBackgroundOpacity => 0.75;

  @override
  double get dictionaryEntryOpacity => 0.5;

  Timer? _menuHideTimer;

  /// Allows programmatic changing of the current text selection.
  final JidoujishoSelectableTextController _selectableTextController =
      JidoujishoSelectableTextController();

  bool _unhideDuringInitFlag = false;

  bool _dialogSmartPaused = false;
  bool _dialogSmartFocusFlag = false;

  bool _lifecycleActive = true;

  /// Subtitle delay. May be temporarily different from saved value.
  Duration get subtitleDelay =>
      Duration(milliseconds: _subtitleOptionsNotifier.value.subtitleDelay);

  /// Current audio allowance. May be temporarily different from saved value.
  Duration get audioAllowance =>
      Duration(milliseconds: _subtitleOptionsNotifier.value.audioAllowance);

  /// This is used to control focus of selected text.
  final FocusNode _dragToSelectFocusNode = FocusNode();

  bool _playerInitialised = false;

  late final AudioSession _session;

  Duration? _bufferingDuration;

  PlayerMediaSource get source => widget.source as PlayerMediaSource;

  /// Override back button to close dictionary instead of exiting.
  @override
  Future<bool> onWillPop() async {
    if (currentResult != null) {
      _selectableTextController.clearSelection();
      clearDictionaryResult();
      return false;
    }
    return super.onWillPop();
  }

  /// Executed on dictionary dismiss.
  @override
  void onDictionaryDismiss() {
    dialogSmartResume(
      isSmartFocus: true,
    );

    _selectableTextController.clearSelection();
    super.clearDictionaryResult();
  }

  /// This prepares the player for use and sets a lot of initial variables.
  void initialisePlayer() async {
    if (_playerInitialised) {
      return;
    }
    // From the very first frame of the black loading window until the
    // embedded-subtitle scan takes over, keep the status pill up so a
    // long open of a large file never looks like a hang.
    _subtitlePrepNotifier.value = t.rd_loading_video;
    await Future.delayed(const Duration(seconds: 1), () {});

    appModel.currentMediaPauseStream.listen((event) {
      dialogSmartPause();
    });

    _emptySubtitleItem = SubtitleItem(
      controller: SubtitleController(
        provider: SubtitleProvider.fromString(
          data: '',
          type: SubtitleType.srt,
        ),
      ),
      type: SubtitleItemType.noneSubtitle,
    );

    // Parse the empty controller up front. [SubtitleController.durationSearch]
    // THROWS NotInitializedException on an unparsed controller, and this item
    // is what every "None" subtitle selection resolves to — including the
    // saved-track restore. Left unparsed, selecting None made [listener]
    // throw on every single tick, which silently killed cue tracking,
    // auto-pause, the subtitle display and history updates for the rest of
    // the session. Awaited, so it is parsed before the listener exists.
    await _emptySubtitleItem.controller.initial();

    _subtitleItem = _emptySubtitleItem;
    _secondarySubtitleItem = _emptySubtitleItem;
    _playPauseAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
      reverseDuration: const Duration(milliseconds: 400),
    );

    late final List<dynamic> futures;

    try {
      await source.prepareMediaResources(
          appModel: appModel, ref: ref, item: widget.item!);

      futures = await Future.wait(
        [
          source.preparePlayerController(
            appModel: appModel,
            ref: ref,
            item: widget.item!,
          ),
          source.prepareSubtitles(
            appModel: appModel,
            ref: ref,
            item: widget.item!,
          ),
        ],
      );
    } catch (e) {
      if (e is VideoUnavailableException || e is VideoUnplayableException) {
        if (mounted) {
          showDialog(
            barrierDismissible: false,
            context: context,
            builder: (context) {
              return PillDialog(
                title: Text(
                  t.video_unavailable,
                ),
                content: Text(
                  t.video_unavailable_content,
                  textAlign: TextAlign.justify,
                ),
                actions: [
                  TextButton(
                    onPressed: () async {
                      if (mounted) {
                        Navigator.pop(context);
                      }

                      await onSourcePagePop();

                      if (mounted) {
                        Navigator.pop(context, true);
                      }
                      await appModel.closeMedia(
                        ref: ref,
                        mediaSource: appModel.currentMediaSource!,
                        item: widget.item,
                      );
                    },
                    child: Text(t.dialog_close),
                  ),
                ],
              );
            },
          );
        } else {
          rethrow;
        }
      }
    }

    _playerController = futures.elementAt(0) as VlcPlayerController;
    _subtitleItems = futures.elementAt(1) as List<SubtitleItem>;
    _transcriptBackgroundNotifier.value = appModel.isTranscriptOpaque;

    if (source is PlayerLocalMediaSource) {
      final videoFile = File(widget.item!.mediaIdentifier);
      if (!videoFile.existsSync()) {
        if (mounted) {
          showDialog(
            barrierDismissible: false,
            context: context,
            builder: (context) {
              return PillDialog(
                title: Text(
                  t.video_file_error,
                ),
                content: Text(
                  t.video_file_error_content,
                  textAlign: TextAlign.justify,
                ),
                actions: [
                  TextButton(
                    onPressed: () async {
                      if (mounted) {
                        Navigator.pop(context);
                      }

                      await onSourcePagePop();

                      if (mounted) {
                        Navigator.pop(context, true);
                      }
                      await appModel.closeMedia(
                        ref: ref,
                        mediaSource: appModel.currentMediaSource!,
                        item: widget.item,
                      );
                    },
                    child: Text(t.dialog_close),
                  ),
                ],
              );
            },
          );
        }
      }
    }

    if (_subtitleItems.isNotEmpty) {
      _subtitleItem = _subtitleItems.first;
    }
    // Awaited for the reason given on [_emptySubtitleItem]: an unparsed
    // controller here makes every tick until the parse lands throw out of
    // [listener].
    if (!_subtitleItem.controller.initialized) {
      await _subtitleItem.controller.initial();
    }

    _blurOptionsNotifier = ValueNotifier<BlurOptions>(appModel.blurOptions);

    /// This is so cursed.
    appModel.currentPlayerController = _playerController;
    _currentSubtitle = appModel.currentSubtitle;
    _subtitleOptionsNotifier = appModel.currentSubtitleOptions!;
    _secondarySubtitleOptionsNotifier = appModel.currentSecondarySubtitleOptions!;
    _playerBasicOptionsNotifier = appModel.currentPlayerBasicOptions!;
    _isMenuShownPermanent.value = _playerBasicOptionsNotifier.value.keepShown;
    _isMenuHidden.value = !_isMenuShownPermanent.value;
    _currentSubtitle.value = null;
    appModel.blockCreatorInitialMedia = true;

    final mediaItem = ag.MediaItem(
      id: widget.item!.uniqueKey,
      title: widget.item!.title,
      artist: widget.item!.author,
    );

    final playbackState = ag.PlaybackState(
      controls: [
        ag.MediaControl.rewind,
        if (_playingNotifier.value)
          ag.MediaControl.pause
        else
          ag.MediaControl.play,
        ag.MediaControl.fastForward,
      ],
      systemActions: const {
        ag.MediaAction.seek,
        ag.MediaAction.fastForward,
        ag.MediaAction.rewind,
      },
      androidCompactActionIndices: const [1],
      processingState: ag.AudioProcessingState.ready,
      updatePosition: Duration(seconds: widget.item!.position),
    );

    if (appModel.playerBackgroundPlay) {
      appModel.audioHandler?.mediaItem.add(mediaItem);
      appModel.audioHandler?.playbackState.add(playbackState);

      try {
        appModel.audioHandler?.mediaItem.add(
          appModel.audioHandler?.mediaItem.value?.copyWith.call(
            artUri: source is PlayerYoutubeSource
                ? Uri.parse(
                    widget.item!.extraUrl ?? widget.item!.imageUrl ?? '')
                : Uri.file(
                    source.getOverrideThumbnailFilename(
                      appModel: appModel,
                      item: widget.item!,
                    ),
                  ),
          ),
        );
      } finally {}
    }

    _playerController.addOnInitListener(() async {
      if (!mounted) {
        return;
      }


      initialiseEmbeddedSubtitles(_playerController);

      Future.delayed(const Duration(seconds: 5), () {
        appModel.blockCreatorInitialMedia = false;
      });
    });

    if (mounted && appModel.isMediaOpen) {
      await appModel.applyPlayerOrientation();
      await WakelockPlus.enable();
    }

    _playPauseSubscription = appModel.playStream.listen((_) {
      if (appModel.isCreatorOpen ||
          (_transcriptOpenNotifier.value && !appModel.isTranscriptPlayerMode)) {
        return;
      }
      playPause();
    });
    _seekSubscription = appModel.seekStream.listen((position) async {
      if (appModel.isCreatorOpen ||
          (_transcriptOpenNotifier.value && !appModel.isTranscriptPlayerMode)) {
        return;
      }
      await _playerController.seekTo(position);
      _listeningSubtitle.value = getNearestSubtitle();
      _autoPauseNotifier.value = null;
      _bufferingNotifier.value = true;
      _autoPauseMemory = null;
    });
    _rewindSubscription = appModel.rewindStream.listen((_) async {
      if (appModel.isCreatorOpen ||
          (_transcriptOpenNotifier.value && !appModel.isTranscriptPlayerMode)) {
        return;
      }
      await _playerController.seekTo(_positionNotifier.value -
          Duration(milliseconds: appModel.doubleTapSeekDuration));
      _autoPauseNotifier.value = null;
      _autoPauseMemory = null;
      _bufferingNotifier.value = true;
      _listeningSubtitle.value = getNearestSubtitle();
    });
    _fastForwardSubscription = appModel.fastForwardStream.listen((_) async {
      if (appModel.isCreatorOpen ||
          (_transcriptOpenNotifier.value && !appModel.isTranscriptPlayerMode)) {
        return;
      }
      await _playerController.seekTo(_positionNotifier.value +
          Duration(milliseconds: appModel.doubleTapSeekDuration));
      _autoPauseNotifier.value = null;
      _autoPauseMemory = null;
      _bufferingNotifier.value = true;
      _listeningSubtitle.value = getNearestSubtitle();
    });

    _session = await AudioSession.instance;
    await _session.configure(const AudioSessionConfiguration.music());

    _session.becomingNoisyEventStream.listen((event) async {
      await _playerController.pause();
      _session.setActive(false);
    });

    _session.setActive(true);

    setState(() {
      _playerInitialised = true;
    });
    loadSavedFont();
    setScreenMode();
    applyDictionaryFontColor();

    _playerController.addListener(listener);

    startHideTimer();

    Future.delayed(const Duration(seconds: 3), () {
      _unhideDuringInitFlag = true;
    });
  }

  double _lastAspectRatio = 1;


  Subtitle? _autoPauseMemory;
  Duration? _replayEndPosition;
  bool _lastPlayingState = true;

  /// Fires at the current cue's end so auto-pause can stop the player
  /// *at* the boundary instead of on the next player tick after it.
  ///
  /// libVLC hands this page a position only about four times a second
  /// — measured 260 ms between `MediaPlayer.Event.TimeChanged` events
  /// on a mono Ogg Opus stream, and steps of up to 500 ms on an MP4 —
  /// and the plugin forwards nothing in between. Pausing off those
  /// ticks overshoots the cue end by up to a full tick. A 言語島
  /// island leaves only ~200 ms of silence between sentences, so the
  /// overshoot runs straight into the next sentence's first mora.
  /// Arming a timer for the remaining media time instead keeps the
  /// stop inside the gap: the reported position is *fresh* at the
  /// instant a tick arrives, so a timer armed there is aimed at the
  /// true boundary. Measured on device, it fires within 1–2 ms of
  /// every cue end.
  ///
  /// The same fix, with the same reasoning, is in [ReaderAudioToolbar]
  /// for the reader's audio.
  Timer? _autoPauseTimer;

  /// Guards [_armAutoPauseTimer] while [_pauseAtSubtitleEnd] is in
  /// flight. The pause and the snap-back seek are asynchronous, so
  /// without this a tick arriving between them could re-arm the timer
  /// against state that is about to change.
  bool _autoPausing = false;

  /// How far short of a cue's end the auto-pause timer may fire and
  /// still be treated as close enough to stop. Anything beyond this
  /// re-arms for the remainder rather than clipping the sentence.
  static const Duration _autoPauseSlack = Duration(milliseconds: 40);

  /// Largest backwards jump the auto-pause snap is allowed to make.
  /// The snap exists to discard an overshoot of a few hundred
  /// milliseconds; if the player has somehow landed a whole cue or
  /// more past the boundary — a cue armed before a resume seek
  /// applied, say — rewinding would replay material the user already
  /// heard, so leave the playhead alone.
  static const Duration _autoPauseSnapLimit = Duration(seconds: 2);

  /// Wall-clock reference for extrapolating the playhead between
  /// player ticks, and the position the last tick reported.
  ///
  /// libVLC's position is a staircase: exact at the instant a tick
  /// lands, then up to a full tick stale until the next one. Anything
  /// that has to reason about *now* rather than about the last report
  /// — [_onAutoPauseTimer]'s check that the cue end has actually been
  /// reached — has to extrapolate, or it concludes the playhead is
  /// still a quarter of a second short and waits forever.
  Duration _lastTickPosition = Duration.zero;

  /// The position the tick before [_lastTickPosition] reported, which is
  /// what lets the auto-pause backstop tell a cue boundary CROSSED by
  /// playback from one merely landed on by a seek — see its use in
  /// [listener].
  Duration _previousTickPosition = Duration.zero;
  final Stopwatch _sinceLastTick = Stopwatch();

  /// Beyond this, a tick is so overdue that playback has evidently
  /// stalled and extrapolating from it would run ahead of the audio.
  /// Fall back to the last reported position, which makes the caller
  /// wait for a real tick instead of snapping the playhead forward
  /// over material that was never heard.
  static const Duration _tickStaleLimit = Duration(seconds: 1);

  /// The playhead now, extrapolated from the last player tick. Equal
  /// to the reported position while paused, or when a tick is overdue
  /// past [_tickStaleLimit].
  Duration get _extrapolatedPosition {
    if (!_playerController.value.isPlaying ||
        !_sinceLastTick.isRunning ||
        _sinceLastTick.elapsed > _tickStaleLimit) {
      return _positionNotifier.value;
    }

    double speed = _playerController.value.playbackSpeed;
    return _lastTickPosition +
        Duration(
          microseconds:
              (_sinceLastTick.elapsedMicroseconds * (speed > 0 ? speed : 1.0))
                  .round(),
        );
  }

  /// This is called each time the player ticks.
  void listener() async {
    if (!mounted || _reloadingMedia) {
      return;
    }

    if (_playerController.value.isInitialized) {
      // Local videos open paused (see [_holdOpenPaused]): VLC needs a
      // moment of playback to parse tracks/duration, so autoplay is
      // left on and playback is paused right here.
      //
      // A file RESUMING mid-way waits for the reported position to move
      // past zero, because that is what tells us the `--start-time`
      // resume seek has applied and a frame at the persisted position is
      // actually on screen; pausing on the very first playing tick
      // instead could freeze a blank or frame-zero surface. It is then
      // rewound onto the persisted position, since the wait costs up to
      // a reporting tick of playback beyond it.
      //
      // A file opening AT zero has no resume seek to wait for, so that
      // wait achieves nothing and costs a whole tick — libVLC reports a
      // position only about four times a second — of the first sentence,
      // played aloud while the player opens and then heard a second time
      // on the first press. Frame zero is also exactly the frame such a
      // file should be showing. So stop on the first playing tick and
      // seek nowhere: nothing is consumed, and playback begins at the
      // beginning.
      bool opensAtZero = _holdOpenPosition == Duration.zero;
      if (_holdOpenPaused &&
          _playerController.value.isPlaying &&
          (opensAtZero || _playerController.value.position > Duration.zero)) {
        _holdOpenPaused = false;
        await _playerController.pause();

        if (!opensAtZero &&
            _playerController.value.position > _holdOpenPosition) {
          await _playerController.seekTo(_holdOpenPosition);
        }
      }

      // The paused-frame bitmap overlay lives only while paused.
      if (_playerController.value.isPlaying &&
          _pausedBitmapNotifier.value != null) {
        _pausedBitmapNotifier.value = null;
      }

      if (_durationNotifier.value == Duration.zero) {
        appModel.audioHandler?.mediaItem.add(
          appModel.audioHandler?.mediaItem.value?.copyWith.call(
            duration: _playerController.value.duration,
          ),
        );
      }

      _positionNotifier.value = _playerController.value.position;
      _durationNotifier.value = _playerController.value.duration;

      // Note when the reported position last actually moved, so
      // [_extrapolatedPosition] can carry it forward between ticks.
      // The controller notifies on state changes too, not only on
      // TimeChanged, so key this on the value rather than the call.
      if (_playerController.value.position != _lastTickPosition) {
        _previousTickPosition = _lastTickPosition;
        _lastTickPosition = _playerController.value.position;
        _sinceLastTick
          ..reset()
          ..start();
      } else if (!_playerController.value.isPlaying) {
        // Paused: stop the reference ageing. Left running, the window
        // between a resume and its first tick would extrapolate from a
        // position as old as the pause and read far ahead of the audio
        // — enough to stop in the middle of a cue.
        _sinceLastTick
          ..reset()
          ..stop();
      }
      _playingNotifier.value = _playerController.value.isPlaying;
      _endedNotifier.value = _playerController.value.isEnded;

      // Show menu bar whenever playback pauses
      if (!_playingNotifier.value && _lastPlayingState) {
        _menuHideTimer?.cancel();
        _isMenuHidden.value = false;
        // Mid-cue pause: put the PGS bitmap back over the frozen
        // frame (see showPausedBitmapAtMs). The auto-pause boundary
        // path sets the overlay itself before this tick observes the
        // pause; don't overwrite it.
        if (_activeBitmapTrack != null &&
            _pausedBitmapNotifier.value == null) {
          showPausedBitmapAtMs(
              (_positionNotifier.value + subtitleDelay).inMilliseconds);
        }
      }

      // Replay boundary: pause and bail out before subtitle logic runs
      if (_replayEndPosition != null &&
          _playerController.value.isPlaying &&
          _positionNotifier.value >= _replayEndPosition!) {
        _replayEndPosition = null;
        await _playerController.pause();
        _session.setActive(false);
        return;
      }

      if (_playerController.value.aspectRatio != _lastAspectRatio) {
        _lastAspectRatio = _playerController.value.aspectRatio;
        setState(() {});
      }

      if (_playingNotifier.value) {
        if (_notPlayingTimer == null) {
          _bufferingDuration = _positionNotifier.value;
        }
        _notPlayingTimer ??= Timer(const Duration(milliseconds: 1000), () {
          _bufferingNotifier.value =
              _bufferingDuration == _positionNotifier.value;
          _notPlayingTimer?.cancel();
          _notPlayingTimer = null;
        });
      } else {
        _bufferingNotifier.value = false;
        _bufferingDuration = null;
      }

      // A cue lookup must never take the listener down with it.
      // Controllers are parsed asynchronously and several paths swap
      // [_subtitleItem] — the saved-track restore, a sidecar finishing,
      // an OCR pass — so a tick can land on one that is not parsed yet,
      // where durationSearch throws. An exception here kills the whole
      // tick: position, cue tracking, auto-pause, history. Treat it as
      // "no cue yet" and carry on.
      Subtitle? newSubtitle = _subtitleItem.controller.initialized
          ? _subtitleItem.controller
              .durationSearch(_positionNotifier.value + subtitleDelay)
          : null;

      String sentence = _currentSubtitle.value?.data ?? '';
      String regex = _subtitleOptionsNotifier.value.regexFilter;
      if (regex.isNotEmpty) {
        sentence = sentence.replaceAll(RegExp(regex), '');
      }

      if (!_transcriptOpenNotifier.value &&
          widget.source.currentSentence.text != sentence) {
        widget.source.setCurrentSentence(
          selection: JidoujishoTextSelection(
            text: sentence,
          ),
        );
      }

      if (_currentSubtitle.value != newSubtitle) {
        if (_currentSubtitle.value != null &&
            newSubtitle == null &&
            appModel.playbackMode == PlaybackMode.condensedPlayback &&
            !_sliderBeingDragged &&
            _subtitleItem.controller.subtitles.length >
                _currentSubtitle.value!.index &&
            !_preventSpamSkip) {
          int index = _currentSubtitle.value!.index;

          Duration seekDuration =
              _subtitleItem.controller.subtitles[index].start - subtitleDelay;

          if ((_positionNotifier.value - seekDuration).abs() >
              const Duration(seconds: 2)) {
            _preventSpamSkip = true;
            _playerController.seekTo(
                _subtitleItem.controller.subtitles[index].start -
                    subtitleDelay);

            Future.delayed(const Duration(seconds: 1), () {
              _preventSpamSkip = false;
            });
          }
        }

        // Auto-pause backstop. [_autoPauseTimer] normally stops the
        // player AT the cue end, before the position ever reaches
        // here; this path covers what a timer cannot — the mode being
        // switched to auto-pause mid-cue, or a cue whose end arrived
        // before any tick had armed anything. It goes through the same
        // [_pauseAtSubtitleEnd], so the snap-back happens either way.
        //
        // Only when the playhead genuinely played THROUGH the cue's
        // end, though. A cue change also happens whenever the position
        // jumps — Prev/Next subtitle, the transcript, the scrub bar, a
        // double-tap seek — and treating a jump as a boundary makes
        // this pause the player and snap the playhead onto the end of
        // the cue just left, which pulls the user straight back to
        // where they were trying to leave. Seeking backwards was
        // impossible until this test was added.
        Subtitle? leaving = _currentSubtitle.value;
        Duration cuePosition = _positionNotifier.value + subtitleDelay;
        Duration previousCuePosition = _previousTickPosition + subtitleDelay;

        // The cue's end must have been CROSSED between the last two
        // positions, not merely landed on. Seeking to a cue's start lands
        // exactly on the previous cue's end — the cues an island carries
        // are contiguous — and a position test alone cannot tell that
        // from having played there, so pressing the back button paused
        // the player and snapped it back to the cue it was leaving. The
        // next press then played the sentence properly, which is what
        // made it look like the button needed pressing twice.
        bool playedThroughEnd = leaving != null &&
            previousCuePosition < leaving.end &&
            cuePosition >= leaving.end - _autoPauseSlack &&
            cuePosition <= leaving.end + _autoPauseSnapLimit;

        if (appModel.playbackMode == PlaybackMode.autoPausePlayback &&
            _autoPauseNotifier.value == null &&
            !_sliderBeingDragged &&
            leaving != null &&
            playedThroughEnd &&
            _autoPauseMemory != leaving) {
          _pauseAtSubtitleEnd(leaving);
        }

        if (_autoPauseNotifier.value != null) {
          _currentSubtitle.value = _autoPauseNotifier.value;
        } else {
          _currentSubtitle.value = newSubtitle;
          // For remembering the last subtitle even if it has disappeared.
        }


        if (appModel.playerBackgroundPlay &&
            appModel.showSubtitlesInNotification &&
            !_sliderBeingDragged &&
            _currentSubtitle.value != null &&
            !_lifecycleActive) {
          appModel.audioHandler?.mediaItem.add(
            appModel.audioHandler?.mediaItem.value?.copyWith.call(
              artist: _currentSubtitle.value?.data,
            ),
          );
        }
      }

      // Secondary subtitle: update independently but freeze during auto-pause
      if (_secondarySubtitleItem != _emptySubtitleItem) {
        if (_autoPauseNotifier.value == null) {
          Subtitle? newSecondarySubtitle = _secondarySubtitleItem.controller
              .durationSearch(_positionNotifier.value + subtitleDelay);
          _currentSecondarySubtitle.value = newSecondarySubtitle;
        }
      }

      if (_shadowingSubtitle.value != null) {
        Duration allowance = audioAllowance;

        if (allowance == Duration.zero &&
            _subtitleItem.controller.subtitles.isEmpty) {
          allowance = const Duration(seconds: 5);
        }

        if (_positionNotifier.value <
                _shadowingSubtitle.value!.start -
                    subtitleDelay -
                    const Duration(seconds: 15) -
                    allowance ||
            _positionNotifier.value >
                _shadowingSubtitle.value!.end - subtitleDelay + allowance) {
          _playerController.seekTo(
              _shadowingSubtitle.value!.start + subtitleDelay - allowance);

          _bufferingNotifier.value = true;
        }
      }

      if (_listeningSubtitle.value != null) {
        if (_positionNotifier.value <
                _listeningSubtitle.value!.start +
                    subtitleDelay -
                    const Duration(seconds: 15) ||
            _positionNotifier.value >
                _listeningSubtitle.value!.end +
                    subtitleDelay +
                    const Duration(seconds: 5)) {
          _listeningSubtitle.value = null;
        }
      }

      if (_durationNotifier.value != Duration.zero &&
          _positionNotifier.value != Duration.zero) {
        updateHistory();
      }

      if (appModel.playerBackgroundPlay && !_sliderBeingDragged) {
        if (_lastPlayingState != _playingNotifier.value) {
          _lastPlayingState = _playingNotifier.value;

          appModel.audioHandler?.playbackState.add(
            appModel.audioHandler!.playbackState.value.copyWith(
              controls: [
                ag.MediaControl.rewind,
                if (_playingNotifier.value)
                  ag.MediaControl.pause
                else
                  ag.MediaControl.play,
                ag.MediaControl.fastForward,
              ],
              playing: _playingNotifier.value,
              updatePosition: _positionNotifier.value,
            ),
          );
        } else {
          final distance = (_positionNotifier.value.inSeconds -
                  appModel.audioHandler!.playbackState.value.position.inSeconds)
              .abs();

          if (distance > 3) {
            appModel.audioHandler?.playbackState.add(
              appModel.audioHandler!.playbackState.value.copyWith(
                updatePosition: _positionNotifier.value,
              ),
            );
          }
        }
      }

      // Re-aim the auto-pause timer from this tick's position. Last
      // thing in the tick, so it sees the subtitle state the block
      // above has just settled.
      _armAutoPauseTimer(_extrapolatedPosition);
    }
  }

  bool _preventSpamSkip = false;

  final ValueNotifier<Subtitle?> _autoPauseNotifier =
      ValueNotifier<Subtitle?>(null);

  /// Non-empty while ffmpeg is scanning the video for embedded
  /// subtitles (or OCR-extracting an image track): drives the small
  /// status banner so a minutes-long pass on a large file doesn't look
  /// like a hang.
  final ValueNotifier<String> _subtitlePrepNotifier =
      ValueNotifier<String>('');

  /// Image-based (PGS/VobSub) subtitle tracks found in the current
  /// local video by ffprobe. Populated once at open; drives the OCR
  /// affordances in the "Select subtitle" sheet.
  List<ImageSubtitleTrack> _imageSubtitleTracks = [];

  /// The image track VLC is currently rendering natively under the
  /// OCR'd text subtitles, or null when the bitmap overlay is off.
  /// Displaying both lets the reader spot OCR errors by comparing the
  /// recognised text against the original bitmap.
  ImageSubtitleTrack? _activeBitmapTrack;

  /// Timing index of the active track's saved event bitmaps
  /// (`[{s,e,f}]` in ms) and their directory, loaded when comparison
  /// mode turns on. Empty when the OCR run predates bitmap saving.
  List<dynamic> _bitmapIndex = [];
  String? _bitmapDirPath;

  /// The PNG shown over the paused frame at an auto-pause — the just
  /// ended cue's original bitmap. VLC clears its own SPU at the cue
  /// boundary; this overlay puts the bitmap back WITHOUT moving the
  /// playhead, so resuming replays nothing.
  final ValueNotifier<Uint8List?> _pausedBitmapNotifier =
      ValueNotifier<Uint8List?>(null);

  /// While true, the first playback tick after opening is immediately
  /// paused: local videos open paused so the persisted subtitle track
  /// finishes loading before the user starts playback. Cleared by any
  /// user play/pause interaction.
  bool _holdOpenPaused = false;

  /// Where playback is meant to begin for this item — the same figure
  /// each source hands VLC as `--start-time` in its
  /// `preparePlayerController`: the saved resume position in seconds, or
  /// zero when that is within ten seconds of a known end. Kept in step with
  /// those by hand; it is two lines in each.
  Duration get _holdOpenPosition {
    MediaItem? item = widget.item;
    if (item == null ||
        (item.duration > 0 && item.duration - item.position < 10)) {
      return Duration.zero;
    }
    return Duration(seconds: item.position);
  }

  /// Ask VLC to render [track]'s original bitmaps natively. The
  /// controller was created with `--sub-track=99999` (nothing), so
  /// this is the only place a VLC SPU track ever gets switched on.
  Future<void> enableBitmapSubtitleTrack(ImageSubtitleTrack track) async {
    try {
      final spuTracks = await _playerController.getSpuTracks();
      final trackIds = spuTracks.keys.toList();
      if (track.subtitleOrdinal < trackIds.length) {
        await _playerController.setSpuTrack(trackIds[track.subtitleOrdinal]);
        setState(() {
          _activeBitmapTrack = track;
        });
      }
    } catch (e) {
      // Comparison overlay is best-effort; the OCR text still shows.
    }

    // Load the saved per-event bitmaps for the paused-frame overlay.
    _bitmapIndex = [];
    _bitmapDirPath = null;
    try {
      final bitmapDir = await SubtitleOcr.bitmapDirForTrack(
        videoPath: _playerController.dataSource,
        track: track,
      );
      if (bitmapDir != null) {
        final indexFile = File('${bitmapDir.path}/index.json');
        if (indexFile.existsSync()) {
          _bitmapIndex = jsonDecode(indexFile.readAsStringSync());
          _bitmapDirPath = bitmapDir.path;
        }
      }
    } catch (e) {
      // Without an index the paused overlay is simply absent.
    }
  }

  /// Turn the native bitmap rendering back off (any non-OCR subtitle
  /// selection).
  Future<void> disableBitmapSubtitleTrack() async {
    if (_activeBitmapTrack == null) {
      return;
    }
    setState(() {
      _activeBitmapTrack = null;
    });
    _bitmapIndex = [];
    _bitmapDirPath = null;
    _pausedBitmapNotifier.value = null;
    try {
      await _playerController.setSpuTrack(-1);
    } catch (e) {
      // Best-effort as above.
    }
  }

  /// Show [subtitle]'s original bitmap from the saved store over the
  /// paused frame. Looked up 100 ms before the cue's end — safely
  /// inside the bitmap's own display window, which outlives the SRT
  /// cue by 50 ms.
  Future<void> showPausedBitmapForCue(Subtitle subtitle) async {
    // Sample just inside the cue's end: at an auto-pause boundary the
    // playhead is already past the cue.
    await showPausedBitmapAtMs(subtitle.end.inMilliseconds - 100);
  }

  /// Redraw the saved event bitmap covering [lookupMs], if any. Used
  /// by the auto-pause boundary path (via [showPausedBitmapForCue])
  /// and by ANY pause while a bitmap track is active: libVLC 3.6.x
  /// clears its SPU surface on pause even mid-cue (the fork-era
  /// libVLC kept it), so the overlay puts the bitmap back wherever
  /// the playhead stopped.
  Future<void> showPausedBitmapAtMs(int lookupMs) async {
    if (_bitmapIndex.isEmpty || _bitmapDirPath == null) {
      return;
    }
    final entry = _bitmapIndex.firstWhereOrNull(
        (e) => e['s'] <= lookupMs && lookupMs <= e['e']);
    if (entry == null) {
      return;
    }
    try {
      _pausedBitmapNotifier.value =
          File('$_bitmapDirPath/${entry['f']}').readAsBytesSync();
    } catch (e) {
      // Missing file: overlay simply absent for this cue.
    }
  }

  /// The paused-frame bitmap overlay, sitting above the subtitle text.
  Widget buildPausedBitmapOverlay() {
    return ValueListenableBuilder<Uint8List?>(
      valueListenable: _pausedBitmapNotifier,
      builder: (_, bytes, _) {
        if (bytes == null) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.bottomCenter,
          child: IgnorePointer(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 140),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.9,
                  maxHeight: MediaQuery.of(context).size.height * 0.25,
                ),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Yellow-on-black bordered flash, the style requested for OCR
  /// completion notices ([Fluttertoast.showToast] cannot draw borders).
  void showYellowFlash(String message) {
    final fToast = FToast()..init(context);
    fToast.showToast(
      gravity: ToastGravity.BOTTOM,
      toastDuration: const Duration(seconds: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.yellow, width: 2),
        ),
        child: Text(
          message,
          style: const TextStyle(color: Colors.yellow, fontSize: 14),
        ),
      ),
    );
  }

  /// Route ffmpeg statistics into the on-screen banner. [label] names
  /// the current pass; the percentage comes from the processed
  /// timestamp against the video duration when VLC knows it.
  void _trackFfmpegProgress(String label) {
    _subtitlePrepNotifier.value = '$label...';
    final int totalMs = _playerController.value.duration.inMilliseconds;
    FFmpegKitConfig.enableStatisticsCallback((statistics) {
      final int processedMs = statistics.getTime();
      if (totalMs > 0) {
        final int percent = (processedMs * 100 ~/ totalMs).clamp(0, 100);
        _subtitlePrepNotifier.value = '$label... $percent%';
      } else if (processedMs > 0) {
        _subtitlePrepNotifier.value =
            t.rd_progress_scanned(
                label: label,
                time:
                    '${processedMs ~/ 60000}:${((processedMs ~/ 1000) % 60).toString().padLeft(2, '0')}');
      }
    });
  }

  /// Stop routing ffmpeg statistics and hide the banner.
  void _clearFfmpegProgress() {
    FFmpegKitConfig.enableStatisticsCallback();
    _subtitlePrepNotifier.value = '';
  }

  /// This prepares the subtitles included with the video for use.
  void initialiseEmbeddedSubtitles(VlcPlayerController controller) async {
    if (controller.dataSourceType != DataSourceType.file) {
      // No ffmpeg pass for network sources — retire the "Loading
      // video..." pill from [initialisePlayer] here.
      _subtitlePrepNotifier.value = '';
      return;
    }
    appModel.isProcessingEmbeddedSubtitles = true;
    // Open paused: the user starts playback once subtitles (and the
    // persisted track selection) are ready, so the first cue never
    // renders with the wrong track.
    _holdOpenPaused = true;

    // Cheap ffprobe pass first: identify image-based tracks so the
    // subtitle picker can offer OCR for them.
    _imageSubtitleTracks =
        await SubtitleOcr.detectImageTracks(controller.dataSource);

    _trackFfmpegProgress(t.rd_scanning_embedded_subtitles);

    await SubtitleUtils.targetSubtitleFromVideo(
      file: File(controller.dataSource),
      language: appModel.targetLanguage,
      onItemComplete: (item) async {
        _subtitleItems.add(item);

        if (_subtitleItem.type == SubtitleItemType.noneSubtitle) {
          await item.controller.initial();

          _subtitleItem = item;
          _currentSubtitle.value = null;
          widget.source.clearCurrentSentence();
          refreshSubtitleWidget();
        }
        _subtitleItemNotifier.value = !_subtitleItemNotifier.value;
      },
    );

    await Future.delayed(const Duration(seconds: 2), () {});

    int embeddedTrackCount = await _playerController.getSpuTracksCount() ?? 0;

    _trackFfmpegProgress(t.rd_extracting_subtitle_tracks);
    await SubtitleUtils.subtitlesFromVideo(
      file: File(controller.dataSource),
      embeddedTrackCount: embeddedTrackCount,
      // Never attempt SRT extraction of image tracks — a wasted
      // full-file scan each; their bitmaps unpack only when OCR or the
      // comparison overlay actually needs them.
      skipIndexes:
          _imageSubtitleTracks.map((track) => track.subtitleOrdinal).toSet(),
      onItemComplete: (item) async {
        _subtitleItems.add(item);
        if (_subtitleItem.type == SubtitleItemType.noneSubtitle) {
          await item.controller.initial();
          _subtitleItem = item;
          _currentSubtitle.value = null;
          widget.source.clearCurrentSentence();
          refreshSubtitleWidget();
        }
        _subtitleItemNotifier.value = !_subtitleItemNotifier.value;
      },
    );

    // Restore saved secondary subtitle after all subtitles are loaded
    if (widget.item != null) {
      int savedSecondaryIndex = appModel.getSecondarySubtitleIndex(widget.item!);
      if (savedSecondaryIndex >= 0 && savedSecondaryIndex < _subtitleItems.length) {
        _secondarySubtitleItem = _subtitleItems[savedSecondaryIndex];
        if (!_secondarySubtitleItem.controller.initialized) {
          _secondarySubtitleItem.controller.initial();
        }
      }

      // Restore the saved primary subtitle selection, overriding the
      // first-loaded default. Matching is by stable item key, not list
      // index — the item order shifts between sessions.
      String savedKey = appModel.getSubtitleKey(widget.item!);
      if (savedKey == 'none') {
        _subtitleItem = _emptySubtitleItem;
        _currentSubtitle.value = null;
        refreshSubtitleWidget();
      } else if (savedKey.isNotEmpty) {
        SubtitleItem? savedItem = _subtitleItems
            .firstWhereOrNull((item) => subtitleItemKey(item) == savedKey);
        if (savedItem != null) {
          _subtitleItem = savedItem;
          if (!_subtitleItem.controller.initialized) {
            await _subtitleItem.controller.initial();
          }
          _currentSubtitle.value = null;
          refreshSubtitleWidget();
          // A restored OCR-sidecar selection restores the bitmap
          // comparison overlay of its own track with it.
          final restoredTrack = _imageSubtitleTracks.firstWhereOrNull(
              (track) =>
                  savedItem.metadata?.endsWith(track.sidecarSuffix) ??
                  false);
          if (restoredTrack != null) {
            enableBitmapSubtitleTrack(restoredTrack);
          }
        }
      }
    }

    _clearFfmpegProgress();
    appModel.isProcessingEmbeddedSubtitles = false;
  }

  /// This updates the media item to its new position and duration and also
  /// persists the change in media history.
  void updateHistory() async {
    if (source is PlayerNetworkStreamSource) {
      if (_positionNotifier.value.inMilliseconds != 0) {
        ReceiveIntent.setResult(
          kActivityResultOk,
          action: 'is.xyz.mpv.MPVActivity.result',
          data: {
            'position': _positionNotifier.value.inMilliseconds,
            'duration': _durationNotifier.value.inMilliseconds,
          },
        );
      }
    }

    if (!widget.useHistory) {
      return;
    }

    widget.item!.position = _positionNotifier.value.inSeconds;
    widget.item!.duration = _durationNotifier.value.inSeconds;

    if (widget.item!.position != 0) {
      appModel.updateMediaItem(widget.item!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardListener(
      focusNode: FocusNode(),
      autofocus: true,
      onKeyEvent: (event) async {
        // Letters typed into the inline subtitle editor bubble up here.
        if (event is KeyDownEvent && _editingSubtitle.value == null) {
          if (event.logicalKey == LogicalKeyboardKey.keyP) {
            await playPause();
          }
          if (event.logicalKey == LogicalKeyboardKey.keyB) {
            seekPrevSubtitle();
          }
          if (event.logicalKey == LogicalKeyboardKey.keyF) {
            seekNextSubtitle();
          }
        }
      },
      child: PopScope(
        canPop: false,
        // Semantic port of the old WillPopScope contract: the
        // per-page onWillPop() decides whether the route pops,
        // and may consume the back press (dictionary dismiss,
        // exit-media confirm, killOnPop shutdown) by returning
        // false.
        onPopInvokedWithResult: (didPop, result) async {
          if (didPop) {
            return;
          }
          final navigator = Navigator.of(context);
          if (await onWillPop() && mounted) {
            navigator.pop(result);
          }
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: Colors.black,
          body: buildBody(),
        ),
      ),
    );
  }

  /// This shows the loading indicator when uninitialised and shows
  /// the player once initialised.
  Widget buildBody() {
    if (!_playerInitialised) {
      initialisePlayer();
      // The status pill must ride on top of the pre-init black window
      // too — that phase is the longest wait on big files.
      return Stack(
        children: [
          buildLoading(),
          buildSubtitlePrepBanner(),
        ],
      );
    }

    Widget buildBuffering() {
      return ValueListenableBuilder<bool>(
        valueListenable: _bufferingNotifier,
        builder: (context, isBuffering, _) {
          if (isBuffering) {
            return buildLoading();
          } else {
            return const SizedBox.shrink();
          }
        },
      );
    }

    return Stack(
      alignment: Alignment.center,
      children: [
        buildPlayer(),
        buildGestureArea(),
        buildBlurWidget(),
        buildBuffering(),
        buildMenuArea(),
        buildSecondarySubtitleArea(),
        buildPausedBitmapOverlay(),
        buildSubtitleArea(),
        buildSubtitlePrepBanner(),
        buildCentralPlayPause(),
        Padding(
          padding: MediaQuery.of(context).orientation == Orientation.landscape
              ? Spacing.of(context).insets.horizontal.extraBig * 5
              : EdgeInsets.zero,
          child: MediaQuery.of(context).orientation == Orientation.landscape
              ? buildDictionary()
              : Padding(
                  padding: Spacing.of(context).insets.onlyTop.big,
                  child: buildDictionary(),
                ),
        ),
        buildTranscriptCover(),
      ],
    );
  }

  /// This renders the backing player.
  Widget buildPlayer() {
    return Container(
      alignment: Alignment.center,
      height: double.maxFinite,
      width: double.maxFinite,
      color: Colors.black,
      child: Center(
        child: Transform.scale(
          scale: appModel.isStretchToFill
              ? max(_playerController.value.aspectRatio,
                      MediaQuery.of(context).size.aspectRatio) /
                  min(_playerController.value.aspectRatio,
                      MediaQuery.of(context).size.aspectRatio)
              : 1,
          child: VlcPlayer(
            controller: _playerController,
            aspectRatio: _playerController.value.aspectRatio,
            placeholder: buildLoading(),
            virtualDisplay: false,
          ),
        ),
      ),
    );
  }

  /// This renders over the player to hide it if the transcript is set to be
  /// opaque.
  Widget buildTranscriptCover() {
    return MultiValueListenableBuilder(
      valueListenables: [
        _transcriptBackgroundNotifier,
        _transcriptOpenNotifier,
      ],
      builder: (context, transcriptOpen, _) {
        return Visibility(
          visible: _transcriptOpenNotifier.value &&
              _transcriptBackgroundNotifier.value,
          child: Container(
            alignment: Alignment.center,
            height: double.maxFinite,
            width: double.maxFinite,
            color: Colors.black,
          ),
        );
      },
    );
  }

  bool _dragHorizontal = false;
  bool _dragVertical = false;

  /// This enables gestures for repeating the current subtitle
  /// and for showing the transcript.
  Widget buildGestureArea() {
    return GestureDetector(
      child: buildScrubDetectors(),
      onTap: () {
        if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        }

        if (currentResult != null) {
          _selectableTextController.clearSelection();
          clearDictionaryResult();
          return;
        }

        toggleMenuVisibility();
      },
      onHorizontalDragStart: (details) {
        _dragHorizontal = false;
      },
      onHorizontalDragUpdate: (details) async {
        if (details.delta.dx.abs() > 20) {
          _dragHorizontal = true;
        }
      },
      onHorizontalDragEnd: (details) async {
        if (_dragHorizontal) {
          _dragHorizontal = false;
          repeatCurrentSubtitle();
        }
      },
      onVerticalDragStart: (details) {
        _dragVertical = false;
      },
      onVerticalDragUpdate: (details) async {
        if (details.delta.dy.abs() > 5) {
          _dragVertical = true;
        }
      },
      onVerticalDragEnd: (details) {
        if (_dragVertical) {
          _dragVertical = false;
          openTranscript();
        }
      },
    );
  }

  Future<void> repeatCurrentSubtitle() async {
    Subtitle? nearestSubtitle = getNearestSubtitle();

    _listeningSubtitle.value = nearestSubtitle;

    if (nearestSubtitle != null) {
      await _playerController.seekTo(nearestSubtitle.start - subtitleDelay);
      _bufferingNotifier.value = true;
    }
  }

  Future<void> replayCurrentSubtitle() async {
    Subtitle? nearestSubtitle = getNearestSubtitle();

    if (nearestSubtitle != null) {
      _replayEndPosition = nearestSubtitle.end;
      _playerController.setTime(nearestSubtitle.start.inMilliseconds);
      if (!_playerController.value.isPlaying) {
        await _playerController.play();
        _session.setActive(true);
      }
    }
  }

  Future<void> openTranscript() async {
    clearDictionaryResult();

    bool exporting = false;
    bool shouldResume = !_dialogSmartPaused;
    if (!appModel.isTranscriptPlayerMode) {
      await dialogSmartPause();
    }
    if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    await Future.delayed(const Duration(milliseconds: 5), () {});

    _transcriptOpenNotifier.value = true;

    _menuHideTimer?.cancel();
    _isMenuHidden.value = !_isMenuShownPermanent.value;

    try {
      await appModel.temporarilyDisableStatusBarHiding(action: () async {
        await Navigator.push(
          context,
          PageRouteBuilder(
            opaque: false,
            pageBuilder: (context, _, _) => PlayerTranscriptPage(
              title: widget.item!.title,
              subtitleController: _subtitleItem.controller,
              subtitles: _subtitleItem.controller.subtitles,
              currentSubtitle: _currentSubtitle,
              autoPauseNotifier: _autoPauseNotifier,
              subtitleOptions: _subtitleOptionsNotifier.value,
              controller: _playerController,
              nearestSubtitle: getNearestSubtitle(),
              playingNotifier: _playingNotifier,
              endedNotifier: _endedNotifier,
              transcriptBackgroundNotifier: _transcriptBackgroundNotifier,
              alignMode: false,
              onTap: (index) async {
                final navigator = Navigator.of(context);
                await Future.delayed(const Duration(milliseconds: 5), () {});
                if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
                  await SystemChrome.setEnabledSystemUIMode(
                      SystemUiMode.immersiveSticky);
                }
                navigator.pop();
                await _playerController.seekTo(
                    _subtitleItem.controller.subtitles[index].start -
                        subtitleDelay);
                _autoPauseNotifier.value = null;
                _bufferingNotifier.value = true;
                _listeningSubtitle.value =
                    _subtitleItem.controller.subtitles[index];

                if (_shadowingSubtitle.value != null) {
                  _shadowingSubtitle.value =
                      _subtitleItem.controller.subtitles[index];
                }

                if (!_playingNotifier.value) {
                  _playerController.play();
                }
              },
              onLongPress: (index) async {
                Navigator.pop(context);
                exporting = true;

                await exportMultipleSubtitles(index);
                if (shouldResume) {
                  await dialogSmartResume();
                }
              },
            ),
          ),
        );
      });
    } finally {
      (widget.source as PlayerMediaSource).clearTranscriptSubtitle();
      widget.source.setCurrentSentence(
        selection: JidoujishoTextSelection(
          text: _currentSubtitle.value?.data ?? '',
        ),
      );
      _transcriptOpenNotifier.value = false;
    }

    if (!exporting) {
      if (shouldResume) {
        await dialogSmartResume();
      }

      await Future.delayed(const Duration(milliseconds: 5), () {});
    }
  }

  /// This allows export of multiple subtitles as one sentence and
  /// for multiple images.
  Future<void> exportMultipleSubtitles(int selectedIndex) async {
    int maxSubtitles = 10;

    Subtitle? nearestSubtitle = getNearestSubtitle();
    if (nearestSubtitle == null) {
      return;
    }

    List<Subtitle> subtitles = _subtitleItem.controller.subtitles;
    List<Subtitle> selectedSubtitles = [];

    if (selectedIndex < nearestSubtitle.index - 1) {
      for (int i = selectedIndex; i <= nearestSubtitle.index - 1; i++) {
        selectedSubtitles.add(subtitles[i]);
        if (selectedSubtitles.length == maxSubtitles) {
          break;
        }
      }
    } else if (selectedIndex > nearestSubtitle.index - 1) {
      for (int i = nearestSubtitle.index - 1; i <= selectedIndex; i++) {
        selectedSubtitles.add(subtitles[i]);
        if (selectedSubtitles.length == maxSubtitles) {
          break;
        }
      }
    } else {
      selectedSubtitles.add(nearestSubtitle);
    }
    await openCardCreator(selectedSubtitles);
  }

  /// This allows the user to double tap to seek.
  Widget buildScrubDetectors() {
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onDoubleTap: () async {
              cancelHideTimer();

              await _playerController.seekTo(_positionNotifier.value -
                  Duration(milliseconds: appModel.doubleTapSeekDuration));
              _autoPauseNotifier.value = null;
              _autoPauseMemory = null;
              _bufferingNotifier.value = true;
              _listeningSubtitle.value = getNearestSubtitle();

              if (!_isMenuHidden.value) {
                _menuHideTimer = Timer(const Duration(seconds: 3), () {
                  if (_playingNotifier.value) {
                    // _isMenuHidden.value = true;
                    _isMenuHidden.value = !_isMenuShownPermanent.value;
                  }
                });
              }
            },
            child: const SizedBox.expand(
              child: ColoredBox(
                color: Colors.transparent,
              ),
            ),
          ),
        ),
        Expanded(
          child: GestureDetector(
            onDoubleTap: () async {
              cancelHideTimer();

              await _playerController.seekTo(_positionNotifier.value +
                  Duration(milliseconds: appModel.doubleTapSeekDuration));
              _autoPauseNotifier.value = null;
              _autoPauseMemory = null;
              _bufferingNotifier.value = true;
              _listeningSubtitle.value = getNearestSubtitle();

              if (!_isMenuHidden.value) {
                _menuHideTimer = Timer(const Duration(seconds: 3), () {
                  if (_playingNotifier.value) {
                    // _isMenuHidden.value = true;
                    _isMenuHidden.value = !_isMenuShownPermanent.value;
                  }
                });
              }
            },
            child: const SizedBox.expand(
              child: ColoredBox(
                color: Colors.transparent,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// This renders the blur widget that can be used to mask
  /// burned in subtitles.
  Widget buildBlurWidget() {
    return ResizeableWidget(
      notifier: _blurOptionsNotifier,
    );
  }

  /// This affects the visibility of the bottom menu depending
  /// on the state of the menu timeout.
  Widget buildMenuArea() {
    return Align(
      alignment: Alignment.topCenter,
      child: ValueListenableBuilder<bool>(
        valueListenable: _isMenuHidden,
        builder: (context, value, _) {
          return AnimatedOpacity(
            opacity: _isMenuHidden.value ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 200),
            child: buildMenuContent(),
          );
        },
      ),
    );
  }

  /// This arranges the contents of the bottom menu.
  Widget buildMenuContent() {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        height: _menuHeight,
        color: theme.cardColor.withValues(alpha: 0.8),
        child: GestureDetector(
          onTap: toggleMenuVisibility,
          child: AbsorbPointer(
            absorbing: _isMenuHidden.value,
            child: Row(
              children: [
                const Space.small(),
                buildPrevSubtitleSeekButton(),
                buildReplaySubtitleButton(),
                buildPlayButton(),
                buildNextSubtitleSeekButton(),
                buildDurationAndPosition(),
                buildSlider(),
                buildAudioSubtitlesButton(),
                buildOptionsButton(),
                const Space.small(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// This shows the Fast Rewind button in the bottomleft of the screen.
  Widget buildPrevSubtitleSeekButton() {
    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.fast_rewind,
        tooltip: t.seek_control,
        onTap: () async {
          seekPrevSubtitle();
        },
      ),
    );
  }

  /// This shows the Replay Current Subtitle button.
  Widget buildReplaySubtitleButton() {
    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.replay,
        tooltip: t.replay_subtitle,
        onTap: () async {
          replayCurrentSubtitle();
        },
      ),
    );
  }

  /// This shows the Fast Forward button in the bottomleft of the screen.
  Widget buildNextSubtitleSeekButton() {
    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.fast_forward,
        tooltip: t.seek_control,
        onTap: () async {
          seekNextSubtitle();
        },
      ),
    );
  }

  /// This shows the play/pause button in the bottomleft of the screen.
  Widget buildPlayButton() {
    return MultiValueListenableBuilder(
      valueListenables: [
        _playingNotifier,
        _endedNotifier,
      ],
      builder: (context, values, _) {
        bool playing = values.elementAt(0);
        bool ended = values.elementAt(1);

        return Material(
          color: Colors.transparent,
          child: JidoujishoIconButton(
            size: 24,
            icon: ended
                ? Icons.replay
                : playing
                    ? Icons.pause
                    : Icons.play_arrow,
            tooltip: ended
                ? t.replay
                : playing
                    ? t.pause
                    : t.play,
            onTap: () async {
              await playPause();
            },
          ),
        );
      },
    );
  }

  /// This gets the icon for the central play/pause button.
  Widget getCentralIcon() {
    if (_playerController.value.isEnded) {
      return const Icon(Icons.replay, size: 32);
    } else {
      if (!_playerController.value.isInitialized) {
        return const Icon(Icons.play_arrow, color: Colors.transparent);
      }

      if (!_playerController.value.isPlaying) {
        return const Icon(Icons.play_arrow);
      }

      return AnimatedIcon(
        icon: AnimatedIcons.play_pause,
        progress: _playPauseAnimationController,
        size: 32,
      );
    }
  }

  /// Shows when the player is paused, and can be used to play/pause the player.
  Widget buildCentralPlayPause() {
    return MultiValueListenableBuilder(
      valueListenables: [
        _playingNotifier,
        _endedNotifier,
        _transcriptOpenNotifier,
      ],
      builder: (context, values, _) {
        bool playing = values.elementAt(0);
        bool ended = values.elementAt(1);
        bool transcriptOpen = values.elementAt(2);

        if (transcriptOpen) {
          return const SizedBox.shrink();
        }

        return Center(
          child: AnimatedOpacity(
            opacity: _unhideDuringInitFlag && (!playing || ended) ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 300),
            child: GestureDetector(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(48),
                ),
                child: Padding(
                  padding: Spacing.of(context).insets.all.normal,
                  child: IconButton(
                    icon: getCentralIcon(),
                    onPressed: () async {
                      await playPause();
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Shows current position and duration.
  Widget buildDurationAndPosition() {
    return MultiValueListenableBuilder(
      valueListenables: [
        _durationNotifier,
        _positionNotifier,
        _endedNotifier,
        _shadowingSubtitle,
      ],
      builder: (context, values, _) {
        Duration duration = values.elementAt(0);
        Duration position = values.elementAt(1);
        bool isEnded = values.elementAt(2);
        Subtitle? shadowingSubtitle = values.elementAt(3);

        if (duration == Duration.zero) {
          return const SizedBox.shrink();
        }

        String getPositionText() {
          if (isEnded && shadowingSubtitle == null) {
            position = duration;
          }

          return JidoujishoTimeFormat.getVideoDurationText(position).trim();
        }

        String getDurationText() {
          Duration allowance = audioAllowance;
          if (allowance == Duration.zero &&
              _subtitleItem.controller.subtitles.isEmpty) {
            allowance = const Duration(seconds: 5);
          }

          if (shadowingSubtitle != null) {
            duration = shadowingSubtitle.end + subtitleDelay + allowance;
          }

          return JidoujishoTimeFormat.getVideoDurationText(duration).trim();
        }

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: setShadowingSubtitle,
            child: Tooltip(
              message: t.shadowing_mode,
              child: Container(
                alignment: Alignment.center,
                height: _menuHeight,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '${getPositionText()} / ${getDurationText()}',
                  style: TextStyle(
                    color: (shadowingSubtitle != null)
                        ? Colors.red
                        : appModel.isDarkMode
                            ? Color(appModel.darkThemeTextColor)
                            : Colors.black,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  bool _sliderBeingDragged = false;

  /// Shows the slider representing duration and position.
  Widget buildSlider() {
    return MultiValueListenableBuilder(
      valueListenables: [
        _durationNotifier,
        _positionNotifier,
        _endedNotifier,
      ],
      builder: (context, values, _) {
        Duration duration = values.elementAt(0);
        Duration position = values.elementAt(1);
        bool isEnded = values.elementAt(2);

        bool validPosition = duration.compareTo(position) >= 0;
        double sliderValue = validPosition ? position.inSeconds.toDouble() : 0;

        if (isEnded) {
          sliderValue = 1;
        }

        return Expanded(
          child: Slider(
            activeColor: Theme.of(context).colorScheme.primary,
            inactiveColor: Theme.of(context).unselectedWidgetColor,
            value: sliderValue,
            max: (!validPosition || isEnded)
                ? 1.0
                : _playerController.value.duration.inSeconds.toDouble(),
            onChangeStart: (value) {
              _dialogSmartPaused = false;
              _dialogSmartFocusFlag = false;
              _sliderBeingDragged = true;

              cancelHideTimer();
            },
            onChangeEnd: (value) {
              if (!_isMenuHidden.value) {
                _menuHideTimer = Timer(const Duration(seconds: 3), () {
                  if (_playingNotifier.value) {
                    // _isMenuHidden.value = true;
                    _isMenuHidden.value = !_isMenuShownPermanent.value;
                  }
                });
              }
              _sliderBeingDragged = false;
              _bufferingNotifier.value = true;
            },
            onChanged: validPosition
                ? (progress) {
                    cancelHideTimer();

                    sliderValue = progress.floor().toDouble();
                    _playerController.setTime(sliderValue.toInt() * 1000);
                    _listeningSubtitle.value = getNearestSubtitle();
                    _autoPauseNotifier.value = null;
                    _autoPauseMemory = null;
                  }
                : null,
          ),
        );
      },
    );
  }

  /// This builds the source-specific button.
  Widget buildSourceButton() {
    MediaSource source = widget.item!.getMediaSource(appModel: appModel);
    if (source is PlayerLocalMediaSource) {
      return buildPickVideoFileButton();
    } else if (source is PlayerYoutubeSource) {
      return Row(
        children: [
          buildCommentsButton(),
          buildChangeQualityButton(),
        ],
      );
    }
    return const SizedBox.shrink();
  }

  Widget buildPickVideoFileButton() {
    PlayerLocalMediaSource source = widget.item!
        .getMediaSource(appModel: appModel) as PlayerLocalMediaSource;

    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.perm_media,
        tooltip: t.pick_video_file,
        onTap: () async {
          bool shouldResume = !_dialogSmartPaused;
          dialogSmartPause();
          if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
          }
          await Future.delayed(const Duration(milliseconds: 5), () {});
          if (context.mounted) {
            await source.pickVideoFile(
              appModel: appModel,
              context: context,
              ref: ref,
              pushReplacement: true,
              onFileSelected: (path) async {
                await _playerController.stop();
              },
            );
          }

          if (mounted) {
            await Future.delayed(const Duration(milliseconds: 5), () {});
            if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.immersiveSticky);
            }

            if (shouldResume) {
              await dialogSmartResume();
            }
          }
        },
      ),
    );
  }

  Widget buildChangeQualityButton() {
    PlayerYoutubeSource source =
        widget.item!.getMediaSource(appModel: appModel) as PlayerYoutubeSource;

    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.video_settings,
        tooltip: t.change_quality,
        onTap: () async {
          StreamManifest manifest = source.getStreamManifest(widget.item!);

          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            useRootNavigator: true,
            builder: (context) => JidoujishoBottomSheet(
              options: getQualityOptions(
                manifest: manifest,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget buildCommentsButton() {
    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.comment_outlined,
        tooltip: t.comments,
        onTap: () async {
          clearDictionaryResult();

          await dialogSmartPause();
          if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
          }
          await Future.delayed(const Duration(milliseconds: 5), () {});

          try {
            widget.source.setShouldGenerateAudio(value: false);

            await appModel.temporarilyDisableStatusBarHiding(action: () async {
              await Navigator.of(context).push(
                PageRouteBuilder(
                  opaque: false,
                  pageBuilder: (context, _, _) =>
                      PlayerCommentsPage(videoUrl: widget.item!.uniqueKey),
                  settings: RouteSettings(
                    name: (PlayerCommentsPage).toString(),
                  ),
                ),
              );
            });
          } finally {
            widget.source.setShouldGenerateAudio(value: true);
            widget.source.setCurrentSentence(
              selection: JidoujishoTextSelection(
                text: _currentSubtitle.value?.data ?? '',
              ),
            );
          }

          await Future.delayed(const Duration(milliseconds: 5), () {});
          if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
            await SystemChrome.setEnabledSystemUIMode(
                SystemUiMode.immersiveSticky);
          }
          await dialogSmartResume();
        },
      ),
    );
  }

  List<JidoujishoBottomSheetOption> getQualityOptions({
    required StreamManifest manifest,
  }) {
    PlayerYoutubeSource source =
        widget.item!.getMediaSource(appModel: appModel) as PlayerYoutubeSource;

    List<JidoujishoBottomSheetOption> options = [];

    List<VideoQuality> qualities = source.getVideoQualities(manifest);

    for (VideoQuality quality in qualities) {
      String currentQualityVideoUrl = source.getVideoUrlForQuality(
        manifest: manifest,
        quality: quality,
      );
      bool active = currentQualityVideoUrl == _playerController.dataSource;

      JidoujishoBottomSheetOption option = JidoujishoBottomSheetOption(
        label: quality.label,
        icon: quality.icon,
        active: currentQualityVideoUrl == _playerController.dataSource,
        action: () async {
          source.setPreferredQuality(quality);

          if (!active) {
            await _playerController.stop();

            appModel.openMedia(
              mediaSource: source,
              ref: ref,
              item: widget.item,
              pushReplacement: true,
            );
          }
        },
      );

      options.add(option);
    }

    return options;
  }

  /// This is the second bottomrightmost button in the menu.
  Widget buildAudioSubtitlesButton() {
    JidoujishoBottomSheetOption audioOption = JidoujishoBottomSheetOption(
      label: t.player_option_select_audio,
      opens: true,
      icon: Icons.music_note_outlined,
      action: () async {
        Map<int, String> audioEmbeddedTracks =
            await _playerController.getAudioTracks();
        int audioTrack = await _playerController.getAudioTrack() ?? 0;
        if (context.mounted) {
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            useRootNavigator: true,
            builder: (_) => JidoujishoBottomSheet(
              options: getAudioDialogOptions(
                  embeddedTracks: audioEmbeddedTracks, audioTrack: audioTrack),
            ),
          );
        }
      },
    );
    List<JidoujishoBottomSheetOption> options = [];
    MediaSource source = widget.item!.getMediaSource(appModel: appModel);
    if (source is! PlayerYoutubeSource) {
      options.add(audioOption);
    }

    options.addAll([
      JidoujishoBottomSheetOption(
        label: t.player_option_select_subtitle,
        opens: true,
        icon: Icons.subtitles_outlined,
        action: () async {
          Map<int, String> subtitleEmbeddedTracks =
              await _playerController.getSpuTracks();

          if (source is PlayerNetworkStreamSource) {
            Fluttertoast.showToast(msg: t.network_subtitles_warning);
          }
          if (context.mounted) {
            await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              elevation: 0,
              useRootNavigator: true,
              builder: (_) => ValueListenableBuilder(
                valueListenable: _subtitleItemNotifier,
                builder: (_, _, child) {
                  return JidoujishoBottomSheet(
                    scrollToExtent: false,
                    options: getSubtitleDialogOptions(subtitleEmbeddedTracks),
                  );
                },
              ),
            );
          }

          refreshSubtitleWidget();
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_select_secondary_subtitle,
        opens: true,
        icon: Icons.subtitles,
        action: () async {
          Map<int, String> subtitleEmbeddedTracks =
              await _playerController.getSpuTracks();

          if (context.mounted) {
            await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              elevation: 0,
              useRootNavigator: true,
              builder: (_) => ValueListenableBuilder(
                valueListenable: _subtitleItemNotifier,
                builder: (_, _, child) {
                  return JidoujishoBottomSheet(
                    scrollToExtent: false,
                    options: getSecondarySubtitleDialogOptions(subtitleEmbeddedTracks),
                  );
                },
              ),
            );
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_align_subtitle_transcript,
        opens: true,
        icon: Icons.timer,
        action: () async {
          final navigator = Navigator.of(context);
          clearDictionaryResult();

          bool shouldResume = !_dialogSmartPaused;

          await dialogSmartPause();
          if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
          }
          await Future.delayed(const Duration(milliseconds: 5), () {});

          _transcriptOpenNotifier.value = true;

          await navigator.push(
            PageRouteBuilder(
              opaque: false,
              pageBuilder: (context, _, _) => PlayerTranscriptPage(
                title: widget.item!.title,
                subtitles: _subtitleItem.controller.subtitles,
                subtitleController: _subtitleItem.controller,
                controller: _playerController,
                autoPauseNotifier: _autoPauseNotifier,
                playingNotifier: _playingNotifier,
                endedNotifier: _endedNotifier,
                nearestSubtitle: getNearestSubtitle(),
                currentSubtitle: _currentSubtitle,
                subtitleOptions: _subtitleOptionsNotifier.value,
                transcriptBackgroundNotifier: _transcriptBackgroundNotifier,
                alignMode: true,
                onTap: (index) async {
                  Navigator.pop(context);
                  Subtitle subtitle = _subtitleItem.controller.subtitles[index];

                  _subtitleOptionsNotifier.value.subtitleDelay =
                      subtitle.start.inMilliseconds -
                          _positionNotifier.value.inMilliseconds;
                  Fluttertoast.showToast(
                    msg: t.subtitle_delay_set(
                        ms: _subtitleOptionsNotifier.value.subtitleDelay),
                  );

                  refreshSubtitleWidget();
                },
                onLongPress: (index) async {
                  Navigator.pop(context);
                  Subtitle subtitle = _subtitleItem.controller.subtitles[index];

                  _subtitleOptionsNotifier.value.subtitleDelay =
                      subtitle.start.inMilliseconds -
                          _positionNotifier.value.inMilliseconds;
                  Fluttertoast.showToast(
                    msg: t.subtitle_delay_set(
                        ms: _subtitleOptionsNotifier.value.subtitleDelay),
                  );

                  refreshSubtitleWidget();
                },
              ),
            ),
          );

          _transcriptOpenNotifier.value = false;

          await Future.delayed(const Duration(milliseconds: 5), () {});
          if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
            await SystemChrome.setEnabledSystemUIMode(
                SystemUiMode.immersiveSticky);
          }

          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.seek_control,
        opens: true,
        icon: Icons.swipe_left,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            await showDialog(
              context: context,
              builder: (context) => SubtitleSeekDialogPage(
                playerController: _playerController,
                subtitleOptionsNotifier: _subtitleOptionsNotifier,
                positionNotifier: _positionNotifier,
                currentSubtitle: _currentSubtitle,
                durationNotifier: _durationNotifier,
                endedNotifier: _endedNotifier,
                autoPauseNotifier: _autoPauseNotifier,
              ),
            );
          }

          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_subtitle_appearance,
        opens: true,
        icon: Icons.text_fields,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            await showDialog(
              context: context,
              builder: (context) => SubtitleOptionsDialogPage(
                notifier: _subtitleOptionsNotifier,
              ),
            );
          }

          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_secondary_subtitle_appearance,
        opens: true,
        icon: Icons.text_fields_outlined,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            await showDialog(
              context: context,
              builder: (context) => SecondarySubtitleOptionsDialogPage(
                notifier: _secondarySubtitleOptionsNotifier,
              ),
            );
          }

          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_dictionary_font_color,
        opens: true,
        icon: Icons.format_color_text,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            Color newColor = Color(appModel.dictionaryFontColor);
            await showDialog(
              context: context,
              builder: (context) => PillDialog(
                content: SingleChildScrollView(
                  child: ColorPicker(
                    pickerColor: Color(appModel.dictionaryFontColor),
                    paletteType: PaletteType.hueWheel,
                    onColorChanged: (value) {
                      newColor = value;
                    },
                  ),
                ),
                actions: [
                  TextButton(
                    child: Text(t.dialog_save),
                    onPressed: () {
                      appModel.setDictionaryFontColor(newColor.toARGB32());
                      applyDictionaryFontColor();
                      Navigator.of(context).pop();
                    },
                  ),
                  TextButton(
                    child: Text(t.dialog_cancel),
                    onPressed: () {
                      Navigator.of(context).pop();
                    },
                  ),
                ],
              ),
            );
          }
          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_dictionary_heading_size,
        opens: true,
        icon: Icons.title,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            TextEditingController sizeController = TextEditingController(
                text: appModel.dictionaryHeadingFontSize.toString());
            await showDialog(
              context: context,
              builder: (context) => PillDialog(
                content: TextField(
                  controller: sizeController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    labelText: t.player_option_dictionary_heading_size,
                    suffixText: t.unit_pixels,
                  ),
                ),
                actions: [
                  TextButton(
                    child: Text(t.dialog_save),
                    onPressed: () {
                      double? newSize = double.tryParse(sizeController.text);
                      if (newSize != null && newSize > 0) {
                        appModel.setDictionaryHeadingFontSize(newSize);
                      }
                      Navigator.of(context).pop();
                    },
                  ),
                  TextButton(
                    child: Text(t.dialog_cancel),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            );
          }
          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_dictionary_entry_size,
        opens: true,
        icon: Icons.text_fields,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            TextEditingController sizeController = TextEditingController(
                text: appModel.dictionaryFontSize.toString());
            await showDialog(
              context: context,
              builder: (context) => PillDialog(
                content: TextField(
                  controller: sizeController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    labelText: t.player_option_dictionary_entry_size,
                    suffixText: t.unit_pixels,
                  ),
                ),
                actions: [
                  TextButton(
                    child: Text(t.dialog_save),
                    onPressed: () {
                      double? newSize = double.tryParse(sizeController.text);
                      if (newSize != null && newSize > 0) {
                        appModel.setDictionaryFontSize(newSize);
                      }
                      Navigator.of(context).pop();
                    },
                  ),
                  TextButton(
                    child: Text(t.dialog_cancel),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            );
          }
          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_blur_preferences,
        opens: true,
        icon: Icons.blur_circular_sharp,
        action: () async {
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            useRootNavigator: true,
            builder: (context) => JidoujishoBottomSheet(
              options: getBlurOptions(),
            ),
          );
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_load_subtitles,
        opens: true,
        icon: Icons.upload_file,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          await importExternalSubtitle();
          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.rd_ocr_image_subtitles,
        opens: true,
        icon: Icons.document_scanner,
        action: () async {
          await dialogSmartPause();
          await ocrImageSubtitles();
          // Deliberately no auto-resume: the OCR pass takes minutes and
          // the user decides when to continue watching.
        },
      ),
    ]);

    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.queue_music_outlined,
        tooltip: t.audio_subtitles,
        onTap: () async {
          if (await _playerController.getAudioTracksCount() == 0) {
            options.remove(audioOption);
          }
          if (context.mounted) {
            await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              elevation: 0,
              useRootNavigator: true,
              builder: (_) => JidoujishoBottomSheet(
                options: options,
              ),
            );
          }
        },
      ),
    );
  }

  /// These options are shown when having selected to view the
  /// blur widget options.
  List<JidoujishoBottomSheetOption> getBlurOptions() {
    List<JidoujishoBottomSheetOption> options = [
      JidoujishoBottomSheetOption(
        label: t.player_option_blur_use,
        toggle: true,
        active: appModel.blurOptions.visible,
        icon: appModel.blurOptions.visible
            ? Icons.blur_on_outlined
            : Icons.blur_off_outlined,
        action: () async {
          BlurOptions options = appModel.blurOptions;
          options.visible = !options.visible;
          appModel.setBlurOptions(options);
          _blurOptionsNotifier.value = options;
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_blur_options,
        opens: true,
        icon: Icons.blur_circular_sharp,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            await showDialog(
              context: context,
              builder: (context) => const BlurOptionsDialogPage(),
            );
          }
          _blurOptionsNotifier.value = appModel.blurOptions;
          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_blur_reset,
        icon: Icons.timer_sharp,
        action: () async {
          BlurOptions options = appModel.blurOptions;
          options.left = -1;
          options.top = -1;
          options.width = 200;
          options.height = 200;

          appModel.setBlurOptions(options);
          _blurOptionsNotifier.value = options;
        },
      ),
    ];

    return options;
  }

  /// This lists all the current available audio tracks.
  List<JidoujishoBottomSheetOption> getAudioDialogOptions({
    required Map<int, String> embeddedTracks,
    required int audioTrack,
  }) {
    List<JidoujishoBottomSheetOption> options = [];

    embeddedTracks.forEach((index, label) {
      JidoujishoBottomSheetOption option = JidoujishoBottomSheetOption(
        label: '${t.player_option_audio} - $label',
        icon: Icons.music_note_outlined,
        active: audioTrack == index,
        action: () async {
          await _playerController.setAudioTrack(index);
        },
      );

      options.add(option);
    });

    return options;
  }

  /// This appropriately labels a given subtitle item.
  String getSubtitleLabel({
    required SubtitleItem item,
    required Map<int, String> embeddedTracks,
  }) {
    switch (item.type) {
      case SubtitleItemType.externalSubtitle:
        if (item.metadata != null) {
          return '${t.player_option_subtitle} - ${t.player_option_subtitle_external} [${item.metadata}]';
        } else {
          return '${t.player_option_subtitle} - ${t.player_option_subtitle_external}';
        }
      case SubtitleItemType.embeddedSubtitle:
        if (item.index != null) {
          return '${t.player_option_subtitle} - ${embeddedTracks.values.toList()[item.index!]}';
        } else {
          return '${t.player_option_subtitle} - ${t.default_option}';
        }
      case SubtitleItemType.webSubtitle:
        if (item.metadata != null) {
          return '${t.player_option_subtitle} - ${item.metadata}';
        } else {
          return t.player_option_subtitle;
        }
      case SubtitleItemType.noneSubtitle:
        return '${t.player_option_subtitle} - ${t.player_option_subtitle_none}';
    }
  }

  /// The OCR sidecar item belonging to [track], if loaded — matched by
  /// the per-track suffix (`.ocr-sN-lang.srt`) in the item metadata.
  SubtitleItem? ocrSubtitleItemForTrack(ImageSubtitleTrack track) =>
      _subtitleItems.firstWhereOrNull((item) =>
          item.type == SubtitleItemType.externalSubtitle &&
          (item.metadata?.endsWith(track.sidecarSuffix) ?? false));

  /// Whether [item] is any image track's OCR sidecar.
  bool isOcrSubtitleItem(SubtitleItem item) =>
      item.type == SubtitleItemType.externalSubtitle &&
      _imageSubtitleTracks.any((track) =>
          item.metadata?.endsWith(track.sidecarSuffix) ?? false);

  /// A stable descriptor for a subtitle item, safe to persist across
  /// sessions (unlike a list index, whose order shifts as sidecars
  /// appear between opens).
  String subtitleItemKey(SubtitleItem item) {
    if (item == _emptySubtitleItem ||
        item.type == SubtitleItemType.noneSubtitle) {
      return 'none';
    }
    if (item.type == SubtitleItemType.embeddedSubtitle) {
      return 'embedded:${item.index ?? -1}';
    }
    return '${item.type.name}:${item.metadata ?? item.source ?? ''}';
  }

  /// Persist the current primary subtitle selection for this video so
  /// it is restored on reopen ('none' records a deliberate "None").
  void persistSubtitleSelection() {
    if (widget.item == null) {
      return;
    }
    appModel.setSubtitleKey(widget.item!, subtitleItemKey(_subtitleItem));
  }

  /// The image track backing an embedded [item], if any — both sides
  /// use the ffmpeg/ffprobe subtitle-stream ordinal.
  ImageSubtitleTrack? _imageTrackForItem(SubtitleItem item) {
    if (item.type != SubtitleItemType.embeddedSubtitle ||
        item.index == null) {
      return null;
    }
    return _imageSubtitleTracks
        .firstWhereOrNull((track) => track.subtitleOrdinal == item.index);
  }

  /// The subtitle-picker line for an image-based track. Before OCR it
  /// explains what to do and tapping it starts the OCR run; after, it
  /// shows a green tick and selects that track's own generated sidecar.
  JidoujishoBottomSheetOption getImageTrackOption(ImageSubtitleTrack track) {
    final ocrItem = ocrSubtitleItemForTrack(track);
    if (ocrItem == null) {
      return JidoujishoBottomSheetOption(
        label: '${t.player_option_subtitle} - ${track.label} '
            '${t.rd_subtitle_run_ocr}',
        icon: Icons.document_scanner,
        action: () => ocrImageSubtitleTrack(track),
      );
    }
    return JidoujishoBottomSheetOption(
      label: '${t.player_option_subtitle} - ${track.label} ✓ ${t.rd_subtitle_ocred}',
      icon: Icons.check_circle,
      iconColor: Colors.green,
      active: _subtitleItem == ocrItem,
      action: () {
        _subtitleItem = ocrItem;
        if (!_subtitleItem.controller.initialized) {
          _subtitleItem.controller.initial();
        }
        _currentSubtitle.value = null;
        widget.source.clearCurrentSentence();
        refreshSubtitleWidget();
        persistSubtitleSelection();
        // Render the original bitmaps under the OCR'd text so
        // recognition errors are visible at a glance.
        enableBitmapSubtitleTrack(track);
      },
    );
  }

  /// This lists all the current available subtitles.
  List<JidoujishoBottomSheetOption> getSubtitleDialogOptions(
      Map<int, String> embeddedTracks) {
    List<JidoujishoBottomSheetOption> options = [];
    for (SubtitleItem item in _subtitleItems) {
      // An embedded item backed by an image track is a dead entry (its
      // ffmpeg SRT extraction produced nothing) — replace it with the
      // OCR affordance line.
      final imageTrack = _imageTrackForItem(item);
      if (imageTrack != null) {
        options.add(getImageTrackOption(imageTrack));
        continue;
      }

      // A track's own sidecar line is redundant — its image-track line
      // represents it (as "✓ OCRed"). Legacy `.ocr.srt` sidecars from
      // before per-track naming don't match any track and stay listed
      // as plain external subtitles.
      if (isOcrSubtitleItem(item)) {
        continue;
      }

      JidoujishoBottomSheetOption option = JidoujishoBottomSheetOption(
        label: getSubtitleLabel(item: item, embeddedTracks: embeddedTracks),
        icon: Icons.subtitles_outlined,
        active: _subtitleItem == item,
        action: () {
          _subtitleItem = item;
          if (!_subtitleItem.controller.initialized) {
            _subtitleItem.controller.initial();
          }
          _currentSubtitle.value = null;
          widget.source.clearCurrentSentence();
          refreshSubtitleWidget();
          persistSubtitleSelection();
          disableBitmapSubtitleTrack();
        },
      );

      options.add(option);
    }

    // Image tracks with no embedded item at all (e.g. the per-track
    // extraction loop never reached them) still deserve a line.
    final coveredOrdinals = _subtitleItems
        .where((item) =>
            item.type == SubtitleItemType.embeddedSubtitle &&
            item.index != null)
        .map((item) => item.index)
        .toSet();
    for (final track in _imageSubtitleTracks) {
      if (!coveredOrdinals.contains(track.subtitleOrdinal)) {
        options.add(getImageTrackOption(track));
      }
    }

    options.add(
      JidoujishoBottomSheetOption(
        label: getSubtitleLabel(
            item: _emptySubtitleItem, embeddedTracks: embeddedTracks),
        icon: Icons.subtitles_off_outlined,
        active: _subtitleItem == _emptySubtitleItem,
        action: () {
          _subtitleItem = _emptySubtitleItem;
          _currentSubtitle.value = null;
          widget.source.clearCurrentSentence();
          refreshSubtitleWidget();
          persistSubtitleSelection();
          disableBitmapSubtitleTrack();
        },
      ),
    );

    return options;
  }

  List<JidoujishoBottomSheetOption> getSecondarySubtitleDialogOptions(
      Map<int, String> embeddedTracks) {
    List<JidoujishoBottomSheetOption> options = [];
    for (SubtitleItem item in _subtitleItems) {
      JidoujishoBottomSheetOption option = JidoujishoBottomSheetOption(
        label: getSubtitleLabel(item: item, embeddedTracks: embeddedTracks),
        icon: Icons.subtitles,
        active: _secondarySubtitleItem == item,
        action: () {
          _secondarySubtitleItem = item;
          if (!_secondarySubtitleItem.controller.initialized) {
            _secondarySubtitleItem.controller.initial();
          }
          _currentSecondarySubtitle.value = null;
          if (widget.item != null) {
            appModel.setSecondarySubtitleIndex(widget.item!, _subtitleItems.indexOf(item));
          }
        },
      );

      options.add(option);
    }

    options.add(
      JidoujishoBottomSheetOption(
        label: getSubtitleLabel(
            item: _emptySubtitleItem, embeddedTracks: embeddedTracks),
        icon: Icons.subtitles_off_outlined,
        active: _secondarySubtitleItem == _emptySubtitleItem,
        action: () {
          _secondarySubtitleItem = _emptySubtitleItem;
          _currentSecondarySubtitle.value = null;
          if (widget.item != null) {
            appModel.setSecondarySubtitleIndex(widget.item!, -1);
          }
        },
      ),
    );

    return options;
  }

  /// This is the bottomrightmost button in the menu.
  Widget buildOptionsButton() {
    return Material(
      color: Colors.transparent,
      child: JidoujishoIconButton(
        size: 24,
        icon: Icons.more_vert,
        tooltip: t.show_options,
        onTap: () async {
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            useRootNavigator: true,
            builder: (context) => JidoujishoBottomSheet(
              options: getOptions(),
            ),
          );
        },
      ),
    );
  }

  /// List of options when changing orientation mode.
  List<JidoujishoBottomSheetOption> getOrientationOptions() {
    return [
      JidoujishoBottomSheetOption(
        label: t.orientation_auto,
        icon: Icons.screen_rotation,
        active: appModel.playerOrientationMode == 'auto',
        action: () async {
          appModel.setPlayerOrientationMode('auto');
          await _playerController.stop();
          await appModel.openMedia(
            ref: ref,
            mediaSource: widget.source,
            pushReplacement: true,
            item: widget.item!.copyWith(
              position: _positionNotifier.value.inSeconds,
              duration: _durationNotifier.value.inSeconds,
            ),
          );
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.orientation_landscape,
        icon: Icons.stay_current_landscape,
        active: appModel.playerOrientationMode == 'landscape',
        action: () async {
          appModel.setPlayerOrientationMode('landscape');
          await _playerController.stop();
          await appModel.openMedia(
            ref: ref,
            mediaSource: widget.source,
            pushReplacement: true,
            item: widget.item!.copyWith(
              position: _positionNotifier.value.inSeconds,
              duration: _durationNotifier.value.inSeconds,
            ),
          );
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.orientation_portrait,
        icon: Icons.stay_current_portrait,
        active: appModel.playerOrientationMode == 'portrait',
        action: () async {
          appModel.setPlayerOrientationMode('portrait');
          await _playerController.stop();
          await appModel.openMedia(
            ref: ref,
            mediaSource: widget.source,
            pushReplacement: true,
            item: widget.item!.copyWith(
              position: _positionNotifier.value.inSeconds,
              duration: _durationNotifier.value.inSeconds,
            ),
          );
        },
      ),
    ];
  }

  /// List of options when changing playback modes.
  List<JidoujishoBottomSheetOption> getPlaybackModeOptions() {
    Map<PlaybackMode, String> playbackModeByLabel = {
      PlaybackMode.normalPlayback: t.playback_normal,
      PlaybackMode.condensedPlayback: t.playback_condensed,
      PlaybackMode.autoPausePlayback: t.playback_auto_pause,
    };

    Map<PlaybackMode, IconData> playbackModeByIcon = {
      PlaybackMode.normalPlayback: Icons.play_arrow,
      PlaybackMode.condensedPlayback: Icons.skip_next,
      PlaybackMode.autoPausePlayback: Icons.pause,
    };

    return [
      ...PlaybackMode.values.map(
        (mode) => JidoujishoBottomSheetOption(
          label: playbackModeByLabel[mode]!,
          icon: playbackModeByIcon[mode]!,
          active: appModel.playbackMode == mode,
          action: () {
            appModel.setPlaybackMode(mode);
            _autoPauseNotifier.value == null;
            refreshSubtitleWidget();
          },
        ),
      ),
    ];
  }

  /// This lists the options available when the bottom-right option is tapped.
  List<JidoujishoBottomSheetOption> getOptions() {
    MediaSource source = widget.item!.getMediaSource(appModel: appModel);

    List<JidoujishoBottomSheetOption> options = [
      JidoujishoBottomSheetOption(
        label: t.player_option_change_mode,
        opens: true,
        icon: Icons.play_circle_outline,
        action: () async {
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            useRootNavigator: true,
            builder: (context) => JidoujishoBottomSheet(
              options: getPlaybackModeOptions(),
            ),
          );
          refreshSubtitleWidget();
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_listening_comprehension,
        toggle: true,
        icon: appModel.isPlayerListeningComprehensionMode
            ? Icons.hearing
            : Icons.hearing_disabled,
        active: appModel.isPlayerListeningComprehensionMode,
        action: () async {
          appModel.togglePlayerListeningComprehensionMode();
          refreshSubtitleWidget();
        },
      ),
      if (source is PlayerLocalMediaSource)
        JidoujishoBottomSheetOption(
          label: t.pick_video_file,
          opens: true,
          icon: Icons.perm_media,
          action: () async {
            PlayerLocalMediaSource localMediaSource = source;
            bool shouldResume = !_dialogSmartPaused;
            dialogSmartPause();
            if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.edgeToEdge);
            }
            await Future.delayed(const Duration(milliseconds: 5), () {});
            if (context.mounted) {
              await localMediaSource.pickVideoFile(
                appModel: appModel,
                context: context,
                ref: ref,
                pushReplacement: true,
                onFileSelected: (path) async {
                  await _playerController.stop();
                },
              );
            }

            if (mounted) {
              await Future.delayed(const Duration(milliseconds: 5), () {});
              if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
                await SystemChrome.setEnabledSystemUIMode(
                    SystemUiMode.immersiveSticky);
              }

              if (shouldResume) {
                await dialogSmartResume();
              }
            }
          },
        ),
      if (source is PlayerYoutubeSource)
        JidoujishoBottomSheetOption(
          label: t.comments,
          opens: true,
          icon: Icons.comment_outlined,
          action: () async {
            clearDictionaryResult();

            await dialogSmartPause();
            if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.edgeToEdge);
            }
            await Future.delayed(const Duration(milliseconds: 5), () {});

            try {
              widget.source.setShouldGenerateAudio(value: false);

              await appModel.temporarilyDisableStatusBarHiding(
                  action: () async {
                await Navigator.of(context).push(
                  PageRouteBuilder(
                    opaque: false,
                    pageBuilder: (context, _, _) =>
                        PlayerCommentsPage(videoUrl: widget.item!.uniqueKey),
                    settings: RouteSettings(
                      name: (PlayerCommentsPage).toString(),
                    ),
                  ),
                );
              });
            } finally {
              widget.source.setShouldGenerateAudio(value: true);
              widget.source.setCurrentSentence(
                selection: JidoujishoTextSelection(
                  text: _currentSubtitle.value?.data ?? '',
                ),
              );
            }

            await Future.delayed(const Duration(milliseconds: 5), () {});
            if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.immersiveSticky);
            }
            await dialogSmartResume();
          },
        ),
      if (source is PlayerYoutubeSource)
        JidoujishoBottomSheetOption(
          label: t.change_quality,
          opens: true,
          icon: Icons.video_settings,
          action: () async {
            PlayerYoutubeSource youtubeSource = source;
            StreamManifest manifest =
                youtubeSource.getStreamManifest(widget.item!);

            await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              elevation: 0,
              useRootNavigator: true,
              builder: (context) => JidoujishoBottomSheet(
                options: getQualityOptions(
                  manifest: manifest,
                ),
              ),
            );
          },
        ),
      JidoujishoBottomSheetOption(
        label: t.player_option_pin_bottom_bar,
        toggle: true,
        icon: _isMenuShownPermanent.value
            ? Icons.push_pin
            : Icons.push_pin_outlined,
        active: _isMenuShownPermanent.value,
        action: () async {
          _isMenuShownPermanent.value = !_isMenuShownPermanent.value;
          _menuHideTimer?.cancel();
          if (_isMenuShownPermanent.value) {
            _isMenuHidden.value = false;
          } else {
            _menuHideTimer = Timer(const Duration(seconds: 3), () {
              if (_playingNotifier.value) {
                _isMenuHidden.value = true;
              }
            });
          }

          PlayerBasicOptions playerBasicOptions = appModel.playerBasicOptions;
          playerBasicOptions.keepShown = _isMenuShownPermanent.value;
          appModel.setPlayerBasicOptions(playerBasicOptions);
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_fullscreen_mode,
        toggle: true,
        icon: _playerBasicOptionsNotifier.value.keepSysNavbarShown
            ? Icons.bolt
            : Icons.bolt_outlined,
        active: _playerBasicOptionsNotifier.value.keepSysNavbarShown,
        action: () async {
          _playerBasicOptionsNotifier.value.keepSysNavbarShown =
              !_playerBasicOptionsNotifier.value.keepSysNavbarShown;
          setScreenMode();
          appModel.setPlayerBasicOptions(_playerBasicOptionsNotifier.value);
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_change_player_orientation,
        opens: true,
        icon: appModel.playerOrientationMode == 'portrait'
            ? Icons.stay_current_portrait
            : appModel.playerOrientationMode == 'landscape'
                ? Icons.stay_current_landscape
                : Icons.screen_rotation,
        action: () async {
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            elevation: 0,
            useRootNavigator: true,
            builder: (context) => JidoujishoBottomSheet(
              options: getOrientationOptions(),
            ),
          );
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.stretch_to_fill_screen,
        toggle: true,
        icon: appModel.isStretchToFill
            ? Icons.fit_screen
            : Icons.fit_screen_outlined,
        active: appModel.isStretchToFill,
        action: () async {
          appModel.toggleStretchToFill();

          await _playerController.stop();

          await appModel.openMedia(
            ref: ref,
            mediaSource: widget.source,
            pushReplacement: true,
            item: widget.item!.copyWith(
              position: _positionNotifier.value.inSeconds,
              duration: _durationNotifier.value.inSeconds,
            ),
          );
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_share_subtitle,
        opens: true,
        icon: Icons.share,
        action: () async {
          await SharePlus.instance.share(ShareParams(text: getNearestSubtitle()?.data ?? ''));
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_export,
        opens: true,
        icon: Icons.mobile_screen_share,
        action: () async {
          List<Subtitle> subtitles = [];
          Subtitle? singleSubtitle = getNearestSubtitle();
          if (singleSubtitle != null) {
            subtitles.add(singleSubtitle);
          }

          if (subtitles.isEmpty) {
            subtitles.add(
              Subtitle(
                index: 0,
                data: '',
                start: _positionNotifier.value -
                    Duration(
                        milliseconds: max(
                            _subtitleOptionsNotifier.value.audioAllowance,
                            2500)),
                end: _positionNotifier.value +
                    Duration(
                        milliseconds: max(
                            _subtitleOptionsNotifier.value.audioAllowance,
                            2500)),
              ),
            );
          }

          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          await openCardCreator(subtitles);
          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
      JidoujishoBottomSheetOption(
        label: t.player_option_volume_brightness,
        opens: true,
        icon: Icons.volume_up,
        action: () async {
          bool shouldResume = !_dialogSmartPaused;
          await dialogSmartPause();
          if (context.mounted) {
            await showDialog(
              context: context,
              builder: (context) => PlayerVolumeBrightnessControlPage(
                notifier: _playerBasicOptionsNotifier,
                playerController: _playerController,
              ),
            );
          }

          if (shouldResume) {
            await dialogSmartResume();
          }
        },
      ),
    ];

    return options;
  }

  /// This renders the subtitle area with padding, reactive to whether or not
  /// the menu is shown.
  Widget buildSubtitleArea() {
    return ValueListenableBuilder<bool>(
      valueListenable: _isMenuHidden,
      child: buildSubtitle(),
      builder: (context, isMenuHidden, child) {
        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(
                bottom: (20 + _subtitleOptionsNotifier.value.verticalOffset)
                    .clamp(0, double.infinity)),
            child: child,
          ),
        );
      },
    );
  }

  Widget buildSecondarySubtitleArea() {
    return ValueListenableBuilder<bool>(
      valueListenable: _isMenuHidden,
      child: buildSecondarySubtitle(),
      builder: (context, isMenuHidden, child) {
        return Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(
                top: (32 + _secondarySubtitleOptionsNotifier.value.verticalOffset).clamp(0, double.infinity)),
            child: child,
          ),
        );
      },
    );
  }

  Widget buildSecondarySubtitle() {
    return ValueListenableBuilder<Subtitle?>(
      valueListenable: _currentSecondarySubtitle,
      builder: (context, currentSecondarySubtitle, _) {
        if (currentSecondarySubtitle == null) {
          return const SizedBox.shrink();
        }

        String subtitleText = currentSecondarySubtitle.data;

        String regex = _subtitleOptionsNotifier.value.regexFilter;
        if (regex.isNotEmpty) {
          subtitleText = subtitleText.replaceAll(RegExp(regex), '');
        }

        double blurRadius =
            _secondarySubtitleOptionsNotifier.value.subtitleBackgroundBlurRadius;
        return ClipRRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: blurRadius, sigmaY: blurRadius),
            child: Container(
              color: Colors.black.withValues(
                alpha: _secondarySubtitleOptionsNotifier.value.subtitleBackgroundOpacity,
              ),
              padding: EdgeInsets.only(
                top: Spacing.of(context).spaces.small * 0.6,
                bottom: Spacing.of(context).spaces.extraSmall,
                left: Spacing.of(context).spaces.small,
                right: Spacing.of(context).spaces.small * 0.4,
              ),
              child: Stack(
                children: <Widget>[
                  Text(
                    subtitleText,
                    textAlign: TextAlign.center,
                    style: secondarySubtitleOutlineStyle,
                  ),
                  Text(
                    subtitleText,
                    textAlign: TextAlign.center,
                    style: secondarySubtitleTextStyle,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// This renders the current subtitle.
  Widget buildSubtitle() {
    return MultiValueListenableBuilder(
      valueListenables: [
        _currentSubtitle,
        _listeningSubtitle,
        _playingNotifier,
        _transcriptOpenNotifier,
        _editingSubtitle,
      ],
      builder: (context, values, _) {
        Subtitle? currentSubtitle = values.elementAt(0);
        Subtitle? listeningSubtitle = values.elementAt(1);
        bool isPlaying = values.elementAt(2);
        bool transcriptOpen = values.elementAt(3);
        Subtitle? editingSubtitle = values.elementAt(4);

        if (editingSubtitle != null) {
          return buildSubtitleEditor();
        }

        if (currentSubtitle == null || transcriptOpen) {
          return const SizedBox.shrink();
        }

        if (appModel.isPlayerListeningComprehensionMode &&
            !(listeningSubtitle != null || !isPlaying)) {
          return const SizedBox.shrink();
        }

        String subtitleText = currentSubtitle.data;

        String regex = _subtitleOptionsNotifier.value.regexFilter;
        if (regex.isNotEmpty) {
          subtitleText = subtitleText.replaceAll(RegExp(regex), '');
        }

        // A right-click opens the cue for editing. A bare Listener, so
        // the per-character tap recognizers underneath keep working.
        return Listener(
          onPointerDown: (event) {
            if (event.kind == PointerDeviceKind.mouse &&
                (event.buttons & kSecondaryMouseButton) != 0) {
              startSubtitleEdit(currentSubtitle);
            }
          },
          child: tapToSelectSubtitle(subtitleText),
        );
      },
    );
  }

  /// The inline editor that replaces the subtitle while a cue is edited:
  /// Enter saves, Shift+Enter breaks the line, Escape cancels.
  Widget buildSubtitleEditor() {
    double blurRadius =
        _subtitleOptionsNotifier.value.subtitleBackgroundBlurRadius;
    return Padding(
      // The scaffold does not resize for the soft keyboard; lift the
      // editor above it.
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
        left: Spacing.of(context).spaces.normal,
        right: Spacing.of(context).spaces.normal,
      ),
      child: ClipRRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurRadius, sigmaY: blurRadius),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(
                alpha: max(
                    _subtitleOptionsNotifier.value.subtitleBackgroundOpacity,
                    0.6),
              ),
              border: Border.all(color: Colors.yellow.withValues(alpha: 0.7)),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: Spacing.of(context).spaces.small,
              vertical: Spacing.of(context).spaces.extraSmall,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _subtitleEditController,
                  focusNode: _subtitleEditFocusNode,
                  autofocus: true,
                  minLines: 1,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  textAlign: TextAlign.center,
                  style: subtitleTextStyle,
                  cursorColor: Colors.yellow,
                  decoration: const InputDecoration.collapsed(hintText: ''),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: t.rd_cancel_esc,
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: cancelSubtitleEdit,
                    ),
                    IconButton(
                      tooltip: t.rd_save_enter,
                      icon: const Icon(Icons.check, color: Colors.yellow),
                      onPressed: commitSubtitleEdit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Keys of the inline subtitle editor. Handled here, before the input
  /// method sees them, so a plain Enter saves instead of breaking the line.
  KeyEventResult onSubtitleEditKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      cancelSubtitleEdit();
      return KeyEventResult.handled;
    }
    if ((event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      commitSubtitleEdit();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Why [item]'s cues cannot be saved back, or null when they can.
  String? subtitleEditBlocker(SubtitleItem item) {
    String? filePath = item.filePath;
    String extension = path.extension(filePath ?? '').toLowerCase();
    if (filePath == null ||
        !const ['.srt', '.ass', '.ssa'].contains(extension) ||
        !File(filePath).existsSync()) {
      return t.rd_subtitle_no_file;
    }
    switch (item.type) {
      case SubtitleItemType.externalSubtitle:
        return null;
      case SubtitleItemType.embeddedSubtitle:
        if (_playerController.dataSourceType != DataSourceType.file) {
          return t.rd_subtitle_local_only;
        }
        if (appModel.isProcessingEmbeddedSubtitles) {
          return t.processing_embedded_subtitles;
        }
        return null;
      case SubtitleItemType.noneSubtitle:
      case SubtitleItemType.webSubtitle:
        return t.rd_subtitle_no_file;
    }
  }

  /// Open [subtitle] in the inline editor, pausing playback meanwhile.
  Future<void> startSubtitleEdit(Subtitle subtitle) async {
    if (_editingSubtitle.value != null) {
      return;
    }
    String? blocker = subtitleEditBlocker(_subtitleItem);
    if (blocker != null) {
      Fluttertoast.showToast(msg: blocker);
      return;
    }

    _resumeAfterSubtitleEdit = _playerController.value.isPlaying;
    if (_resumeAfterSubtitleEdit) {
      await playPause();
    }
    _selectableTextController.clearSelection();
    clearDictionaryResult();

    _subtitleEditController.text = subtitle.data;
    _subtitleEditController.selection =
        TextSelection.collapsed(offset: subtitle.data.length);
    _editingSubtitle.value = subtitle;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _subtitleEditFocusNode.requestFocus();
      }
    });
  }

  /// Leave the editor without changing anything.
  void cancelSubtitleEdit() {
    if (_editingSubtitle.value == null) {
      return;
    }
    _editingSubtitle.value = null;
    endSubtitleEdit();
  }

  void endSubtitleEdit() {
    _subtitleEditFocusNode.unfocus();
    if (_resumeAfterSubtitleEdit && !_playerController.value.isPlaying) {
      _resumeAfterSubtitleEdit = false;
      playPause();
    }
  }

  /// Apply the edited text to the cue on screen and write it back to the
  /// subtitle's source.
  void commitSubtitleEdit() {
    Subtitle? subtitle = _editingSubtitle.value;
    if (subtitle == null) {
      return;
    }
    String newText = _subtitleEditController.text
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((line) => line.trimRight())
        .join('\n')
        .trim();
    if (newText.isEmpty) {
      Fluttertoast.showToast(msg: t.rd_subtitle_empty_not_saved);
      return;
    }

    _editingSubtitle.value = null;
    String oldText = subtitle.data;
    if (newText != oldText) {
      subtitle.data = newText;
      refreshSubtitleWidget();
      saveSubtitleEdit(
        item: _subtitleItem,
        subtitle: subtitle,
        oldText: oldText,
        newText: newText,
      );
    }
    endSubtitleEdit();
  }

  /// Point the player at [videoPath] again once a save has renamed the
  /// rewritten video over it. Until then VLC keeps reading the replaced
  /// file through its open handle, which holds that file's whole size on
  /// storage; reopening releases it. Position, play/pause, audio track,
  /// speed and volume carry over, and the page itself is left as it is.
  Future<void> reloadRewrittenVideo(String videoPath) async {
    VlcPlayerValue before = _playerController.value;
    Duration position = _positionNotifier.value;
    bool wasPlaying = before.isPlaying;
    int? audioTrack;
    try {
      audioTrack = await _playerController.getAudioTrack();
    } catch (e) {
      // Keep VLC's default audio track.
    }

    _reloadingMedia = true;
    _autoPauseTimer?.cancel();
    _subtitlePrepNotifier.value = t.rd_reloading_video;
    try {
      // Muted: the reopen starts at the open-time `--start-time` and
      // plays a moment before the seek lands.
      await _playerController.setVolume(0);
      await _playerController.setMediaFromFile(
        File(videoPath),
        autoPlay: true,
        hwAcc: appModel.playerHardwareAcceleration
            ? HwAcc.auto
            : HwAcc.disabled,
      );

      // VLC seeks only once the input is running and reports a time.
      Stopwatch waited = Stopwatch()..start();
      while (waited.elapsed < const Duration(seconds: 10) &&
          !(_playerController.value.isPlaying &&
              _playerController.value.position > Duration.zero)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }

      if (!wasPlaying) {
        await _playerController.pause();
      }
      await _playerController.seekTo(position);
      if (audioTrack != null) {
        await _playerController.setAudioTrack(audioTrack);
      }
      await _playerController.setPlaybackSpeed(before.playbackSpeed);
      ImageSubtitleTrack? bitmapTrack = _activeBitmapTrack;
      if (bitmapTrack != null) {
        _activeBitmapTrack = null;
        await enableBitmapSubtitleTrack(bitmapTrack);
      }
    } catch (e) {
      showYellowFlash(t.rd_reloading_video_failed(error: e));
    } finally {
      await _playerController.setVolume(before.volume);
      _reloadingMedia = false;
      _subtitlePrepNotifier.value = '';
    }
  }

  /// Write an edit back: straight into a sidecar file, or — for a track
  /// inside the video — into the extracted copy, then the video is
  /// rewritten with that track replaced. Video rewrites run one at a
  /// time behind [_subtitleSaveChain].
  Future<void> saveSubtitleEdit({
    required SubtitleItem item,
    required Subtitle subtitle,
    required String oldText,
    required String newText,
  }) async {
    if (item.type == SubtitleItemType.externalSubtitle) {
      try {
        SubtitleWriter.editSubtitleFile(
          file: File(item.filePath!),
          start: subtitle.start,
          end: subtitle.end,
          oldText: oldText,
          newText: newText,
        );
        Fluttertoast.showToast(
            msg: t.rd_subtitle_saved_to(file: path.basename(item.filePath!)));
      } catch (e) {
        subtitle.data = oldText;
        refreshSubtitleWidget();
        showYellowFlash(t.rd_subtitle_not_saved(error: e));
      }
      return;
    }

    // The controller holds a `file://` URI built from the raw path.
    String videoPath = _playerController.dataSource.replaceFirst('file://', '');
    List<ContainerSubtitleStream> streams;
    try {
      streams = await SubtitleWriter.probeSubtitleStreams(videoPath);
    } catch (e) {
      showYellowFlash(t.rd_subtitle_not_saved(error: e));
      return;
    }
    ContainerSubtitleStream? stream;
    if (item.index != null) {
      stream = streams.firstWhereOrNull((s) => s.ordinal == item.index);
    } else {
      // The target-language extraction only succeeds when exactly one
      // track carries the language, so that track is the one.
      List<ContainerSubtitleStream> matching = streams
          .where((s) =>
              s.tags['language'] == appModel.targetLanguage.threeLetterCode)
          .toList();
      stream = matching.length == 1 ? matching.single : null;
    }
    if (stream == null) {
      showYellowFlash(
          t.rd_subtitle_not_saved_no_track);
      return;
    }
    if (!stream.isAss && stream.textEncoder == null) {
      showYellowFlash(
          t.rd_subtitle_not_saved_codec(codec: stream.codec));
      return;
    }

    ContainerSubtitleStream track = stream;
    _pendingTrackEdits[track.ordinal] =
        (_pendingTrackEdits[track.ordinal] ?? 0) + 1;
    _subtitleSaveChain = _subtitleSaveChain.then((_) async {
      try {
        File? working = _trackWorkingFiles[track.ordinal];
        if (working == null) {
          // Extracted afresh once per session: a copy left on disk by
          // an earlier session may belong to another video.
          working = File(path.join(
              (await getTemporaryDirectory()).path,
              'subtitleEdits',
              'track${track.ordinal}${track.isAss ? '.ass' : '.srt'}'));
          working.parent.createSync(recursive: true);
          await SubtitleWriter.extractTrack(
            videoPath: videoPath,
            stream: track,
            output: working,
          );
          Duration? shown = SubtitleWriter.firstCueStart(
              File(item.filePath!).readAsStringSync(),
              ass: false);
          Duration? stored = SubtitleWriter.firstCueStart(
              working.readAsStringSync(),
              ass: track.isAss);
          _trackCueShifts[track.ordinal] = (shown != null && stored != null)
              ? shown - stored
              : Duration.zero;
          _trackWorkingFiles[track.ordinal] = working;
        }
        Duration shift = _trackCueShifts[track.ordinal]!;
        SubtitleWriter.editSubtitleFile(
          file: working,
          start: subtitle.start - shift,
          end: subtitle.end - shift,
          oldText: oldText,
          newText: newText,
        );
      } catch (e) {
        _pendingTrackEdits[track.ordinal] =
            _pendingTrackEdits[track.ordinal]! - 1;
        showYellowFlash(t.rd_subtitle_not_saved(error: e));
        return;
      }

      _pendingTrackEdits[track.ordinal] =
          _pendingTrackEdits[track.ordinal]! - 1;
      if (_pendingTrackEdits[track.ordinal]! > 0) {
        // A later edit of this track is queued and will write it.
        return;
      }

      _trackFfmpegProgress(t.rd_saving_subtitle_into_video);
      try {
        await SubtitleWriter.replaceTrack(
          videoPath: videoPath,
          stream: track,
          replacement: _trackWorkingFiles[track.ordinal]!,
        );
        if (mounted) {
          await reloadRewrittenVideo(videoPath);
          showYellowFlash(t.rd_subtitle_saved_into(file: path.basename(videoPath)));
        }
      } catch (e) {
        if (mounted) {
          showYellowFlash('$e');
        }
      } finally {
        if (mounted) {
          _clearFfmpegProgress();
        } else {
          FFmpegKitConfig.enableStatisticsCallback();
        }
      }
    });
  }

  /// This renders the subtitle with a [SelectableText] widget.
  Widget tapToSelectSubtitle(String subtitleText) {
    double blurRadius =
        _subtitleOptionsNotifier.value.subtitleBackgroundBlurRadius;
    return ClipRRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurRadius, sigmaY: blurRadius),
        child: Container(
          color: Colors.black.withValues(
            alpha: _subtitleOptionsNotifier.value.subtitleBackgroundOpacity,
          ),
          padding: EdgeInsets.only(
            top: Spacing.of(context).spaces.small * 0.6,
            bottom: Spacing.of(context).spaces.extraSmall,
            left: Spacing.of(context).spaces.small,
            right: Spacing.of(context).spaces.small * 0.4,
          ),
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: <Widget>[
              JidoujishoSelectableText.rich(
                TextSpan(children: getSubtitleOutlineSpans(subtitleText)),
                textAlign: TextAlign.center,
                contextMenuBuilder: (_, _) {
                  return const SizedBox.shrink();
                },
                enableInteractiveSelection: false,
              ),
              JidoujishoSelectableText.rich(
                TextSpan(children: getSubtitleSpans(subtitleText)),
                textAlign: TextAlign.center,
                controller: _selectableTextController,
                focusNode: _dragToSelectFocusNode,
                selectionControls: EmptyTextSelectionControls(),
                contextMenuBuilder: (_, _) {
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// This renders the subtitle and assigns each character an action
  /// according to its index.
  List<InlineSpan> getSubtitleSpans(String text) {
    List<InlineSpan> spans = [];

    text.runes.forEachIndexed((index, rune) {
      String character = String.fromCharCode(rune);
      spans.add(
        TextSpan(
          text: character,
          style: subtitleTextStyle,
          recognizer: TapGestureRecognizer()
            ..onTapDown = (details) async {
              onTapDown(
                character: character,
                text: text,
                index: index,
              );
            },
        ),
      );
    });

    return spans;
  }

  void onTapDown({
    required String text,
    required String character,
    required int index,
  }) {
    bool wholeWordCondition =
        _selectableTextController.selection.start <= index &&
            _selectableTextController.selection.end > index;

    if (wholeWordCondition && currentResult != null) {
      dialogSmartResume(
        isSmartFocus: true,
        hideInstantly: false,
      );

      _selectableTextController.clearSelection();
      clearDictionaryResult();
      return;
    } else {
      _selectableTextController.clearSelection();

      String searchTerm = appModel.targetLanguage.getSearchTermFromIndex(
        text: text,
        index: index,
      );

      setSearchTerm(
        searchTerm: searchTerm,
        text: text,
        index: index,
      );
    }
  }

  /// Used for subtitle outline design.
  List<InlineSpan> getSubtitleOutlineSpans(String subtitleText) {
    List<InlineSpan> spans = [];

    subtitleText.runes.forEachIndexed((index, rune) {
      String character = String.fromCharCode(rune);
      spans.add(TextSpan(
        text: character,
        style: subtitleOutlineStyle,
      ));
    });

    return spans;
  }

  /// Subtitle paint style.
  Paint get subtitlePaintStyle => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = _subtitleOptionsNotifier.value.subtitleOutlineWidth
    ..color = Color(_subtitleOptionsNotifier.value.subtitleOutlineColor)
        .withValues(alpha: _subtitleOptionsNotifier.value.subtitleOutlineWidth == 0
            ? 0
            : 0.75);

  /// Subtitle outline text style.
  TextStyle get subtitleOutlineStyle => TextStyle(
        fontFamily: _subtitleOptionsNotifier.value.fontName,
        fontSize: _subtitleOptionsNotifier.value.fontSize,
        fontWeight: _subtitleOptionsNotifier.value.fontWeight == 'Thin'
            ? FontWeight.w300
            : _subtitleOptionsNotifier.value.fontWeight == 'Normal'
                ? FontWeight.normal
                : FontWeight.bold,
        foreground: subtitlePaintStyle,
      );

  /// Subtitle text style.
  TextStyle get subtitleTextStyle => TextStyle(
        fontFamily: _subtitleOptionsNotifier.value.fontName,
        fontSize: _subtitleOptionsNotifier.value.fontSize,
        fontWeight: _subtitleOptionsNotifier.value.fontWeight == 'Thin'
            ? FontWeight.w100
            : _subtitleOptionsNotifier.value.fontWeight == 'Normal'
                ? FontWeight.normal
                : FontWeight.bold,
        color: Color(_subtitleOptionsNotifier.value.fontColor),
      );

  /// Secondary subtitle paint style.
  Paint get secondarySubtitlePaintStyle => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = _secondarySubtitleOptionsNotifier.value.subtitleOutlineWidth
    ..color = Color(_secondarySubtitleOptionsNotifier.value.subtitleOutlineColor)
        .withValues(alpha: _secondarySubtitleOptionsNotifier.value.subtitleOutlineWidth == 0
            ? 0
            : 0.75);

  /// Secondary subtitle outline text style.
  TextStyle get secondarySubtitleOutlineStyle => TextStyle(
        fontFamily: _secondarySubtitleOptionsNotifier.value.fontName,
        fontSize: _secondarySubtitleOptionsNotifier.value.fontSize,
        fontWeight: _secondarySubtitleOptionsNotifier.value.fontWeight == 'Thin'
            ? FontWeight.w300
            : _secondarySubtitleOptionsNotifier.value.fontWeight == 'Normal'
                ? FontWeight.normal
                : FontWeight.bold,
        foreground: secondarySubtitlePaintStyle,
      );

  /// Secondary subtitle text style.
  TextStyle get secondarySubtitleTextStyle => TextStyle(
        fontFamily: _secondarySubtitleOptionsNotifier.value.fontName,
        fontSize: _secondarySubtitleOptionsNotifier.value.fontSize,
        fontWeight: _secondarySubtitleOptionsNotifier.value.fontWeight == 'Thin'
            ? FontWeight.w100
            : _secondarySubtitleOptionsNotifier.value.fontWeight == 'Normal'
                ? FontWeight.normal
                : FontWeight.bold,
        color: Color(_secondarySubtitleOptionsNotifier.value.fontColor),
      );

  /// This is used to set the search term upon pressing on a character
  /// or selecting text.
  void setSearchTerm({
    required String text,
    required String searchTerm,
    required int index,
  }) {
    /// If we cut off at a lone surrogate, offset the index back by 1. The
    /// selection meant to select the index before.
    RegExp loneSurrogate = RegExp(
      '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?:[^\uD800-\uDBFF]|^)[\uDC00-\uDFFF]',
    );
    if (index != 0 && text.substring(index).startsWith(loneSurrogate)) {
      index = index - 1;
    }

    int whitespaceOffset = searchTerm.length - searchTerm.trimLeft().length;
    int offsetIndex =
        appModel.targetLanguage.getStartingIndex(text: text, index: index) +
            whitespaceOffset;
    int length = appModel.targetLanguage.getGuessHighlightLength(
      searchTerm: searchTerm,
    );
    _selectableTextController.setSelection(offsetIndex, offsetIndex + length);
    if (searchTerm.isNotEmpty) {
      dialogSmartPause();
    }

    searchDictionaryResult(
      searchTerm: searchTerm,
      position: JidoujishoPopupPosition.topThreeFourths,
    ).then((result) {
      length = appModel.targetLanguage.getFinalHighlightLength(
        result: currentResult,
        searchTerm: searchTerm,
      );

      final range = TextRange(start: offsetIndex, end: offsetIndex + length);

      source.setCurrentSentence(
        selection: JidoujishoTextSelection(
          text: text,
          range: range,
        ),
      );

      Future.delayed(const Duration(milliseconds: 50), () {
        _selectableTextController.setSelection(
            offsetIndex, offsetIndex + length);
      });
    });
  }

  /// This is used to invoke opening the card creator given possibly
  /// multiple subtitles. See the transcript multiple subtitles long
  /// press action and the menu option for exporting.
  Future<void> openCardCreator(List<Subtitle> subtitles) async {
    StringBuffer buffer = StringBuffer();
    for (Subtitle subtitle in subtitles) {
      String subtitleText = subtitle.data;
      String regex = _subtitleOptionsNotifier.value.regexFilter;
      if (regex.isNotEmpty) {
        subtitleText = subtitleText.replaceAll(RegExp(regex), '');
      }
      buffer.writeln(subtitleText);
    }

    String sentence = buffer.toString().trim();
    if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    await Future.delayed(const Duration(milliseconds: 5), () {});

    await appModel.openCreator(
      ref: ref,
      killOnPop: false,
      subtitles: subtitles,
      creatorFieldValues: CreatorFieldValues(
        textValues: {
          SentenceField.instance: sentence,
          TermField.instance: '',
          ClozeAfterField.instance: '',
          ClozeBeforeField.instance: '',
          ClozeInsideField.instance: '',
        },
      ),
    );

    await Future.delayed(const Duration(milliseconds: 5), () {});
    if (!_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  /// This makes the subtitle widget force to reflect a change, for example
  /// in settings and reflect that in its appearance.
  void applyDictionaryFontColor() {
    int fontColor = appModel.dictionaryFontColor;
    ThemeData currentTheme = Theme.of(context);
    appModel.setOverrideDictionaryTheme(
      currentTheme.copyWith(
        textTheme: currentTheme.textTheme.apply(
          bodyColor: Color(fontColor),
          displayColor: Color(fontColor),
        ),
      ),
    );
  }

  void refreshSubtitleWidget() {
    Subtitle? holder = _currentSubtitle.value;
    _currentSubtitle.value = null;
    _currentSubtitle.value = holder;
    if (holder != null) {
      String sentence = _currentSubtitle.value?.data ?? '';
      String regex = _subtitleOptionsNotifier.value.regexFilter;
      if (regex.isNotEmpty) {
        sentence = sentence.replaceAll(RegExp(regex), '');
      }

      if (!_transcriptOpenNotifier.value) {
        source.setCurrentSentence(
          selection: JidoujishoTextSelection(
            text: sentence,
          ),
        );
      }
    } else {
      widget.source.clearCurrentSentence();
    }
  }

  /// Used to start the timeout that hides the menu. Called when the screen
  /// is tapped.
  void startHideTimer() {
    _menuHideTimer = Timer(const Duration(seconds: 3), toggleMenuVisibility);
  }

  /// Used to cancel the timeout that hides the menu. Called when the screen
  /// is tapped.
  void cancelHideTimer() {
    _menuHideTimer?.cancel();
    _isMenuHidden.value = false;
  }

  /// This hides or shows the menu.
  void toggleMenuVisibility() async {
    if (_isMenuShownPermanent.value) {
      _isMenuHidden.value = false;
    } else {
      WakelockPlus.enable();
      _menuHideTimer?.cancel();
      _isMenuHidden.value = !_isMenuHidden.value;
      if (!_isMenuHidden.value) {
        _menuHideTimer = Timer(const Duration(seconds: 3), () {
          if (_playingNotifier.value) {
            _isMenuHidden.value = true;
          }
        });
      }
    }
  }

  /// This plays or pauses the player.
  Future<void> playPause() async {
    _autoPauseNotifier.value = null;

    _dialogSmartPaused = false;
    _holdOpenPaused = false;

    final isFinished = _playerController.value.isEnded;

    if (_playerController.value.isPlaying) {
      _playPauseAnimationController.reverse();
      _menuHideTimer?.cancel();
      _isMenuHidden.value = false;

      await _playerController.pause();
      _session.setActive(false);
    } else {
      if (!_playerController.value.isInitialized) {
        _playerController.initialize().then((_) async {
          await _playerController.play();
          _session.setActive(true);
          _playPauseAnimationController.forward();

          _menuHideTimer?.cancel();
          // _isMenuHidden.value = true;
          _isMenuHidden.value = !_isMenuShownPermanent.value;
        });
      } else {
        _playPauseAnimationController.forward();

        if (isFinished) {
          await _playerController.stop();
          await _playerController.play();
          _session.setActive(true);
          await Future.delayed(const Duration(seconds: 2), () async {
            _menuHideTimer?.cancel();
            // _isMenuHidden.value = true;
            _isMenuHidden.value = !_isMenuShownPermanent.value;

            await _playerController.seekTo(Duration.zero);
            _autoPauseNotifier.value = null;
            _autoPauseMemory = null;
            _bufferingNotifier.value = true;
          });
        } else {
          _menuHideTimer?.cancel();
          // _isMenuHidden.value = true;
          _isMenuHidden.value = !_isMenuShownPermanent.value;

          await _playerController.play();
          _session.setActive(true);
        }
      }
    }
  }

  /// This fetches the nearest relevant subtitle for highlighting and
  /// exporting and seeking purposes.
  Subtitle? getNearestSubtitle() {
    if (_currentSubtitle.value != null) {
      return _currentSubtitle.value!;
    } else {
      if (_subtitleItem.controller.subtitles.isEmpty) {
        return null;
      }

      Subtitle? lastSubtitle;
      for (Subtitle subtitle in _subtitleItem.controller.subtitles) {
        if (_positionNotifier.value < subtitle.start + subtitleDelay) {
          return lastSubtitle;
        }

        lastSubtitle = subtitle;
      }

      return null;
    }
  }

  /// This sets the subtitle to be repeated.
  void setShadowingSubtitle() {
    if (_shadowingSubtitle.value != null) {
      _shadowingSubtitle.value = null;
    } else {
      if (_subtitleItem.controller.subtitles.isEmpty) {
        _shadowingSubtitle.value = Subtitle(
          data: '',
          start: _positionNotifier.value,
          end: _positionNotifier.value,
          index: 0,
        );
      } else {
        _shadowingSubtitle.value = getNearestSubtitle();
      }
    }
  }

  /// This is called when opening dialogs such as the transcript and the
  /// creator, where it is appropriate to pause the player.
  /// Arm [_autoPauseTimer] to fire when the current cue ends.
  ///
  /// Called from every player tick, so the timer is continuously
  /// re-aimed at the cue end from the freshest position there is —
  /// which also means it self-corrects if a tick is late or the rate
  /// changes. Cheap: one cancel plus one [Timer] per tick.
  void _armAutoPauseTimer(Duration position) {
    _autoPauseTimer?.cancel();
    _autoPauseTimer = null;

    if (_autoPausing) {
      return;
    }
    if (appModel.playbackMode != PlaybackMode.autoPausePlayback) {
      return;
    }
    // Opening plays for a moment to parse tracks before pausing (see
    // [_holdOpenPaused] in [listener]). The position reads zero over
    // that window even when the file is resuming mid-way, so arming
    // here aims at the first cue's end and fires long after the resume
    // seek has moved the playhead elsewhere.
    if (_holdOpenPaused) {
      return;
    }
    if (!_playerController.value.isPlaying || _sliderBeingDragged) {
      return;
    }
    // Already stopped at a boundary and waiting for the user.
    if (_autoPauseNotifier.value != null) {
      return;
    }

    Subtitle? sub = _currentSubtitle.value;
    if (sub == null) {
      return;
    }
    // Already auto-paused for this cue and playing on through it —
    // the user chose to continue, so don't stop them again.
    if (_autoPauseMemory == sub) {
      return;
    }

    Duration remaining = _autoPauseTargetFor(sub) - position;
    if (remaining.isNegative) {
      return;
    }
    // Nothing left of this cue worth stopping for. Reached by seeking
    // close to a cue's end, or by a position report dipping into the
    // previous cue as playback resumes; pausing immediately there gives
    // the user a stop they did not ask for and a sentence they have to
    // press twice to hear.
    if (remaining < _autoPauseSlack) {
      return;
    }

    // `remaining` is media time; the wall-clock wait to reach it is
    // that divided by the playback rate.
    double speed = _playerController.value.playbackSpeed;
    int micros = (remaining.inMicroseconds / (speed > 0 ? speed : 1.0)).round();

    _autoPauseTimer = Timer(
      Duration(microseconds: micros),
      () => _onAutoPauseTimer(sub),
    );
  }

  /// Where [sub]'s end sits on the player's own clock.
  ///
  /// Cue times are compared against `position + subtitleDelay`
  /// everywhere in this page, so a cue ending at `sub.end` is reached
  /// when the playhead is at `sub.end - subtitleDelay`.
  ///
  /// Minus [_cueLandingEpsilon], though, and that millisecond is
  /// load-bearing. The subtitle package's cue lookup is CLOSED at both
  /// ends (`start <= t && end >= t`, its `inRange`), so with contiguous
  /// cues — cue n ending exactly where n+1 starts, as a 言語島 island's
  /// do — a playhead sitting precisely on a boundary belongs to both
  /// cues, and which one its recursive binary search returns depends on
  /// where the mid-point walk lands. Measured on one island's seven cues
  /// it alternates: the end of cue 1 resolves to cue 2, the end of cue 2
  /// to cue 2, the end of cue 3 to cue 4. So land a millisecond INSIDE
  /// the cue meant, every time, and the lookup is never in doubt.
  Duration _autoPauseTargetFor(Subtitle sub) =>
      sub.end - subtitleDelay - _cueLandingEpsilon;

  /// Where the playhead goes to be unambiguously inside [cue] from its
  /// start — see [_autoPauseTargetFor] for the other end.
  Duration _cueStartTargetFor(Subtitle cue) =>
      cue.start - subtitleDelay + _cueLandingEpsilon;

  /// How far inside a cue the playhead is parked so the cue lookup can
  /// only resolve one way — see [_autoPauseTargetFor].
  ///
  /// Twenty milliseconds rather than one, because libVLC's reported
  /// position DIPS BELOW a seek target for a tick when playback resumes:
  /// measured on this device, a seek to 6000 ms was followed by
  /// consecutive reports of 6000 and then 5990. Landing a single
  /// millisecond inside a cue let that dip fall into the neighbouring
  /// one, which flipped the displayed subtitle to it and armed its pause
  /// a few milliseconds from its end — so the first press after a seek
  /// stopped at once and a second was needed to play the sentence.
  /// Twenty clears the dip with room to spare, and is one Opus packet,
  /// so it cannot cross a page boundary either.
  static const Duration _cueLandingEpsilon = Duration(milliseconds: 20);

  /// [_autoPauseTimer]'s callback: stop at [sub]'s end, unless the
  /// world moved on while the timer was pending.
  Future<void> _onAutoPauseTimer(Subtitle sub) async {
    _autoPauseTimer = null;
    if (!mounted) {
      return;
    }
    if (appModel.playbackMode != PlaybackMode.autoPausePlayback) {
      return;
    }
    if (!_playerController.value.isPlaying || _sliderBeingDragged) {
      return;
    }
    if (_currentSubtitle.value != sub) {
      return;
    }
    if (_autoPauseMemory == sub) {
      return;
    }

    // The timer can land early — it was armed off a position that is
    // itself a moment old, and the rate may have dropped since. If the
    // playhead is genuinely still short of the cue end, re-arm for the
    // remainder rather than clipping the tail off the sentence. This
    // has to use the extrapolated playhead: the *reported* position is
    // a quarter of a second stale by the time the boundary arrives, so
    // comparing against it would conclude "not there yet" at every
    // single boundary and never stop at all.
    Duration position = _extrapolatedPosition;
    if (_autoPauseTargetFor(sub) - position > _autoPauseSlack) {
      _armAutoPauseTimer(position);
      return;
    }

    await _pauseAtSubtitleEnd(sub);
  }

  /// Pause at the end of [sub] and snap the playhead back onto that end
  /// exactly.
  ///
  /// The snap is the part that matters. However promptly we stop,
  /// something is always overshot — a late timer, the round trip into
  /// libVLC, the audio device's buffered latency — and without a seek
  /// that overshoot is silently subtracted from the head of the next
  /// sentence, because resuming just plays on from wherever the player
  /// happened to stop. Snapping back to the cue end discards it, so the
  /// next sentence is heard whole.
  ///
  /// Seeking is exact here, which is what makes the snap safe: libVLC
  /// lands on a millisecond target in an Ogg Opus stream (measured
  /// +0 ms at every cue end of a 言語島 island, whose granule is one
  /// 20 ms packet per page) as it does in MP4. This is not the
  /// inaccurate-seek problem that made the reader's audio refuse MP3 in
  /// favour of M4B — that one is ExoPlayer's, and this player does not
  /// go through ExoPlayer.
  ///
  /// `sub.end` rather than the *next* cue's start, though the latter
  /// would skip the silence between them: everything else in this page
  /// reads the playhead to decide what the current sentence is, and
  /// parking it on the next cue would move all of it one sentence on.
  /// The boundary keeps the playhead where the old tick-driven pause
  /// used to leave it.
  Future<void> _pauseAtSubtitleEnd(Subtitle sub) async {
    if (_autoPausing) {
      return;
    }
    _autoPausing = true;
    _autoPauseTimer?.cancel();
    _autoPauseTimer = null;

    // Set synchronously, before the first await: [listener] reads these
    // immediately after calling us from the backstop, and uses them to
    // freeze the display on the cue that just ended.
    _autoPauseMemory = sub;
    _autoPauseNotifier.value = sub;

    try {
      await dialogSmartPause();

      // Mostly this only discards the few milliseconds between the
      // timer firing and the pause taking effect; it matters more on
      // the backstop path, which arrives a whole tick late.
      Duration target = _autoPauseTargetFor(sub);
      // Sanity bound only — see [_autoPauseSnapLimit]: a playhead a
      // whole cue or more past the boundary is left alone.
      if (_extrapolatedPosition - target <= _autoPauseSnapLimit) {
        await _playerController.seekTo(target);
      }

      // Comparison overlay: the cue played to its end uncut and the
      // playhead stays put — the just-ended cue's original bitmap is
      // drawn back over the paused frame from the saved store, so
      // resume replays nothing.
      if (_activeBitmapTrack != null) {
        showPausedBitmapForCue(sub);
      }
    } finally {
      _autoPausing = false;
    }
  }

  Future<void> dialogSmartPause() async {
    if (_playerController.value.isPlaying) {
      _menuHideTimer?.cancel();
      _dialogSmartPaused = true;
      await _playerController.pause();
      _session.setActive(false);
    }
  }

  /// Resumes the dialog only if smart paused. This is called when dialogs
  /// are closed after being smart paused.
  Future<void> dialogSmartResume({
    bool isSmartFocus = false,
    bool hideInstantly = true,
  }) async {
    _autoPauseNotifier.value = null;
    if (_dialogSmartFocusFlag && !isSmartFocus) {
      return;
    }

    if (isSmartFocus) {
      _dialogSmartFocusFlag = false;
    }

    if (_dialogSmartPaused) {
      if (hideInstantly) {
        _menuHideTimer?.cancel();
        // _isMenuHidden.value = true;
        _isMenuHidden.value = !_isMenuShownPermanent.value;
      } else {
        _menuHideTimer = Timer(const Duration(seconds: 3), () {
          if (_playingNotifier.value) {
            // _isMenuHidden.value = true;
            _isMenuHidden.value = !_isMenuShownPermanent.value;
          }
        });
      }

      await _playerController.play();
      _session.setActive(true);
    }

    _dialogSmartPaused = false;
  }

  /// Extensions the external-subtitle picker lists.
  static const List<String> _externalSubtitleExtensions = ['.ass', '.srt'];

  /// The name external subtitles are matched against: the path of a
  /// local video, or the title of anything else (a download, a stream).
  String? get _subtitleMatchName {
    MediaItem? item = widget.item;
    if (item == null) {
      return null;
    }
    if (source is PlayerLocalMediaSource) {
      return item.mediaIdentifier;
    }
    if (item.title.trim().isEmpty) {
      return null;
    }

    // [SubtitleMatcher] reads file names: give the title the shape of
    // one, so a slash is not taken for a directory nor the text after
    // its last full stop for an extension.
    return '${item.title.replaceAll('/', ' ')}.video';
  }

  /// Whether [directory] holds a subtitle that [SubtitleMatcher] pairs
  /// with [matchName]. One flat listing, no recursion.
  bool _hasMatchingSubtitle(Directory directory, String matchName) {
    try {
      return directory.listSync().whereType<File>().any((file) =>
          _externalSubtitleExtensions
              .contains(path.extension(file.path).toLowerCase()) &&
          SubtitleMatcher.matches(
              videoPath: matchName, subtitlePath: file.path));
    } on FileSystemException {
      return false;
    }
  }

  /// Shows the dialog for importing an external subtitle.
  Future<void> importExternalSubtitle() async {
    final themeData = Theme.of(context);
    final String? matchName = _subtitleMatchName;

    List<Directory> rootDirectories = await appModel
        .getFilePickerDirectoriesForMediaType(PlayerMediaType.instance);

    // Open in the directory of a local video when its subtitle is
    // sitting right there, or when nothing was ever picked; otherwise
    // the last-picked directory keeps the lead, since that is where
    // someone who files subtitles apart from videos will want to be.
    if (source is PlayerLocalMediaSource && matchName != null) {
      Directory videoDirectory = Directory(path.dirname(matchName));
      if (videoDirectory.existsSync() &&
          (appModel.getLastPickedDirectory(PlayerMediaType.instance) == null ||
              _hasMatchingSubtitle(videoDirectory, matchName))) {
        rootDirectories
          ..removeWhere((e) => e.path == videoDirectory.path)
          ..insert(0, videoDirectory);
      }
    }

    if (!mounted) {
      return;
    }

    Iterable<String>? filePaths = await FilesystemPicker.open(
      title: '',
      allowedExtensions: _externalSubtitleExtensions,
      pickText: t.dialog_select,
      cancelText: t.dialog_cancel,
      context: context,
      rootDirectories: rootDirectories,
      fsType: FilesystemType.file,
      folderIconColor: Theme.of(context).colorScheme.primary,
      themeData: themeData,
      // The subtitles of this video — same name, or same episode — are
      // listed first and highlighted.
      isSuggested: matchName == null
          ? null
          : (subtitlePath) => SubtitleMatcher.matches(
              videoPath: matchName, subtitlePath: subtitlePath),
      // An opaque route takes the player offstage, and Flutter then
      // detaches the hybrid-composition platform view VLC draws into.
      // On some devices the video output never re-attaches: the picture
      // stays frozen while audio and subtitles run on (issue #26).
      // Non-opaque keeps the player painted under the picker.
      opaque: false,
    );

    if (filePaths == null || filePaths.isEmpty) {
      return;
    }

    String filePath = filePaths.first;

    appModel.setLastPickedDirectory(
      type: PlayerMediaType.instance,
      directory: Directory(path.dirname(filePath)),
    );

    File file = File(filePath);

    String fileExtension = path.extension(filePath);

    SubtitleItem? item = await SubtitleUtils.subtitlesFromFile(
      file: file,
      type: SubtitleItemType.externalSubtitle,
      metadata: fileExtension,
    );

    await item.controller.initial();

    _subtitleItems.add(item);
    _subtitleItem = item;
    _currentSubtitle.value = null;
    widget.source.clearCurrentSentence();
    refreshSubtitleWidget();
    persistSubtitleSelection();
    disableBitmapSubtitleTrack();
  }

  /// Small non-interactive status pill near the top of the player,
  /// visible while ffmpeg passes run (embedded subtitle scan, OCR
  /// extraction). Text-only — deliberately no spinner, so it stays
  /// calm on e-ink; the advancing percentage is the liveness signal.
  Widget buildSubtitlePrepBanner() {
    return Positioned(
      // Below the player's top controls bar, so the pill stays visible
      // whether or not the controls overlay is showing.
      top: MediaQuery.of(context).padding.top + 64,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: ValueListenableBuilder<String>(
          valueListenable: _subtitlePrepNotifier,
          builder: (_, value, _) {
            if (value.isEmpty) {
              return const SizedBox.shrink();
            }
            return Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.yellow, width: 2),
                ),
                child: Text(
                  value,
                  style: const TextStyle(fontSize: 13, color: Colors.yellow),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Detect image-based subtitle tracks (Blu-ray PGS / DVD VobSub) in
  /// the current local video and OCR one of them into an `.ocr.srt`
  /// sidecar. The player's sidecar scan auto-loads that file on every
  /// later open, so this is a once-per-video operation.
  Future<void> ocrImageSubtitles() async {
    if (_playerController.dataSourceType != DataSourceType.file) {
      Fluttertoast.showToast(msg: t.rd_ocr_local_only);
      return;
    }
    if (appModel.isProcessingEmbeddedSubtitles) {
      Fluttertoast.showToast(msg: t.processing_embedded_subtitles);
      return;
    }

    List<ImageSubtitleTrack> tracks =
        await SubtitleOcr.detectImageTracks(_playerController.dataSource);
    if (tracks.isEmpty) {
      // Name what WAS found so a detection failure is diagnosable from
      // the toast alone.
      final codecs = SubtitleOcr.lastProbedSubtitleCodecs;
      Fluttertoast.showToast(
          msg: codecs.isEmpty
              ? t.rd_no_subtitle_tracks
              : t.rd_no_image_subtitle_tracks(
                  codecs: codecs.join(', ')));
      return;
    }

    if (tracks.length == 1) {
      await ocrImageSubtitleTrack(tracks.first);
      return;
    }
    if (!mounted) {
      return;
    }
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      useRootNavigator: true,
      builder: (_) => JidoujishoBottomSheet(
        options: tracks
            .map(
              (imageTrack) => JidoujishoBottomSheetOption(
                label: imageTrack.label,
                icon: Icons.image_outlined,
                action: () => ocrImageSubtitleTrack(imageTrack),
              ),
            )
            .toList(),
      ),
    );
  }

  /// Run the OCR pass for one [track] with a progress dialog, then load
  /// the resulting SRT as the active subtitle.
  Future<void> ocrImageSubtitleTrack(ImageSubtitleTrack track) async {
    if (!mounted) {
      return;
    }

    final navigator = Navigator.of(context, rootNavigator: true);
    final tracker = LongOpProgressTracker(
      operation: t.rd_ocr_subtitles,
      totalSteps: 2,
    );
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => LongOpProgressDialog(
        titleNotifier: tracker.titleNotifier,
        bodyNotifier: tracker.bodyNotifier,
      ),
    );

    appModel.isProcessingEmbeddedSubtitles = true;
    final OcrEngine engine = PpOcrEngine();
    try {
      tracker.step(t.rd_extracting_track(track: track.label));
      // The demux pass over a large file takes minutes on its own —
      // surface ffmpeg's progress in the dialog until OCR takes over.
      final int totalMs = _playerController.value.duration.inMilliseconds;
      FFmpegKitConfig.enableStatisticsCallback((statistics) {
        if (totalMs > 0) {
          tracker.detail(t.rd_extracting_percent(
              percent:
                  (statistics.getTime() * 100 ~/ totalMs).clamp(0, 100)));
        }
      });
      File srtFile = await SubtitleOcr.ocrTrack(
        videoPath: _playerController.dataSource,
        track: track,
        engine: engine,
        onProgress: (current, total) =>
            tracker.detail(t.rd_recognising_subtitle(current: current, total: total)),
      );

      tracker.step(t.rd_loading_subtitles);
      SubtitleItem item = await SubtitleUtils.subtitlesFromFile(
        file: srtFile,
        type: SubtitleItemType.externalSubtitle,
        metadata: track.sidecarSuffix,
      );
      await item.controller.initial();

      _subtitleItems.add(item);
      _subtitleItem = item;
      _currentSubtitle.value = null;
      widget.source.clearCurrentSentence();
      refreshSubtitleWidget();
      persistSubtitleSelection();
      // Show the original bitmaps under the fresh OCR text for
      // proofreading, and announce in the requested yellow style.
      await enableBitmapSubtitleTrack(track);
      if (mounted) {
        showYellowFlash(
            t.rd_ocr_subtitles_saved(file: path.basename(srtFile.path)));
      }
    } catch (e) {
      Fluttertoast.showToast(msg: t.rd_subtitle_ocr_failed(error: e));
    } finally {
      FFmpegKitConfig.enableStatisticsCallback();
      await engine.dispose();
      appModel.isProcessingEmbeddedSubtitles = false;
      navigator.pop();
    }
  }

  Future<void> loadSavedFont() async {
    try {
      Directory appDirectory = await getApplicationDocumentsDirectory();
      String savedFontFilePath =
          '${appDirectory.path}/${_subtitleOptionsNotifier.value.fontName}';
      File file = File(savedFontFilePath);
      bool isExisting = file.existsSync();
      if (isExisting) {
        FontLoader custom = FontLoader(_subtitleOptionsNotifier.value.fontName);

        Uint8List bytes = await file.readAsBytes();
        custom.addFont(Future.value(ByteData.view(bytes.buffer)));
        await custom.load();
      }
    } catch (e) {
      rethrow;
    }
  }

  Future<void> setScreenMode() async {
    if (_playerBasicOptionsNotifier.value.keepSysNavbarShown) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
          overlays: SystemUiOverlay.values);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
    }
  }

  /// Seek to the start of the cue the playhead is in — and, pressed
  /// again from that start, to the one before it.
  ///
  /// This used to compute a delta in WHOLE SECONDS and seek to
  /// `(position.inSeconds - delta) * 1000`, which reduces to the cue's
  /// start truncated to the second. From a cue starting at 1936 ms it
  /// landed on 1000 ms — inside the *previous* cue, near its end — so
  /// the button played the tail of the wrong sentence, and a second
  /// press was needed to reach the one it should have found first.
  /// Seeking in milliseconds is the whole fix; the cue it picks is
  /// unchanged.
  void seekPrevSubtitle() {
    if (_durationNotifier.value < _positionNotifier.value) {
      return;
    }

    // Cue times are compared against `position + subtitleDelay`
    // everywhere in this page, and a cue is made current by putting the
    // playhead at `start - subtitleDelay`. The old code mixed the two
    // signs; these follow the convention [durationSearch] uses.
    List<Subtitle> cues = _subtitleItem.controller.subtitles;
    Duration cuePosition = _positionNotifier.value + subtitleDelay;
    int idx = cues.lastIndexWhere((cue) => cue.start <= cuePosition);
    if (idx == -1) {
      return;
    }

    // Step by INDEX once the playhead is already at a cue's start.
    // [_seekToCueStart] parks a millisecond inside the cue, so asking
    // again for "the last cue starting before the playhead" returns the
    // same cue and the button seeks to where it already is — there was
    // no way to walk back past the second sentence.
    if (cuePosition - cues[idx].start <= _cueLandingEpsilon * 2) {
      idx -= 1;
    }
    if (idx < 0) {
      return;
    }

    _seekToCueStart(cues[idx]);
  }

  /// Put the playhead at the start of [cue], and nothing else.
  ///
  /// Deliberately plain: it seeks to the cue's own start — a millisecond
  /// inside it, so the cue lookup cannot resolve to its neighbour — and
  /// leaves the displayed subtitle, the auto-pause state and playback to
  /// follow from the position. Earlier versions seeked short of the cue
  /// to compensate for the audio output starting a fraction of a second
  /// late, and every compensation cost something else: the sentence
  /// before being displayed, its pause re-firing, a press consumed. The
  /// audio files carry their own leading silence instead.
  void _seekToCueStart(Subtitle cue) {
    Duration target = _cueStartTargetFor(cue);

    _autoPauseTimer?.cancel();
    _autoPauseNotifier.value = null;
    _autoPauseMemory = null;
    _playerController.seekTo(target.isNegative ? Duration.zero : target);
  }

  /// Seek to the start of the next cue. Had the same whole-second
  /// truncation as [seekPrevSubtitle], which landed it up to a second
  /// SHORT of the cue it was aiming at — i.e. still inside the one the
  /// user was trying to leave.
  void seekNextSubtitle() {
    if (_durationNotifier.value < _positionNotifier.value) {
      return;
    }

    Duration cuePosition = _positionNotifier.value + subtitleDelay;
    int nextIdx = _subtitleItem.controller.subtitles
        .indexWhere((cue) => cue.start > cuePosition);
    if (nextIdx == -1) {
      return;
    }

    _seekToCueStart(_subtitleItem.controller.subtitles[nextIdx]);
  }
}
