import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// Returns the word or phrase particular to a selected headword.
class TermField extends Field {
  /// Initialise this field with the predetermined and hardset values.
  TermField._privateConstructor()
      : super(
          uniqueKey: key,
          label: () => t.hm_field_term_label,
          description: () => t.hm_field_term_desc,
          icon: Icons.speaker_notes_outlined,
        );

  /// Get the singleton instance of this field.
  static TermField get instance => _instance;

  static final TermField _instance = TermField._privateConstructor();

  /// The unique key for this field.
  static const String key = 'term';

  @override
  String? onCreatorOpenAction({
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required DictionaryHeading heading,
    required bool creatorJustLaunched,
    required String? dictionaryName,
  }) {
    return heading.term;
  }
}
