# Sidestage

A vertical strip of app icons on the left screen edge for macOS Stage Manager. It shows the
stages of the current desktop, most recently used first, with a pinned part on top, and can
also show the apps on your other desktops.

Stage Manager's own strip shows only a few stages and hides the rest. Sidestage shows all of
them as plain app icons, and one click brings a stage forward.

## Before you install

Sidestage reads Stage Manager and the window server through **private macOS APIs**. It was
written for one Mac and tested on **macOS 26.7.1** only. Any macOS update can break it.

- macOS 26 or later, Apple Silicon
- Stage Manager switched on
- one display (several displays are not supported)
- Xcode 26 or a Swift 6.2 toolchain to build it

There is no prebuilt app. You build it yourself.

## Install

```sh
git clone https://github.com/lukemt/Sidestage.git
cd Sidestage
scripts/run.sh
```

`scripts/run.sh` builds the app, installs it to `~/Applications/Sidestage.app`, signs it and
starts it. On the first run it creates a self-signed code-signing identity named
`Sidestage Local Signing` in your login keychain. When macOS asks whether `codesign` may use
the key, choose "Always Allow". The fixed identity is what lets the Accessibility permission
survive later rebuilds.

Then give Sidestage the Accessibility permission: System Settings → Privacy & Security →
Accessibility. Until you do, the strip shows a warning item; a click on it opens that page.

To update, pull and run `scripts/run.sh` again.

## What it shows

- **Pinned part** (top): items you pinned, one group per desktop, in the order of the
  desktops in Mission Control.
- **Recent part**: every other stage, most recently used first, up to a limit you set.
- **Apps on other desktops**: drawn dimmed. A click goes to that desktop.
- **Stack look**: an app with several windows is drawn as a small pile. A click opens
  App Exposé or a window list.
- **Full-screen windows**: each one is an item of its own, the app icon on a small dark
  screen, placed between the desktop groups where its Space is in Mission Control. A click
  goes there.
- **Ghost items**: windows that Stage Manager gives no stage, such as an incoming-call window
  or the settings window of a menu-bar app, appear as glowing outlines above or below the
  strip. A click brings the window forward.

An item is one app icon, or several when a stage holds windows of several apps.

## Use

- Click an item to bring its stage forward.
- Right-click an item to pin or unpin it, or to move a pinned item up or down.
- Right-click the strip for Settings and Quit.

Settings cover the number of recent items, other desktops, icon size, gaps, background, ghost
items and launch at login. They are stored in
`~/Library/Application Support/Sidestage/settings.json`.

## When something is wrong

- Accessibility is switched on but the strip still shows the warning: run
  `scripts/reset-tcc.sh`, start Sidestage again and grant the permission again.
- The log is at `~/Library/Logs/Sidestage/sidestage.log`.
- `~/Applications/Sidestage.app/Contents/MacOS/Sidestage --dump` prints what Sidestage
  currently sees: desktops, windows, stages and the resulting strip. `--dump-windows` lists
  every window with the reason it is shown or left out.

## Development

```sh
swift test
```

The package has three targets: `SidestageCore` (the rules, pure Swift, unit-tested),
`SidestageSystem` (the private-API code) and `Sidestage` (the app). [DESIGN.md](DESIGN.md)
describes the rules and what was measured on macOS to arrive at them. `spikes/` holds the
small probe programs behind those measurements.

## Licence

MIT, see [LICENSE](LICENSE).
