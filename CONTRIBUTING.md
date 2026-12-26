# Contributing

Bug reports and small, focused pull requests are welcome. Tuckbar deliberately does one thing, so please open an issue before working on a new feature.

## Scripts

| Command | What it does |
| --- | --- |
| `scripts/build.sh` | Builds and signs `~/Applications/Tuckbar.app`. Set `DEST` for another folder |
| `scripts/test.sh` | Runs the layout tests |
| `swift scripts/icon.swift` | Redraws the icon and the social preview |

`TESTING=1 scripts/build.sh` adds the hooks in `Sources/TestHooks.swift`, which let any local process drive the app. Never distribute such a build.

## Where things are

| File | Responsibility |
| --- | --- |
| `Layout.swift` | The saved order, and the moves that restore it. No UI, fully tested |
| `Controller.swift` | The arrow and divider, keeping the menu bar in order, opening the strip |
| `Mover.swift` | Moving and clicking icons with synthetic events |
| `MenuBarItem.swift` | Finding out which app owns an icon |
| `WindowServer.swift` | Private window server calls |
| `BarPanel.swift` | The strip and its animation |
| `LayoutEditor.swift`, `SettingsWindow.swift` | The settings |

## Pull requests

- Run `scripts/test.sh`. Changes to `Layout.swift` need a test.
- Moving icons cannot be tested in CI. Try such changes on a real menu bar, and say which macOS version and displays you used.
