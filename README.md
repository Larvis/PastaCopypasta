# PastaCopypasta

**English** · [Русский](README.ru.md)

Local clipboard history for macOS 13 and later. Swift, AppKit and SwiftUI, no third-party dependencies. MIT license.

The app interface is in Russian.

<p align="center">
  <img src="docs/screenshots/history-light.png" width="360" alt="Clipboard history, light mode">
  <img src="docs/screenshots/history-dark.png" width="360" alt="Clipboard history, dark mode">
</p>

Text, links, images and groups of files in one list, with the source app's icon. The ✓ marks the item that is on the system clipboard right now.

## Keyboard shortcuts

| Keys | What it does |
| --- | --- |
| Ctrl + Shift + V | Open the history on the current item (configurable in settings) |
| ↑ ↓ | Move through the list |
| Enter or ⌘V | Paste the selected item where the cursor was |
| Esc | Close the panel |
| Type anything | Search the history |

## Build and install

There are no prebuilt downloads: the app is not signed with a Developer ID certificate, so build it yourself.

```sh
xcode-select --install
./scripts/build-app.sh universal
```

Skip the first command if the Command Line Tools are already installed. Without an argument the script builds for the current Mac only. The output is `dist/PastaCopypasta.app` and `dist/PastaCopypasta-<version>.dmg` with an Applications shortcut: open the DMG and drag the app into Applications. The version comes from `Resources/Info.plist`.

The app icon is `Resources/AppIcon.png` (1024×1024, transparent background); the `.icns` is generated from it automatically. To regenerate it from an image on a white background: `swift scripts/make-icon.swift source.png Resources/AppIcon.png`.

Builds use a local ad-hoc signature by default. To distribute with a Developer ID, set `PASTA_SIGNING_IDENTITY` and notarize the app.

## Usage

| Action | Result |
| --- | --- |
| Copy in any app | The new item appears at the top and becomes current. Copying the same content again moves its item to the top. |
| Open PastaCopypasta in Finder, press Ctrl + Shift + V, or click the menu bar icon | Opens the panel under the menu bar with the current item selected. |
| Search | Matches content, type and app name. The filters above the list show items of one type. |
| ↑ ↓ arrows or click an item | Selects an item. Images and groups of files are previewed right in the list. |
| Copy button («Скопировать») | Puts the selected item on the system clipboard and closes the panel. Paste it with ⌘V. |
| Paste button («Вставить»), ⌘V or Enter while the history is open | Pastes the selected item into the active field of the app the history was opened from. If that app has changed or auto-paste lacks permission, the item stays on the clipboard. |
| Esc | Closes the panel. |

<p align="center">
  <img src="docs/screenshots/search.png" width="360" alt="Search across file names">
  <img src="docs/screenshots/settings.png" width="400" alt="Settings window">
</p>

If an item carries the bundle identifier of its source app, the history shows that app's icon and name. Otherwise the app that was active when the copy was detected is treated as the source, and the tooltip marks it as probable. Items with no known source show an icon for their content type.

Settings are behind the gear button in the history panel: change the shortcut, launch at login, pause recording, set the history size and clear the history.

To paste from the open history, grant PastaCopypasta access in System Settings → Privacy & Security → Accessibility. The request button and current status are in PastaCopypasta settings. On macOS versions that control programmatic clipboard reading, allow PastaCopypasta clipboard access in the system prompt or in macOS settings.

## Data

History is stored at `~/Library/Application Support/PastaCopypasta/History.plist`. All available item formats are saved, including text, links, images, rich text and file references. Items that the source app marks as concealed, transient or auto-generated are skipped. Limits: 32 MB per item and 128 MB for the whole history. PastaCopypasta checks the clipboard four times per second, so several changes between checks may be recorded as one. Saved content is readable by the local user account. The app has no network features.
