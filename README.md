# Leaf

A retro file and media browser for macOS that flips through covers, written in Swift.

- Flip through any folder as a 3D carousel, with a sortable file list below
- Or view it as icons, a list or columns
- Browse Music and Movies found by Spotlight, with built-in playback
- Saved searches for recent files, images, movies and documents
- Quick Look, search, and optional subfolder browsing

Requires macOS 15 or later. The build script produces an app for both Apple Silicon and Intel.

## Install

Download the DMG from [Releases](https://github.com/gr1tz/Leaf/releases) when one is available, or build it yourself (see below).

The app is not notarized by Apple, so macOS blocks the first launch of a downloaded copy:

1. Drag Leaf to Applications and try to open it. Dismiss the warning.
2. Open **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
3. Confirm with your password.

Only do this for a copy you downloaded from this repository.

## Shortcuts

| Keys | Action |
|---|---|
| ⌘O | Open folder |
| ⌘F | Find |
| ⌘Y | Quick Look |
| ⌘↓ | Open selected file |
| ⇧⌘R | Show in Finder |
| ⌘[ / ⌘] | Back / Forward |
| ⌘1 / ⌘2 | Music / Movies |
| ⌘P | Play or pause |
| ⌥⌘1 to ⌥⌘4 | View as icons, list, columns or Cover Flow |

## Build

Open `Leaf.xcodeproj` in Xcode, or build the DMG with:

```sh
./scripts/build-dmg.sh
```

The DMG is written to `dist/`.

## License

[MIT](LICENSE)

---

Not affiliated with Apple. Finder, Mac and macOS are trademarks of Apple Inc.
