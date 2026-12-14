import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// Supplies supplementary data that may be useful to include in a card.
class NotesField extends Field {
  /// Initialise this field with the predeAudioined and hardset values.
  NotesField._privateConstructor()
      : super(
          uniqueKey: key,
          label: () => t.hm_field_notes_label,
          description: () => t.hm_field_notes_desc,
          icon: Icons.description,
        );

  /// Get the singleton instance of this field.
  static NotesField get instance => _instance;

  static final NotesField _instance = NotesField._privateConstructor();

  /// The unique key for this field.
  static const String key = 'notes';

  @override
  String? onCreatorOpenAction({
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required DictionaryHeading heading,
    required bool creatorJustLaunched,
    required String? dictionaryName,
  }) {
    return null;
  }
}
