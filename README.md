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

- **One group per desktop**, in the order of the desktops in Mission Control: first the
  items you pinned, then that desktop's other items, most recently used there first, up to
  a limit you set. An app with windows on several desktops shows up in each of their groups.
- **Apps on other desktops**: a click goes to that desktop. They can be drawn dimmed and
  with a desktop number (Settings).
- **Idle items**: items you have not used lately shrink to half-size icons, two
  per line.
- **Stack look**: an app with several windows is drawn as a small pile. A click opens
  App Exposé or a window list.
- **Full-screen windows**: each one is an item of its own, the app icon on a small dark
  screen, placed between the desktop groups where its Space is in Mission Control. A click
  goes there.
- **Ghost items**: windows that Stage Manager gives no stage, such as an incoming-call window
  or the settings window of a menu-bar app, appear as glowing outlines above or below the
  strip. A click brings the window forward.

- **Calls**: an app in a call glows red where it is and stays in the strip for as long as the
  call lasts. Sidestage notices a call by the app holding the microphone. With "Move apps in
  a call to the top" on, the app moves to the **live section** (very top) instead.
  An app that plays sound glows yellow where it is and stays in the strip while it plays.
  While something records or shares your screen the strip turns purple, and announcements
  only mark the app's icon instead of showing their text. To see them anyway, right-click
  the strip and turn on "Show Announcements While Sharing"; it lasts until the sharing ends.
  Other apps can put themselves here too, see "Status from other apps".

An item is one app icon, or several when a stage holds windows of several apps.
Without Stage Manager there are no stages: each app on the desktop is one item and the
frontmost app is highlighted.
On a full-screen app the strip floats over it: the app's own item is highlighted, everything
else is shown as on another desktop.

## Use

- Click an item to bring its stage forward.
- Right-click an item to pin or unpin it, or to move a pinned item up or down.
- Right-click the strip for Settings and Quit.
- Click the small grey arrow at the bottom of the strip to hide it on the current desktop;
  click the small tab left at the screen edge to bring it back. Other desktops keep their strip.

Settings cover the number of recent items, other desktops, icon size, gaps, background,
whether the strip stays above windows (on by default), ghost items, calls and status from other apps, and launch at login. They are stored in
`~/Library/Application Support/Sidestage/settings.json`.

## Status from other apps

An app, or a small helper written for it, can tell Sidestage what state it is in. Sidestage
then draws that on the app's icon, keeps the item in the strip or moves it to the live
section, and can show a short message in the middle of the screen.

From a script, use the binary itself (`S=~/Applications/Sidestage.app/Contents/MacOS/Sidestage`):

```sh
$S status com.hnc.Discord call --prominence top --flag mic-off
$S status com.example.MyApp working --image https://example.com/smoke.png --ttl 60
$S status com.example.MyApp --clear
$S status com.example.MyApp --clear --source announce   # removes an announcement's mark
$S status --list
$S announce com.example.MyApp "Do a little exercise" --seconds 12 --open myapp://exercise
```

From an app, use HTTP on `http://127.0.0.1:47600`. Every request needs the header
`Authorization: Bearer <token>`; the token is in
`~/Library/Application Support/Sidestage/api-token` (Settings has a button to copy it). A web
app must also be listed under allowed origins in Settings.

| Request | JSON body |
|---|---|
| `PUT /v1/apps/<app id>/status` | `state` (required), `flags`, `prominence`, `ttl`, `image`, `mode`, `effect`, `color`, `count`, `open` |
| `DELETE /v1/apps/<app id>/status` | none; `?source=announce` removes an announcement's mark instead |
| `POST /v1/apps/<app id>/announce` | `text` (required), `seconds`, `open` |
| `GET /v1/status` | none |

- `<app id>` is the bundle identifier, for a Chrome web app `com.google.Chrome.app.<id>`.
- `prominence`: `normal` (default), `keep` (never cut from the strip) or `top` (moves to the
  live section).
- `ttl`: seconds until the status ends by itself, default 30, at most 3600. Send the status
  again before then to keep it.
- `image`: an http, https or file address of a PNG, animated PNG or GIF. `mode` `over`
  (default) draws it on the icon, `replace` in its place. A file
  `~/Library/Application Support/Sidestage/Looks/<app id>/<state>.png` on your Mac is used
  instead of whatever the app sends.
- `effect`: `glow` or `pulse`, with `color` as `#RRGGBB` or a colour name. `count` shows a
  number badge.
- The states `call` (with the flags `mic-off` and `deafened`) and `attention` have a look of
  their own.
- `open`: an address opened when you click the item, or the announcement.

### Discord mute state

Sidestage comes with a helper that shows whether you are muted in a Discord voice channel:
while you are in a channel, Discord moves to the live section glowing red with a small
microphone at the corner (you are being heard), green with a struck-out microphone when you
are muted, green with struck-out headphones when you are deafened. Discord
only talks to registered applications, so you need one of your own:

1. In the [Discord developer portal](https://discord.com/developers/applications) create an
   application. Under OAuth2, add the redirect `http://localhost` and note the client id
   and the client secret.
2. Run
   ```sh
   ~/Applications/Sidestage.app/Contents/Helpers/sidestage-discord setup <client id> <client secret>
   ```
   This writes `~/Library/Application Support/Sidestage/discord.json`, readable by you only.
3. Within 30 seconds Discord asks whether the application may connect. Approve it once.

`sidestage-discord status` shows what the helper sees. Its log is
`~/Library/Logs/Sidestage/discord-helper.log`. Sidestage starts every program in
`Contents/Helpers` and in `~/Library/Application Support/Sidestage/Helpers` and stops them on
quit; a file in the second folder replaces a bundled one with the same name.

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

The package has three main targets: `SidestageCore` (the rules, pure Swift, unit-tested),
`SidestageSystem` (the private-API code) and `Sidestage` (the app), plus the Discord helper
(`SidestageDiscordKit`, `SidestageDiscord`). [DESIGN.md](DESIGN.md)
describes the rules and what was measured on macOS to arrive at them. `spikes/` holds the
small probe programs behind those measurements.

## Licence

MIT, see [LICENSE](LICENSE).
