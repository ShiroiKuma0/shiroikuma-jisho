import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// Highlighted text in a sentence.
class ClozeInsideField extends Field {
  /// Initialise this field with the predetermined and hardset values.
  ClozeInsideField._privateConstructor()
      : super(
          uniqueKey: key,
          label: () => t.hm_field_cloze_inside_label,
          description: () => t.hm_field_cloze_inside_desc,
          icon: Icons.dehaze,
        );

  /// Get the singleton instance of this field.
  static ClozeInsideField get instance => _instance;

  static final ClozeInsideField _instance =
      ClozeInsideField._privateConstructor();

  /// The unique key for this field.
  static const String key = 'cloze_inside';

  @override
  String? onCreatorOpenAction({
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required DictionaryHeading heading,
    required bool creatorJustLaunched,
    required String? dictionaryName,
  }) {
    if (creatorJustLaunched) {
      return appModel.getCurrentSentence().textInside;
    } else {
      return null;
    }
  }
}
