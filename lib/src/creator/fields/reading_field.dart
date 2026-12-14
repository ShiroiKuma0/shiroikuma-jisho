import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// Used to track the current sentence context from the current playing media
/// in the application.
class ReadingField extends Field {
  /// Initialise this field with the predetermined and hardset values.
  ReadingField._privateConstructor()
      : super(
          uniqueKey: key,
          label: () => t.hm_field_reading_label,
          description: () => t.hm_field_reading_desc,
          icon: Icons.surround_sound_outlined,
        );

  /// Get the singleton instance of this field.
  static ReadingField get instance => _instance;

  static final ReadingField _instance = ReadingField._privateConstructor();

  /// The unique key for this field.
  static const String key = 'reading';

  @override
  String? onCreatorOpenAction({
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required DictionaryHeading heading,
    required bool creatorJustLaunched,
    required String? dictionaryName,
  }) {
    return heading.reading;
  }
}
