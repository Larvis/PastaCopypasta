# PastaCopypasta

**English** · [Русский](README.ru.md)

Local clipboard history for macOS 13 and later. Swift, AppKit and SwiftUI, no third-party dependencies. MIT license.

The interface is in English or Russian: it follows the system language, or pick one in Settings → Language.

<p align="center">
  <img src="docs/screenshots/en/history-light.png" width="360" alt="Clipboard history, light mode">
  <img src="docs/screenshots/en/history-dark.png" width="360" alt="Clipboard history, dark mode">
</p>

Text, links, images and groups of files in one list, with the source app's icon. The ✓ marks the item that is on the system clipboard right now, 📌 marks a pinned item, and ⌘1…⌘9 show the quick-paste number.

## Keyboard shortcuts

| Keys | What it does |
| --- | --- |
| Ctrl + Shift + V | Open the history on the current item (configurable in settings) |
| ↑ ↓ | Move through the list |
| Enter or ⌘V | Paste the selected item where the cursor was |
| ⌥Enter | Paste as plain text, without formatting |
| ⌘1 … ⌘9 | Paste item number 1…9 from the visible list (⌘, ⌥ or ⌃ in settings, or off) |
| ⌘P | Pin or unpin the selected item |
| ⌘⌫ | Delete the selected item |
| Esc | Close the panel |
| Type anything | Search the history |

Shortcuts use physical key positions, so they work the same in any keyboard layout (for example, Russian). Right-click an item for the same actions.

## Pinning and auto-cleanup

<p align="center">
  <img src="docs/screenshots/en/pinned.png" width="360" alt="Pinned items filter">
</p>

Pinned items stay until you unpin them: they are never removed by the item limit, the retention period or «Clear history». Unpinned items are deleted after the retention period chosen in settings (1, 7, 30 or 90 days, or never; 30 days by default) and beyond the item limit (100 by default).

## Privacy

- Items that the source app marks as concealed, transient or auto-generated are never saved. Password managers mark copied passwords this way.
- Nothing is saved from excluded apps. By default these are 1Password, Bitwarden, KeePassXC, LastPass, Keychain Access and Passwords; edit the list in settings. Excluding an app also removes its unpinned items that are already in the history.
- History stays on this Mac. The app has no network features.

## Build and install

There are no prebuilt downloads: the app is not signed with a Developer ID certificate, so build it yourself.

```sh
xcode-select --install
./scripts/build-app.sh universal
```

Skip the first command if the Command Line Tools are already installed. Without an argument the script builds for the current Mac only. The output is `dist/PastaCopypasta.app` and `dist/PastaCopypasta-<version>.dmg` with an Applications shortcut: open the DMG and drag the app into Applications. The version comes from `Resources/Info.plist`.

The app icon is `Resources/AppIcon.png` (1024×1024, transparent background); the `.icns` is generated from it automatically. To regenerate it from an image on a white background: `swift scripts/make-icon.swift source.png Resources/AppIcon.png`.

Builds use a local ad-hoc signature by default. With an ad-hoc signature macOS treats every rebuild as a new app and drops its Accessibility permission. To keep the permission across rebuilds, sign with a persistent code-signing certificate from your keychain: put its name into `.signing-identity` (one line, ignored by git) or pass it as `PASTA_SIGNING_IDENTITY`. List the available ones with `security find-identity -v -p codesigning`. Distribution outside your own Mac additionally needs a Developer ID certificate and notarization.

## Tests

```sh
./scripts/test.sh
```

Covers repeated copies, selection after a new copy, the item limit, auto-cleanup, pinning, concealed content, excluded apps, plain-text paste, saving and loading the history, and layout-independent shortcuts. The tests use a private pasteboard and a temporary folder, so the system clipboard and your saved history are not touched. XCTest is not required.

## Usage

| Action | Result |
| --- | --- |
| Copy in any app | The new item appears at the top and becomes current. Copying the same content again moves its item to the top. |
| Open PastaCopypasta in Finder, press Ctrl + Shift + V, or click the menu bar icon | Opens the panel under the menu bar with the current item selected. |
| Search | Matches content, type and app name. The filters above the list show items of one type. |
| ↑ ↓ arrows or click an item | Selects an item. Images and groups of files are previewed right in the list. |
| Trash button at the bottom left | Clears the history: click once, then confirm with “Clear all?” within 3 seconds. Pinned items stay. |
| Copy button | Puts the selected item on the system clipboard and closes the panel. Paste it with ⌘V. |
| Paste button, ⌘V or Enter while the history is open | Closes the panel and pastes the selected item into the active field of the app the history was opened from. Without Accessibility permission the item stays on the clipboard. |
| Esc | Closes the panel. |

<p align="center">
  <img src="docs/screenshots/en/search.png" width="360" alt="Search across file names">
  <img src="docs/screenshots/en/settings.png" width="300" alt="Settings window">
</p>

If an item carries the bundle identifier of its source app, the history shows that app's icon and name. Otherwise the app that was active when the copy was detected is treated as the source, and the tooltip marks it as probable. Items with no known source show an icon for their content type.

The menu bar icon dims while clipboard monitoring is off and pulses once on every new copy.

Settings are behind the gear button in the history panel: choose the language, change the shortcut, pick the quick-paste keys or turn them off, launch at login, turn clipboard monitoring on or off, set the history size and retention period, edit excluded apps and clear the history.

To paste from the open history, grant PastaCopypasta access in System Settings → Privacy & Security → Accessibility. The request button and current status are in PastaCopypasta settings. On macOS versions that control programmatic clipboard reading, allow PastaCopypasta clipboard access in the system prompt or in macOS settings.

## Data

History is stored at `~/Library/Application Support/PastaCopypasta/History.plist`. All available item formats are saved, including text, links, images, rich text and file references. Concealed items and items from excluded apps are skipped (see Privacy). Limits: 32 MB per item and 128 MB for the whole history; unpinned items also expire after the retention period. PastaCopypasta checks the clipboard four times per second, so several changes between checks may be recorded as one. Saved content is readable by the local user account. The app has no network features.
