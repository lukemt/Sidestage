# Sidestage

A strip of app icons at a screen edge of macOS, a column on the left by default. Every app has a fixed place
in it, like in the Dock, so you find it without looking. What you used last decides only how
large an icon is: the latest ones are large, the next ones small, the rest are hidden until
you use them again.

It works on its own. With Stage Manager it shows the stages (Stage Manager's own strip shows
only a few and hides the rest); with several desktops it can show one group per desktop.

## Before you install

Sidestage reads Stage Manager and the window server through **private macOS APIs**. It was
written for one Mac and tested on **macOS 26.7.1** only. Any macOS update can break it.

- macOS 26 or later, Apple Silicon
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

The Screen Recording permission is optional. With it the board (see "Use") shows an image of
each window instead of the app icon. The board offers to allow it; macOS applies the grant
when Sidestage is started the next time.

To update, pull and run `scripts/run.sh` again.

## What it shows

- **A fixed place for every app.** A new app is added at the end; you change the order by
  dragging. On first launch the order starts with the apps of your Dock.
- **Large, small, hidden.** The 6 items you used last are large, the next 6 are half-size
  icons, two per line, and the rest are hidden (both numbers are in Settings). The app you
  are in, and an app in a call or playing sound, are always large. A hidden app comes back at
  its place as soon as you use it.
- **Apps on other desktops** are in the same list. A click goes to their desktop. They can be
  drawn dimmed and with a desktop number (Settings).
- **Stack look**: an app with several windows is drawn as a small pile. A click opens
  App Exposé or a window list.
- **Full-screen windows**: each one is an item of its own, the app icon on a small dark
  screen, directly after its app; small unless you are on it. A click goes there.
- **Ghost items**: windows that Stage Manager gives no stage, such as an incoming-call window
  or the settings window of a menu-bar app, appear as glowing outlines above or below the
  strip. A click brings the window forward.

- **Calls**: an app in a call glows orange where it is and stays large for as long as the
  call lasts. Sidestage notices a call by the app holding the microphone. With "Move apps in
  a call to the top" on, the app moves to the **live section** (very top) instead.
  An app that plays sound glows yellow-green where it is and stays large while it plays.
  While something records or shares your screen the strip turns purple, and announcements
  only mark the app's icon instead of showing their text. To see them anyway, right-click
  the strip and turn on "Show Announcements While Sharing"; it lasts until the sharing ends.
  Other apps can put themselves here too, see "Status from other apps".

Without Stage Manager each app is one item and the frontmost app is highlighted. With Stage
Manager an item is a stage: one app icon, or several when the stage holds windows of several
apps.
On a full-screen app the strip is hidden. Move the pointer to the screen edge and it slides out
over the app: the app's own item is highlighted, everything else is shown as on another
desktop. It slides back when the pointer leaves it.

## Use

- Click an item to bring its app (its stage) forward.
- Drag an item to another place. While you drag, the strip shows every item at its true
  place; when you let go, the small ones move together again.
- Right-click an item and choose "Keep in Strip" so that it is never hidden, or "Keep Large"
  so that it never shrinks.
- Right-click the strip for Settings and Quit.
- Click the small grid button at the end of the strip for the board: every desktop with every
  window on it, below a line the windows of the apps the strip no longer shows, and at the
  bottom the apps that are not open. Click a window or an app to go there; Esc or a click
  beside the board closes it. With Stage Manager, a window in a stage that Stage Manager
  itself no longer shows has no image and is drawn as its app icon.
- Click the small grey arrow at the end of the strip to hide it on the current desktop;
  other desktops keep their strip. A hidden strip slides out while the pointer is at its
  screen edge. To keep it, click the arrow again, or the small tab left at the edge.

Settings cover the number of large and small items, grouping by desktop, icon size, the icon
gap, background, the edge of the screen the strip stands at (left, right, top, bottom, or
automatic: the first free side of left, right and bottom, where Stage Manager's own strip and
a Dock that is always shown take a side; at the top or bottom the strip is a row), whether
the strip stays above windows (on by default), hiding in full screen and how long the pointer
rests at the edge before a hidden strip comes out, ghost items, calls and status from other
apps. They are stored in
`~/Library/Application Support/Sidestage/settings.json`.

## Using Spaces

If you keep your apps on several desktops, turn on **Group by desktop** in Settings. The strip
then has one group per desktop, in the order of the desktops in Mission Control, and an app
with windows on several desktops has an item in each of their groups. Every group is in the
same fixed order; the numbers of large and small items count for the whole strip.
Each group stands on a glass of its own, a full-screen window too, and the glass of the
desktop you are on is tinted in your accent colour.

Two macOS settings make this work well:

- System Settings → Desktop & Dock → Mission Control: turn off **Automatically rearrange
  Spaces based on most recent use**. Otherwise macOS reorders your desktops, and the groups
  move with them.
- To keep an app on one desktop: right-click its Dock icon → Options → Assign To → This
  Desktop.

## Status from other apps

An app, or a small helper written for it, can tell Sidestage what state it is in. Sidestage
then draws that on the app's icon, keeps the item large or moves it to the live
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
- `prominence`: `normal` (default), `keep` (the item stays large) or `top` (moves to the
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
while you are in a channel, Discord moves to the live section glowing orange with a small
microphone at the corner (you are being heard), yellow-green with a struck-out microphone when you
are muted (the colour of an app that plays sound), white with struck-out headphones when you
are deafened. Discord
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
