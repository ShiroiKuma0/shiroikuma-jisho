import 'package:flutter/material.dart';
import 'package:shiroikumanojisho/models.dart';
import 'package:shiroikumanojisho/utils.dart';

/// One language of the app-language dialog.
class _AppLanguage {
  const _AppLanguage(this.tag, this.shownTag, this.name, this.country, this.flag);

  /// What is stored and applied.
  final String tag;

  /// The tag shown at the right, with the language's main country.
  final String shownTag;

  /// The language in its own words.
  final String name;

  /// Its country, in its own words.
  final String country;

  /// The bundled flag image.
  final String flag;
}

const List<_AppLanguage> _pinned = [
  _AppLanguage('ja', 'ja-JP', '日本語', '日本', 'assets/flags/sk_flag_jp.png'),
  _AppLanguage('en', 'en-US', 'English', 'United States', 'assets/flags/sk_flag_us.png'),
];

/// How the app's present language reads on its row of the UI page.
String appLanguageName(AppModel appModel) {
  final String tag = appModel.appLanguage;
  for (final language in _pinned) {
    if (language.tag == tag) return language.name;
  }
  return t.app_language_system;
}

/// Let the person choose the app's language: 日本語 and English as two
/// pills that never scroll, and under them a framed box with “System
/// default”. A choice applies at once and closes the dialog.
Future<void> showAppLanguageDialog(BuildContext context, AppModel appModel) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      final pills = PillTheme.of(context);
      final String current = appModel.appLanguage;
      final double size =
          Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14;

      void choose(String tag) {
        Navigator.pop(context);
        appModel.setAppLanguage(tag);
      }

      Widget mark(bool selected) => Container(
        width: size * 1.3,
        height: size * 1.3,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? pills.frame : pills.switchOff,
            width: 2,
          ),
        ),
        alignment: Alignment.center,
        child: selected
            ? Container(
                width: size * 0.6,
                height: size * 0.6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: pills.frame,
                ),
              )
            : null,
      );

      Widget row({
        required bool selected,
        required Widget picture,
        required String name,
        String? country,
        String? tag,
      }) => Row(
        children: [
          mark(selected),
          SizedBox(width: size * 0.7),
          SizedBox(width: size * 1.9, height: size * 1.9, child: picture),
          SizedBox(width: size * 0.7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: pills.label,
                    fontSize: size * 1.1,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                if (country != null)
                  Text(
                    country,
                    style: TextStyle(color: pills.note, fontSize: size * 0.85),
                  ),
              ],
            ),
          ),
          if (tag != null)
            Text(
              tag,
              style: TextStyle(
                color: pills.note,
                fontSize: size * 0.85,
                fontFamily: 'monospace',
              ),
            ),
        ],
      );

      Widget pill({required bool selected, required Widget child, required VoidCallback onTap}) =>
          Material(
            color: Colors.transparent,
            shape: StadiumBorder(
              side: BorderSide(
                color: pills.frame,
                width: selected ? kPillMainWidth : kPillRegularWidth,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              splashColor: pills.frame.withValues(alpha: 0.3),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: size,
                  vertical: size * 0.5,
                ),
                child: child,
              ),
            ),
          );

      final bool system = current.isEmpty ||
          !_pinned.any((language) => language.tag == current);
      final Widget systemRow = row(
        selected: system,
        picture: Icon(Icons.public, color: pills.role(MenuRole.contact), size: size * 1.7),
        name: t.app_language_system,
      );

      return PillDialog(
        title: Row(
          children: [
            Icon(Icons.public, color: pills.role(MenuRole.contact)),
            const SizedBox(width: 8),
            Expanded(child: Text(t.app_language)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final language in _pinned) ...[
              pill(
                selected: language.tag == current,
                onTap: () => choose(language.tag),
                child: row(
                  selected: language.tag == current,
                  picture: Image.asset(language.flag),
                  name: language.name,
                  country: language.country,
                  tag: language.shownTag,
                ),
              ),
              SizedBox(height: size * 0.6),
            ],
            Flexible(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: pills.frame, width: kPillRegularWidth),
                  borderRadius: BorderRadius.circular(size),
                ),
                padding: EdgeInsets.all(size * 0.4),
                child: SingleChildScrollView(
                  child: system
                      ? pill(
                          selected: true,
                          onTap: () => choose(''),
                          child: systemRow,
                        )
                      : InkWell(
                          onTap: () => choose(''),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: size,
                              vertical: size * 0.5,
                            ),
                            child: systemRow,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t.dialog_cancel),
          ),
        ],
      );
    },
  );
}
