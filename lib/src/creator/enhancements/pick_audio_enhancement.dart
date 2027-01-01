import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/utils.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// An enhancement that can be used to select an audio file.
class PickAudioEnhancement extends AudioEnhancement {
  /// Initialise this enhancement with the hardset parameters.
  PickAudioEnhancement({required super.field})
      : super(
          uniqueKey: key,
          label: () => t.hm_enh_pick_audio_label,
          description: () => t.hm_enh_pick_audio_desc,
          icon: Icons.upload_file,
        );

  /// Used to identify this enhancement and to allow a constant value for the
  /// default mappings value of [AnkiMapping].
  static const String key = 'pick_audio';

  @override
  Future<void> enhanceCreatorParams({
    required BuildContext context,
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required EnhancementTriggerCause cause,
  }) async {
    AudioExportField audioField = field as AudioExportField;
    final pickedFile = await FileChoice.open(
      context,
      what: t.fd_kind_audio,
      endings: FileChoice.audio,
    );

    if (pickedFile == null) {
      return;
    }

    File file = File(pickedFile);

    Directory appDirDoc = await getApplicationSupportDirectory();
    String pickAudioPath = '${appDirDoc.path}/audioRecorder';
    Directory pickAudioDir = Directory(pickAudioPath);
    if (pickAudioDir.existsSync()) {
      pickAudioDir.deleteSync(recursive: true);
    }
    pickAudioDir.createSync(recursive: true);

    String timestamp = DateFormat('yyyyMMddTkkmmss').format(DateTime.now());
    Directory audioDir = Directory('$pickAudioPath/$timestamp');
    String audioPath = '${audioDir.path}/audio';
    audioDir.createSync(recursive: true);

    file.copySync(audioPath);
    File audioFile = File(audioPath);

    await audioField.setAudio(
      cause: cause,
      appModel: appModel,
      creatorModel: creatorModel,
      newAutoCannotOverride: false,
      generateAudio: () async {
        return audioFile;
      },
    );
  }

  @override
  Future<File?> fetchAudio({
    required AppModel appModel,
    required BuildContext context,
    required String term,
    required String reading,
  }) async {
    return null;
  }
}
