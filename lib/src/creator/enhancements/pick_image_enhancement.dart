import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/utils.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:network_to_file_image/network_to_file_image.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// An enhancement that can be used to select a picture with the
class PickImageEnhancement extends ImageEnhancement {
  /// Initialise this enhancement with the hardset parameters.
  PickImageEnhancement()
      : super(
          uniqueKey: key,
          label: () => t.hm_enh_pick_image_label,
          description: () => t.hm_enh_pick_image_desc,
          icon: Icons.upload_file,
          field: ImageField.instance,
        );

  /// Used to identify this enhancement and to allow a constant value for the
  /// default mappings value of [AnkiMapping].
  static const String key = 'pick_image';

  @override
  Future<void> enhanceCreatorParams({
    required BuildContext context,
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required EnhancementTriggerCause cause,
  }) async {
    ImageExportField imageField = field as ImageExportField;
    final pickedFile = await FileChoice.open(
      context,
      what: t.fd_kind_picture,
      endings: FileChoice.pictures,
      pictures: true,
    );

    if (pickedFile == null) {
      return;
    }

    Directory appDirDoc = await getApplicationSupportDirectory();
    String pickImagePath = '${appDirDoc.path}/imagePicker';
    Directory pickImageDir = Directory(pickImagePath);
    if (pickImageDir.existsSync()) {
      pickImageDir.deleteSync(recursive: true);
    }
    pickImageDir.createSync(recursive: true);

    String timestamp = DateFormat('yyyyMMddTkkmmss').format(DateTime.now());
    Directory imageDir = Directory('$pickImagePath/$timestamp');
    String imagePath = '${imageDir.path}/image';
    imageDir.createSync(recursive: true);

    await File(pickedFile).copy(imagePath);
    File pickedImage = File(imagePath);

    await imageField.setImages(
      cause: cause,
      appModel: appModel,
      creatorModel: creatorModel,
      newAutoCannotOverride: false,
      generateImages: () async {
        List<NetworkToFileImage> images = [
          NetworkToFileImage(file: pickedImage),
        ];

        return images;
      },
    );
  }

  @override
  Future<List<NetworkToFileImage>> fetchImages({
    required AppModel appModel,
    String? searchTerm,
  }) async {
    throw UnimplementedError();
  }
}
