import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/creator.dart';
import 'package:shiroikumanojisho/dictionary.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/i18n/strings.g.dart';

/// An enhancement used as a shortcut for adding text items to the Stash.
class AddToStashAction extends QuickAction {
  /// Initialise this enhancement with the hardset parameters.
  AddToStashAction()
      : super(
          uniqueKey: key,
          label: () => t.hm_action_add_to_stash_label,
          description:
              () => t.hm_action_add_to_stash_desc,
          icon: Icons.bookmark_add,
        );

  /// Used to identify this enhancement and to allow a constant value for the
  /// default mappings value of [AnkiMapping].
  static const String key = 'add_to_stash';

  @override
  Future<Color?> getIconColor({
    required AppModel appModel,
    required DictionaryHeading heading,
  }) async {
    if (appModel.isTermInStash(heading.term)) {
      return Colors.red;
    } else {
      return null;
    }
  }

  @override
  Future<void> executeAction({
    required BuildContext context,
    required WidgetRef ref,
    required AppModel appModel,
    required CreatorModel creatorModel,
    required DictionaryHeading heading,
    required String? dictionaryName,
  }) async {
    if (!appModel.isTermInStash(heading.term)) {
      appModel.addToStash(terms: [heading.term]);
    } else {
      appModel.removeFromStash(term: heading.term);
    }
  }
}
