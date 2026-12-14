import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:material_floating_search_bar_2/material_floating_search_bar_2.dart';
import 'package:shiroikumanojisho/media.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/pages.dart';
import 'package:shiroikumanojisho/utils.dart';
import 'package:filesystem_picker/filesystem_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// A media source that allows the user to watch videos in their local device
/// storage.
class PlayerLocalMediaSource extends PlayerMediaSource {
  /// Define this media source.
  PlayerLocalMediaSource._privateConstructor()
      : super(
          uniqueKey: 'player_local_media',
          sourceName: 'Local video files',
          description: 'Play videos sourced from local device storage.',
          icon: Icons.storage,
          implementsSearch: false,
          implementsHistory: true,
        );

  /// Get the singleton instance of this media type.
  static PlayerLocalMediaSource get instance => _instance;

  @override
  String getLocalisedSourceName(AppModel appModel) => t.rd_source_local_video_name;

  @override
  String getLocalisedDescription(AppModel appModel) =>
      t.rd_source_local_video_description;

  static final PlayerLocalMediaSource _instance =
      PlayerLocalMediaSource._privateConstructor();

  /// Flag for when the player is currently busy processing subtitles. Image
  /// and audio export cannot be done when this flag is on, so a toast is
  /// shown.
  bool isProcessingEmbeddedSubtitles = false;

  @override
  List<Widget> getActions({
    required BuildContext context,
    required WidgetRef ref,
    required AppModel appModel,
  }) {
    return [
      buildSettingsButton(
        appModel: appModel,
        context: context,
        ref: ref,
      ),
      buildPickVideoButton(
        context: context,
        ref: ref,
        appModel: appModel,
      ),
    ];
  }

  /// Allows user to pick a video file.
  Widget buildPickVideoButton({
    required BuildContext context,
    required WidgetRef ref,
    required AppModel appModel,
  }) {
    return FloatingSearchBarAction(
      showIfOpened: true,
      child: JidoujishoIconButton(
        size: Theme.of(context).textTheme.titleLarge?.fontSize,
        tooltip: t.pick_video_file,
        icon: Icons.perm_media,
        onTap: () => pickVideoFile(
          context: context,
          appModel: appModel,
          ref: ref,
          pushReplacement: false,
        ),
      ),
    );
  }

  @override
  Future<void> onSearchBarTap({
    required BuildContext context,
    required WidgetRef ref,
    required AppModel appModel,
  }) async {
    pickVideoFile(
      context: context,
      appModel: appModel,
      ref: ref,
      pushReplacement: false,
    );
  }

  /// Used to generate a thumbnail for a video file.
  Future<void> generateThumbnail(String inputPath, String targetPath) async {
    String timestamp =
        JidoujishoTimeFormat.getFfmpegTimestamp(const Duration(seconds: 30));

    String command =
        '-ss $timestamp -y -i "$inputPath" -frames:v 1 -q:v 2 "$targetPath"';

    final session = await FFmpegKit.execute(command);
    String output = await session.getOutput() ?? '';

    if (output.contains('Output file is empty, nothing was encoded')) {
      String timestamp =
          JidoujishoTimeFormat.getFfmpegTimestamp(const Duration(seconds: 1));

      String command =
          '-ss $timestamp -y -i "$inputPath" -frames:v 1 -q:v 2 "$targetPath"';
      await FFmpegKit.execute(command);
    }
  }

  /// Build a fresh [MediaItem] for a local media file. [title] names the
  /// item in history and in the player; without one the file's basename is
  /// used, which is what the file picker wants.
  MediaItem getMediaItemFromPath(String filePath, {String? title}) {
    return MediaItem(
      canDelete: true,
      canEdit: false,
      mediaTypeIdentifier: mediaType.uniqueKey,
      mediaSourceIdentifier: uniqueKey,
      mediaIdentifier: filePath,
      position: 0,
      duration: 0,
      title: title ?? path.basenameWithoutExtension(filePath),
    );
  }

  /// Generate and set the override thumbnail for a local media item.
  ///
  /// [generateThumbnail] encodes nothing at all for a file with no video
  /// stream — an audio-only 言語島 island, a picked MP3 — and copying that
  /// empty file over as the override would leave the item with a thumbnail
  /// that cannot be decoded. Leave the override unset in that case so the
  /// transparent placeholder is used instead.
  Future<void> prepareThumbnail({
    required AppModel appModel,
    required MediaItem item,
  }) async {
    File thumbnailFile = appModel.getThumbnailFile();

    if (thumbnailFile.existsSync()) {
      thumbnailFile.deleteSync();
    }
    thumbnailFile.createSync(recursive: true);

    await generateThumbnail(item.mediaIdentifier, thumbnailFile.path);

    if (!thumbnailFile.existsSync() || thumbnailFile.lengthSync() == 0) {
      return;
    }

    await setOverrideThumbnailFromMediaItem(
      appModel: appModel,
      item: item,
      file: thumbnailFile,
      clearOverrideImage: false,
    );
  }

  /// Pick a video file with a built-in file picker.
  Future<void> pickVideoFile({
    required BuildContext context,
    required AppModel appModel,
    required WidgetRef ref,
    required bool pushReplacement,
    Directory? directory,
    FutureOr Function(String)? onFileSelected,
  }) async {
    List<Directory> rootDirectories =
        await appModel.getFilePickerDirectoriesForMediaType(mediaType);

    if (directory != null) {
      if (rootDirectories.isNotEmpty &&
          rootDirectories.first.path != directory.path) {
        rootDirectories.insert(0, directory);
      }
    }

    List<String> usedFiles = appModel
        .getMediaSourceHistory(mediaSource: this)
        .map((item) => item.mediaIdentifier)
        .toList();
    Iterable<String>? filePaths;
    if (context.mounted) {
      filePaths = await FilesystemPicker.open(
        allowedExtensions: allowedExtensions,
        context: context,
        rootDirectories: rootDirectories,
        fsType: FilesystemType.file,
        title: '',
        pickText: t.dialog_select,
        cancelText: t.dialog_cancel,
        themeData: Theme.of(context),
        folderIconColor: Theme.of(context).colorScheme.primary,
        usedFiles: usedFiles,
        currentActiveFile: appModel.currentMediaItem?.mediaIdentifier,
      );
    }

    if (filePaths == null || filePaths.isEmpty) {
      return;
    }

    String filePath = filePaths.first;
    await onFileSelected?.call(filePath);
    appModel.setLastPickedDirectory(
      type: PlayerMediaType.instance,
      directory: Directory(path.dirname(filePath)),
    );

    MediaItem? item = appModel
        .getMediaTypeHistory(mediaType: mediaType)
        .firstWhereOrNull((item) => item.mediaIdentifier == filePath);
    if (item == null) {
      item = getMediaItemFromPath(filePath);
      await prepareThumbnail(appModel: appModel, item: item);
    }

    await appModel.openMedia(
      pushReplacement: pushReplacement,
      ref: ref,
      mediaSource: this,
      item: item,
    );
  }

  @override
  BaseSourcePage buildLaunchPage({
    MediaItem? item,
  }) {
    return PlayerSourcePage(
      item: item,
      source: this,
      useHistory: true,
    );
  }

  /// Used to filter the files found in a directory.
  List<String> allowedExtensions = const [
    '.3gp',
    '.aaf',
    '.asf',
    '.avchd',
    '.avi',
    '.drc',
    '.flv',
    '.m2v',
    '.m4v',
    '.mkv',
    '.mng',
    '.mov',
    '.mp2',
    '.mp4',
    '.mpe',
    '.it',
    '.m3u',
    '.mpeg',
    '.mpg',
    '.mpv',
    '.mxf',
    '.nsv',
    '.ogg',
    '.ogv',
    '.ogm',
    '.qt',
    '.rm',
    '.rmvb',
    '.svi',
    '.vob',
    '.webm',
    '.wmv',
    '.yuv',
    '.wav',
    '.bwf',
    '.raw',
    '.aiff',
    '.flac',
    '.m4a',
    '.pac',
    '.tta',
    '.wv',
    '.ast',
    '.aac',
    '.mp3',
    '.mid',
    '.mod',
    '.mpa',
    '.amr',
    '.s3m',
    '.act',
    '.au',
    '.dct',
    '.dss',
    '.gsm',
    '.m4p',
    '.mmf',
    '.mpc',
    '.oga',
    '.opus',
    '.ra',
    '.sln',
    '.vox',
    '.m4b',
    '.ape',
  ];

  @override
  Future<VlcPlayerController> preparePlayerController({
    required AppModel appModel,
    required WidgetRef ref,
    required MediaItem item,
  }) async {
    // "Within ten seconds of the end" only means something once a
    // duration is known. With none recorded (zero), every saved position
    // read as past the end and the video restarted from the beginning.
    int startTime = item.position;
    if (item.duration > 0 && item.duration - item.position < 10) {
      startTime = 0;
    }

    List<String> videoParams = [
      VlcVideoOptions.dropLateFrames(false),
      VlcVideoOptions.skipFrames(false),
    ];
    List<String> advancedParams = [
      '--start-time=$startTime',
      VlcAdvancedOptions.networkCaching(10000),
    ];
    List<String> soutParams = [
      '--start-time=$startTime',
      VlcStreamOutputOptions.soutMuxCaching(10000),
    ];
    List<String> audioParams = [
      '--audio-language=${appModel.targetLanguage.languageCode},${appModel.appLocale.languageCode}',
      '--sub-track=99999',
      if (appModel.playerUseOpenSLES) '--aout=opensles'
    ];

    return VlcPlayerController.file(
      File(item.mediaIdentifier),
      hwAcc: appModel.playerHardwareAcceleration ? HwAcc.auto : HwAcc.disabled,
      allowBackgroundPlayback: appModel.playerBackgroundPlay,
      options: VlcPlayerOptions(
        advanced: VlcAdvancedOptions(advancedParams),
        audio: VlcAudioOptions(audioParams),
        sout: VlcStreamOutputOptions(soutParams),
        video: VlcVideoOptions(videoParams),
      ),
    );
  }

  @override
  Future<List<SubtitleItem>> prepareSubtitles({
    required AppModel appModel,
    required WidgetRef ref,
    required MediaItem item,
  }) async {
    List<SubtitleItem> items = [];

    File videoFile = File(item.mediaIdentifier);
    Directory directory = Directory(path.dirname(videoFile.path));

    List<FileSystemEntity> entityList = directory.listSync();

    String videoFileBasename = path.basenameWithoutExtension(videoFile.path);

    List<FileSystemEntity> matchingEntities = entityList.where((entity) {
      return entity is File &&
          path.basename(entity.path).startsWith(videoFileBasename) &&
          (path.extension(entity.path).toLowerCase() == '.ass' ||
              path.extension(entity.path).toLowerCase() == '.srt') &&
          videoFile.path != entity.path;
    }).toList();

    for (FileSystemEntity file in matchingEntities) {
      if (file is File) {
        String metadata =
            path.basename(file.path).replaceAll(videoFileBasename, '');
        SubtitleItem? item = await SubtitleUtils.subtitlesFromFile(
          file: file,
          metadata: metadata,
          type: SubtitleItemType.externalSubtitle,
        );
        items.add(item);
      }
    }

    // OCR'd image-subtitle sidecars normally land next to the video
    // (covered by the scan above), but fall back to the app-internal
    // `ocrSubtitles/` directory when the video's directory is not
    // writable — pick those up too so they keep auto-loading. One
    // sidecar per OCR'd track (`<basename>.ocr-sN-lang.srt`).
    Directory appDocDir = await getApplicationDocumentsDirectory();
    Directory ocrDir = Directory('${appDocDir.path}/ocrSubtitles');
    if (ocrDir.existsSync()) {
      for (FileSystemEntity entity in ocrDir.listSync()) {
        if (entity is File &&
            path.basename(entity.path).startsWith(videoFileBasename) &&
            path.extension(entity.path).toLowerCase() == '.srt') {
          items.add(
            await SubtitleUtils.subtitlesFromFile(
              file: entity,
              metadata: path
                  .basename(entity.path)
                  .replaceAll(videoFileBasename, ''),
              type: SubtitleItemType.externalSubtitle,
            ),
          );
        }
      }
    }

    return items;
  }

  @override
  String getDisplaySubtitleFromMediaItem(MediaItem item) {
    return path.dirname(item.mediaIdentifier);
  }
}
