import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// Returns information about the current context in human-readable format
class ContextField extends Field {
  /// Initialise this field with the predetermined and hardset values.
  ContextField._privateConstructor()
      : super(
          uniqueKey: key,
          label: () => t.hm_field_context_label,
          description: () => t.hm_field_context_desc,
          icon: Icons.perm_media,
        );

  /// Get the singleton instance of this field.
  static ContextField get instance => _instance;

  static final ContextField _instance = ContextField._privateConstructor();

  /// The unique key for this field.
  static const String key = 'context';

  @override
  String? onCreatorOpenAction({
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required DictionaryHeading heading,
    required bool creatorJustLaunched,
    required String? dictionaryName,
  }) {
    if (appModel.currentMediaItem != null) {
      return appModel.currentMediaItem!.title;
    } else {
      return '';
    }
  }
}
