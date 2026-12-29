# Sister-app contract: which entry is on the screen, and the link that opens it

First shipped in 白い熊 辞書 **1.10.1+000**. Built for the 自動改名 screenshots of 白い熊 自由作業盤: at the
moment of a screenshot it asks the app in front what it shows, and keeps the answer with the
picture; “Open link” on the picture (白い熊 書類管理) opens the entry again.

Implementation: `android/app/src/main/java/shiroikuma/jisho/ScreenState.java` (the method),
`AutomationProvider.java` (the dispatch), `lib/src/utils/misc/screen_entry.dart` (the answer and the
link), `openEntryLink` in `lib/main.dart` and the `shiroikuma-jisho` filter in
`AndroidManifest.xml` (opening the link). Change this file together with them. The general contract
of `screen_state` across the family is `docs/enriched-screenshots.md` in 自由作業盤.

## 1. The method `screen_state`

| Item | Value |
| --- | --- |
| Authority | `shiroikuma.jisho.automation` |
| Call | `ContentResolver.call(Uri.parse("content://shiroikuma.jisho.automation"), "screen_state", null, Bundle())` |
| Caller | Pinned by package name and signing certificate (`AutomationCallers.java`): `shiroikuma.jiyusagyoban`, `shiroikuma.oyokanri`. Anyone else — `adb shell content call` included — gets `ERROR:caller …`. |
| Not gated by | The 自動化 export switch and token in 辞書’s UI settings. The answer exports none of 白い熊’s data. |
| Listed in | `describe` → `"methods": ["describe", "export", "import", "cancel", "screen_state"]` (the key is absent in older builds). |

The answer is a flat `Bundle` of strings.

| Key | Value |
| --- | --- |
| `result` | `OK`, or `ERROR:<why>` — an error means “no link”, never a fault. |
| `kind` | `entry` |
| `title` | The headword as the entry page shows it: `食べる`, `熊`. |
| `reading` | A word: its reading as the dictionary gives it (`たべる`); may be empty. A Kanji: its first on’yomi, else its first kun’yomi without the okurigana mark (`ユウ`, `くま`); empty when the Kanji dictionary gives none. |
| `entry_kind` | `word` (the full entry page) or `kanji` (the Kanji page). |
| `language` | The language the entry was looked up in, a bare BCP 47 code: `ja`. |
| `url` | The link of §2 for exactly this entry. |
| `from_text` | Only when the entry was reached from a sentence of a book, video or page open in 辞書: that sentence. |
| `from_title` | With `from_text`: the title of that book, video or page, when it has one. |
| `from_app` | With `from_text`: `shiroikuma.jisho` — the sentence was read in 辞書 itself. |
| `from_link` | Never sent so far: 辞書 has no link that opens a book or video at a sentence. |

Errors:

- `ERROR:no entry on the screen` — anything but an entry page is in front: the search list, the
  home screen, a book, the settings, a dialog or menu over an entry, or 辞書 is not visible.
- `ERROR:busy` — the UI did not answer within 1.5 s.

It answers from what is on the screen at that moment and starts nothing. The sentence is the one the
look-up chain started from; it is not sent for a word that came from another app (text selection,
share, a link), whose text 辞書 does not hold as a sentence.

## 2. The link that opens one entry

```
shiroikuma-jisho://entry?term=<headword>&reading=<reading>&kind=<word|kanji>&language=<code>
```

- Every value is percent-encoded UTF-8; the link has no spaces (a space is `%20`).
- `term` is required. `reading` may be empty or absent: the first entry for the headword in
  白い熊’s dictionary order is opened. `kind` absent means `word`. `language` absent means the
  app’s target language.
- Open it with `Intent(Intent.ACTION_VIEW, Uri.parse(url)).setPackage("shiroikuma.jisho")`. The
  exported `MainActivity` takes it (categories `DEFAULT` and `BROWSABLE`), also from a cold start.
- The entry opens on top of whatever 辞書 has open; Back and the close button return to the calling
  app and leave that untouched, as for a word sent from another app.
- A word that no dictionary has any more (or not with that reading and not with any), and a Kanji
  without an entry in a Kanji dictionary, open the search for `term` instead.

Example: `shiroikuma-jisho://entry?term=%E9%A3%9F%E3%81%B9%E3%82%8B&reading=%E3%81%9F%E3%81%B9%E3%82%8B&kind=word&language=ja`

## 3. Verification

`adb shell content call` cannot reach the method (the caller pin). The link can be tried alone:

```
adb shell am start -a android.intent.action.VIEW \
  -d 'shiroikuma-jisho://entry?term=%E9%A3%9F%E3%81%B9%E3%82%8B&reading=%E3%81%9F%E3%81%B9%E3%82%8B&kind=word&language=ja' shiroikuma.jisho
```
