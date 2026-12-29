<div align="center">
<img src="docs/icon.png" width="144" alt="Tuckbar icon">

# Tuckbar

**Tuck menu bar icons behind an arrow. Click it, and they drop down in a strip below the menu bar.**

[![CI](https://github.com/liangzr/Tuckbar/actions/workflows/ci.yml/badge.svg)](https://github.com/liangzr/Tuckbar/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/liangzr/Tuckbar?color=eb3b3b)](https://github.com/liangzr/Tuckbar/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-ff7a4d)](LICENSE)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-2b1512)

**[Website, with a menu bar you can try](https://liangzr.github.io/Tuckbar/)**

<img src="docs/demo.svg" width="840" alt="Animated illustration: clicking the arrow drops a strip with the hidden icons below the menu bar, and clicking it again tucks them away">
</div>

Tuckbar does one job: it hides the menu bar icons you rarely need and gets them back quickly. There are no profiles, triggers or widgets. It is plain Swift and AppKit without dependencies, and it makes no network connections.

## Install

Requires macOS 26 on Apple silicon.

1. Download `Tuckbar.zip` from the [latest release](https://github.com/liangzr/Tuckbar/releases/latest), unzip it and move `Tuckbar.app` to your Applications folder.
2. Open it. The app is not notarized by Apple, so macOS blocks the first launch. Go to **System Settings → Privacy & Security** and click **Open Anyway**. If you would rather not, [build it yourself](#build-from-source).
3. Grant the two permissions it asks for:

| Permission | Used for |
| --- | --- |
| Accessibility | Finding out which app owns an icon, moving icons and clicking them |
| Screen Recording | Drawing the hidden icons, and matching the strip to your menu bar |

Captured pictures stay in memory and are never written to disk.

Quit other menu bar managers first; two of them will fight over the same icons.

## Use

| Do this | To |
| --- | --- |
| Click the arrow | Show the hidden icons. Click them there as usual, with either button |
| Option-click the arrow | Include the always hidden icons |
| Right-click the arrow | Open the settings or quit |
| Hold <kbd>⌘</kbd> over the menu bar and drag | Rearrange icons in place |
| Open the app again | Get to the settings when the arrow is out of reach |

**In the menu bar**, whatever you drop left of the divider is hidden. If the arrow is the leftmost visible icon, dropping something directly left of it hides it too.

**In the settings**, drag icons between three rows: *Shown*, *Hidden* and *Always Hidden*. Two tiles are special. The arrow can stand anywhere among the shown icons, and icons of new apps appear wherever you put *New Items*. The strip either matches the menu bar or uses Liquid Glass.

Quitting Tuckbar puts every icon back.

## How it works

- **Hiding.** An invisible, very wide status item sits left of the visible icons and pushes everything beyond it off screen. If Tuckbar quits or crashes, that item disappears and the icons come back on their own.
- **Moving.** Tuckbar sends the same Command-drag you would do by hand, addressed to the icon's window, so your pointer stays where it is.
- **Order.** Your layout is saved. When macOS or an app shuffles the icons, Tuckbar moves the fewest icons needed to restore it, and waits while you are in full screen or have a menu open.
- **Clicking a hidden icon.** The icon is brought next to the arrow, clicked, and tucked away again five seconds after its menu closes.

## Limits

- macOS does not allow privacy indicators, such as the microphone one, to be hidden. You can still choose where they stand.
- Reading and moving other apps' icons relies on private macOS interfaces. A macOS update can break it.
- It has been tested on a single display with a dark menu bar. Multiple displays, notched displays and light menu bars are untested; [reports are welcome](https://github.com/liangzr/Tuckbar/issues).

## Build from source

You need Xcode 26 or its command line tools.

```sh
git clone https://github.com/liangzr/Tuckbar.git
cd Tuckbar
scripts/build.sh          # builds and signs ~/Applications/Tuckbar.app
open ~/Applications/Tuckbar.app
```

Without a certificate the build is signed ad hoc, and macOS asks for the permissions again after every rebuild. Set `CODESIGN_IDENTITY` to the name of a code signing certificate to avoid that. See [CONTRIBUTING.md](CONTRIBUTING.md) for the rest.

## License

[MIT](LICENSE). Tuckbar is inspired by Bartender but not affiliated with it, nor with other projects named Tuckbar.
