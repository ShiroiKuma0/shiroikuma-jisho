import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// Used to track the current sentence context from the current playing media
/// in the application.
class SentenceField extends Field {
  /// Initialise this field with the predetermined and hardset values.
  SentenceField._privateConstructor()
      : super(
          uniqueKey: key,
          label: () => t.hm_field_sentence_label,
          description:
              () => t.hm_field_sentence_desc,
          icon: Icons.format_align_center,
        );

  /// Get the singleton instance of this field.
  static SentenceField get instance => _instance;

  static final SentenceField _instance = SentenceField._privateConstructor();

  /// The unique key for this field.
  static const String key = 'sentence';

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
      return appModel.getCurrentSentence().text.trim();
    } else {
      return null;
    }
  }
}
