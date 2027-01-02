import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiroikumanojisho/models.dart';

/// Draws [child] without the phone's font size: dictionary content has font
/// sizes of its own, set in the UI settings or by pinching, and only the
/// app's text size counts on top of them.
class DictionaryText extends ConsumerWidget {
  /// Wrap a piece of dictionary content.
  const DictionaryText({required this.child, super.key});

  /// The content.
  final Widget child;

  /// The text scale of dictionary content.
  static TextScaler scaler(AppModel appModel) => UiThemeSettings.textScaler(
    TextScaler.noScaling,
    appModel.uiTheme.fontScale,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: scaler(ref.watch(appProvider))),
    child: child,
  );
}
