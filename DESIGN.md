# Sidestage — design

A strip at a screen edge — a column on the left unless set or placed otherwise (rule 13b) —
that shows the apps (with Stage Manager: the stages) as app-icon items. Every item has a fixed place, like in the Dock; what was used last decides
only how large an item is drawn. Works without Stage Manager and without any Spaces setup;
optionally one group per desktop.
Personal tool for macOS 26+, Apple Silicon. Private APIs allowed; no sandbox.

## Spike outcomes (verified on macOS 26.7.1, Stage Manager on, Dock hidden left)

| Topic | Decision | Evidence |
|---|---|---|
| Panel level | Borderless non-activating `NSPanel` at `.floating` (setting `stripAboveWindows`, default) or `CGWindowLevelForKey(.desktopIconWindow) + 1`, `[.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]` | Stays visible, clicks arrive, no "reveal desktop"; `.fullScreenAuxiliary` puts it on full-screen Spaces too (rule 13). A normal-level panel overlapped full-screen apps. |
| Window inventory | Per Space: `CGSCopyWindowsWithOptionsAndTags(cid, 0, [space], 0x2, …)`, then `SLSWindowQueryWindows`; keep `level == 0`, `parent == 0`, `(attrs & 0x2 or tags & 0x0400000000000000)` and `tags & 0x1` (windows with `tags & 0x2 and tags & 0x80000000` but without bit 0x1 are panels, see "Loose windows"); regular apps only; drop own pid | Includes overflow stages that `CGWindowList` on-screen misses. See `spikes/s3-inventory`. |
| Stage membership | WindowManager AX tree: `AXApplication → AXGroup → AXList → AXButton`, attribute `AXWindowsIDs` = window ids of one parked stage | Works with the Stage Manager strip auto-hidden. Lists only the visible stages (4 here); overflow stages are missing. |
| Active stage | Current-Space windows that are on-screen (`kCGWindowIsOnscreen`) and not in any AX stage | Parked visible stages are on-screen but in AX; overflow stages are off-screen. |
| Activation | `NSRunningApplication.activate`, verify after ~250 ms that the app is frontmost and the window is the topmost one on screen, retry with `_SLPSSetFrontProcessWithOptions(psn, wid, 0x200)` + make-key event + `kAXRaiseAction` | Native Stage Manager animation with every path. Public call alone missed ~1 in 5 clicks in the log. It can also front Chrome and leave its window behind a web app window, so the app's own window order is not enough to verify. |
| App Exposé | `AXShowExpose` on the app's Dock item (`AXApplicationDockItem`) | Works for non-frontmost apps with the Dock hidden. Never shows full-screen windows — no setting changes that. From a full-screen Space it returns success and shows nothing (log, 26.7.1). |
| Signing | Self-signed identity `Sidestage Local Signing`, fixed bundle id and install path | Accessibility grant survived rebuilds. |
| Loose windows | Accessory apps: the normal inventory filter. Floating panels: `parent == 0`, level 1–25 (above 19 regular apps only), attribute `0x2` set, at least 100×60 | Seen on 26.7.1: Telephone's call window level 3, tags 0x1004c2002, 300×145; Webex's ringing banner level 25, tags 0x2001004c2802, 332×152; Webex's call window level 8, tags 0x1804c2002, 260×298. Each is listed on one desktop only. Chrome's unused Picture in Picture panel has level 3 but attribute 0x2 clear. Webex's call window is at level 8 only while its desktop is shown; from another desktop it reads level 0 with the same tags, and App Exposé does not list it. So a level-0 window without tag bit 0x1 (every ordinary window seen has it) is a loose window too, not a stage window. `WIN` log lines record every such window. |
| Pointer at the screen edge | A global `NSEvent` monitor for `.mouseMoved` and `.leftMouseDragged`, added only while the strip of the current Space is hidden; `NSEvent.mouseLocation` against the screen frame | Needs no permission and works on full-screen Spaces. Moves over Sidestage's own windows do not reach it, so the pointer is read again when a delay ends. A transparent sensor window gets no events, and one that takes them would swallow clicks at the edge of every app. |
| Dock side and hiding | `orientation` (`left` / `bottom` / `right`) and `autohide` in `com.apple.dock`, read for every snapshot after `CFPreferencesAppSynchronize` | 26.7.3: `defaults read com.apple.dock` gives `orientation = left`, `autohide = 1`; a key the user never set is missing (bottom, not hiding). With a hidden Dock on the left `NSScreen.visibleFrame.minX` equals `frame.minX`, so the strip stays 4 pt from the edge. |
| Menu bar height | `NSScreen.safeAreaInsets.top`, at least 24 | 26.7.3, display with camera housing: frame 1470×956, `visibleFrame` (0, 0, 1470, 923), safe area top 32; `NSStatusBar.system.thickness` says 22. On a full-screen Space `visibleFrame` read at launch was the same (log line `PANEL frame=`). |
| Full-screen Spaces | `CGSCopyManagedDisplaySpaces` lists them as `type == 4` | Research probe; each also holds an untitled companion window to drop. |

| Full-screen window id | The Space dictionary's `fs_wid` is the real window, `pid` its app | Spike S8: companion window has other tags; `fs_wid` matched the known window. |
| Window titles | Without Screen Recording `SLSWindowIteratorCopyTitle` returns nil for every window. AX titles work for current-Space windows only (some apps give none) | Spike S8. So: cache AX titles by window id while a window is on the current Space; fall back to "App — Desktop n" / "App — Full screen". |

| Moving windows between Spaces | No window-server call works without SIP changes; simulated input does, where the window has a known drag area | Spike S9 on 26.7.1: `SLSMoveWindowsToManagedSpace` silently does nothing for another app's window; the `SLSSpaceSetCompatID` + `SLSSetWindowListWorkspace` workaround returns errors (1006). Spike S14 (`SpacesDragSpike.swift`, run inside Sidestage over `POST /v1/debug/spike-spaces`, since an `open -n` instance read as untrusted) rechecked that and `CGSAddWindowsToSpaces`/`CGSRemoveWindowsFromSpaces`: no effect. **Title-bar hold** works: activate the app (this also switches to the window's Space), mouse down on the window's drag area, drag 1–2 pt, press Ctrl+→/← once per desktop, release. Finder (from a parked stage) and Discord moved Desktop 1/2/3 and back, about 2 s each. The synthetic shortcut must carry Control **and** Fn (flags 0x840000, as a real arrow key does) with separate Control key-down/up events; Control alone is ignored. "Switch to Desktop n" (Ctrl+1…) is off by default and not needed. Limit: the grab point. A Chrome window without a title bar (content up to the top edge) has none; there a mouse-down would hit the page. Accessibility hit-tests do not show drag areas (Electron: `AXWebArea`, Chrome: `AXGroup`). **Mission Control drag** of a window thumbnail (the `AXButton`s in group `mc.windows`, current Space only) is not usable: while a window is dragged over the Spaces bar the bar opens gaps, the drop fell into one and made the window full screen in a new Space. So an item whose windows are elsewhere is still shown dimmed with a desktop badge, and a click goes there. |
| Reordering Spaces | Mission Control drag in the Spaces bar | Spike S15 on 26.7.1: open Mission Control (`/System/Applications/Mission Control.app`), point at the top edge so the bar expands, then the Dock lists `AXList "mc.spaces.list"` with one `AXButton` per Space titled `Desktop n` (description `exit to Desktop n`; full-screen Spaces have the app name) and frames. A stepwise synthetic drag of one button reorders. Space ids and windows stay; the numbers follow position. Drop on the far half of the target, about ±55 pt from the middle of a 138 pt button, towards the direction of the move: dropped in the middle it landed one place short or did not move. Escape closes Mission Control. "Automatically rearrange Spaces" (`com.apple.dock mru-spaces`) must be off, or the order does not stay. |
| Cross-Space activation | Find the AX window with `_AXUIElementCreateWithRemoteToken`, `kAXRaiseAction` first, then front the process | Fronting first gave two animations (stage swap, then Space switch); without the raise the Space never switched. |

| Change signals from Stage Manager | None exist; poll and validate | Probe on 26.7.1: WindowManager accepts no AX notification that fires on a stage change (most return -25207), sends no distributed notification, and `SLSRegisterConnectionNotifyProc` delivered nothing. During every stage swap or Space switch its AX stage list is empty for ~0.6 s while all windows are on screen, then jumps straight to the correct state. |
| Stage Manager on/off | `GloballyEnabled` in `com.apple.WindowManager`, read for every snapshot | Toggled with Control Center/Raycast on 26.7.1: the value flips as the windows rearrange and a window change event follows, so the next refresh sees it. With Stage Manager off the AX stage list is empty and every window is on screen, so "on-screen and not parked" is the whole desktop: taken as the active stage it merged all apps into one item, and its shared memory token kept the overflow windows merged after Stage Manager came back. Hence rule 3a. |
| Readings during transitions | The tracker's memory is the reference | A reading whose active stage holds windows remembered in different stages is the animation, not a state: it is published only if it persists 2.5 s. On a Space switch the remembered stages of that Space are shown at once and confirmed by the next clean reading. |
| Microphone use per app | CoreAudio process objects (`kAudioHardwarePropertyProcessObjectList`), per process `kAudioProcessPropertyIsRunningInput`; the owning app is the first regular app up the parent chain | Spike S10 (`spikes/s10-mic`): with Discord in use the flag was set on `com.hnc.Discord.helper.Renderer` only, parent walk gives `com.hnc.Discord`. No permission prompt. The camera (CoreMediaIO) only says that a device runs somewhere, not who runs it. Not yet measured: whether muting releases the microphone, Teams and Webex in a call, change notifications (the app polls once a second). |
| Sound output per app | The same process objects, `kAudioProcessPropertyIsRunningOutput` | Spike S12 (`spikes/s12-output`): with nothing playing no process has the flag; `afplay` has it for as long as it plays (the only player measured). The flag says that an output stream runs, not that it can be heard: an app that keeps its stream open while silent would look as if it played. Not yet measured: browsers, Music and Spotify paused, Discord outside a call. |
| Sound of a browser's windows and web apps | Accessibility: the accessible title of a Chromium window (the `AXTitle` of a browser window, of the first group in a web app window) reads `<page title> - Audio playing - …` while its current tab plays | Spike S13 (`Sidestage --dump-ax`, which must be started with `open -n … --args` to have the Accessibility grant): Chrome plays all tabs and installed web apps through one audio service process, a child of Chrome, so CoreAudio names only `com.google.Chrome`; power assertions ("Playing audio") are Chrome's too. The accessible title followed playback in a Chrome window and in web app windows on another Space (reached by probing element ids). The `🔊` at the end of the visible title-bar text of a web app is no use: four paused YouTube windows still had it. The text is in Chrome's language; only English was seen. A paused full-screen web app window on another Space kept the mark for minutes. Not yet measured: a background tab (the title is the current tab's), Edge and Brave, a web app holding the microphone. |
| Discord mute state | Discord's local RPC socket `$TMPDIR/discord-ipc-0` (…`-9`): frames of little-endian uint32 opcode and length, then JSON; op 0 handshake, op 1 commands and events, op 2 close, op 3 ping answered by op 4 pong | Spike S11 (`spikes/s11-discord`): the handshake needs the id of an application registered in the Discord developer portal (an unknown id is closed with 4000 "Invalid Client ID"). `AUTHORIZE` (scopes `rpc`, `identify`) shows an approval prompt in Discord once; its code is exchanged with the client secret for a token (redirect `http://localhost`), later logins use `AUTHENTICATE` with the cached token. Then `GET_VOICE_SETTINGS` gives `mute`/`deaf`, `GET_SELECTED_VOICE_CHANNEL` null when in no channel, and the events `VOICE_SETTINGS_UPDATE` (also while in no channel), `VOICE_CHANNEL_SELECT` (`channel_id` null on leave) and `VOICE_CONNECTION_STATUS` (`VOICE_CONNECTED` every 5 s while connected, `DISCONNECTED` on leave) arrive at once. |
| Screen being recorded or shared | Window server: private `SLSIsScreenWatcherPresent()` (SkyLight), a plain yes or no | Spike S16 (`spikes/s16-share`), macOS 26.7.3: true within 0.25 s of a recording starting (`screencapture -V`, which records through ScreenCaptureKit) and false within 0.25 s of its end; two screenshots in between left it false. Nothing names the capturing app: no window-server notification of types 1–4000 fires (`SLSRegisterNotifyProc`, `SLSRegisterConnectionNotifyProc`), `SLSGetUserAccessibilityReportForPid` returns nil for every pid, `SLSharingSessionManager` lists no sessions, and Control Center's menu-bar item only gains the description "Screen Recording is in use". Not measured: call apps (Zoom, Teams, Discord), a browser sharing a single tab, apps that capture all the time. |
| Windows that follow the desktop being shown | Window server tag bit 33 (`0x2_0000_0000`) | Spike S17 (`spikes/s17-follow`, `swiftc main.swift && ./main`), macOS 26.7: a window with `NSWindow.CollectionBehavior.moveToActiveSpace` has tags `200300482001`, the same window without it `200100482001`; `canJoinAllSpaces` sets `0x800` instead. Seen in use: WhatsApp's call window (`300000300482001`, its main window `300000100482001`) changed Space each time WhatsApp was activated on another desktop; Spotlight and Control Center carry the bit too. |
| Images of windows | `CGWindowListCreateImage` of one window (`.optionIncludingWindow`, `.boundsIgnoreFraming`, `.bestResolution`), resolved with `dlsym`: it left the SDK with macOS 15 and is still exported. Needs Screen Recording | Spike S18 (`spikes/s18-thumbnails`), macOS 26.7.3, Stage Manager on, 26 windows on two desktops and a full-screen Space: it returns the windows of the active stage and of the parked stages Stage Manager shows, on every desktop, and a full-screen window; the parked ones at the size Stage Manager draws them (181×154 pt, 362×308 px). About 16 ms a window. The windows of overflow stages come back fully transparent, with every call. `CGSHWCaptureWindowList` (20 ms) and ScreenCaptureKit (50 ms after 105 ms for the shareable content) return the active stages and the full-screen window only. `SLSIsScreenWatcherPresent` stayed false through all of them, so rule 28 is not set off. With the permission `kCGWindowName` is set for the windows of every Space (26 of 26). Not measured: minimized windows, desktops without Stage Manager, whether macOS asks again for the permission after some weeks. |

Open: minimized-window tag (bit 60) untested; AX remote-token brute force for titles of
windows never seen on the current Space (only if the cache proves too thin).

## Vocabulary

- **Window**: a real app window (passes the inventory filter).
- **Stage**: a set of windows Stage Manager shows together. Always within one Space.
- **Item**: what the strip draws — one or more app icons. Built from stages.
- **Item key**: the sorted set of app ids in the item, e.g. `com.google.Chrome` or
  `com.apple.iCal+com.microsoft.Outlook`. Identity for the fixed order, pins and animation.

## Rules

### Stages (current Space)
1. Stages reported by AX are authoritative. The active stage is authoritative.
2. Every other current-Space window keeps the stage it was last seen in (minus
   windows that have gone or have since been claimed by an authoritative stage).
3. Windows never seen in any stage are grouped per app: all such windows of one app form one stage.
3a. **Without Stage Manager** there are no stages: the windows of each app on the current Space
    form one group, the group of the frontmost regular app is the active one (accessory apps such
    as Raycast do not count; if the frontmost app has no window here, the app of the topmost
    window), and no stages are remembered for other Spaces. The remembered stages are neither
    used nor changed, so turning Stage Manager back on finds them as they were. Readings are
    published at once: nothing animates.

### Items
4. Each stage has an app set. Stages with an identical app set merge into one item.
   So two Chrome-only stages are one Chrome item; a Chrome+Outlook stage is a separate two-icon item.
5. Icons inside an item are ordered by window recency (front-to-back order), most recent first.
6. **Multi-window look** applies to an item when it has more than one stage. Several windows
   of one app inside one stage are not "multi": the stage shows them together. Without Stage
   Manager (rule 3a) nothing does, so there an app with several windows on the desktop has the
   look. In the one list for all desktops (rule 9) a
   single app's windows on other desktops count too: its item stands for all of them. With one
   group per desktop they do not: they have items of their own there.
6a. The pile of the multi-window look has two layers when it stands for exactly two windows and
   three layers otherwise. An item of all desktops stands for every window of its app, an item
   of one desktop for its windows there, a multi-app item for its stages.
7. An item is **active** when it contains the active stage. No active stage, no highlight.
   Which app is frontmost does not matter (helper apps such as Raycast must not move the highlight).

### Places and sizes
8. **Recency** decides the size of an item (rule 9a), never its place. Each time the active
   stage changes, its item gets the next value of a counter, stamped for the item's key on the
   current desktop. An item of all desktops ranks by its newest stamp on any desktop; an item
   of one desktop (rule 9, grouped) by its stamp there, so using an app on one desktop does not
   lift its item on another. Items never stamped rank after the stamped ones, by the system's
   front-to-back app order (best-ranked app in the item). Stamps are not stored: after a launch
   the sizes follow the front-to-back order until items are used.
9. **Groups**, setting `groupByDesktop` (default off).
   Off: the strip below the live section is one list with one item per key for all desktops
   together (id `app:<key>`). Nothing has to be set up in macOS for it.
   On: one group per desktop, in the Mission Control order of the Spaces (left to right = top
   to bottom, full-screen Spaces at their own place). The order never depends on which Space is
   current, so the groups do not move on a Space switch. An app with windows on several
   desktops has an item on each of them (id `app:<key>@<space>`), standing for its windows
   there. A window that macOS brings to the desktop being shown whenever its app is activated
   (a call window) counts on the desktop of the app's other windows instead, so the app keeps
   one item; it counts where it is only while the app has no other desktop window. This wants "Automatically rearrange Spaces based on most recent use" turned off in
   macOS, or the groups move with the Spaces.
   Either way every group is in the fixed order (rule 11) and is a section of the strip
   (rule 10a).
9a. **Large, small, hidden**. Of all items below the live section, counted over the whole
    strip and not per group, the `largeCount` most recent (default 6, 1–30) are large, the next
    `smallCount` (default 6, 0–30) small, the rest hidden (rule 8). Guarantees:
    - Always large: the active item, an item of an app with a `keep` or `top` status (rule 21),
      and a key pinned "Keep Large". Each uses a large place, so the least recent other item
      loses its one.
    - Never hidden: a key pinned "Keep in Strip". It uses a small place.
    - More guaranteed items than places: all of them keep their guarantee.

    A hidden item keeps its place in the order and comes back exactly there. A group whose
    items are all hidden is not drawn. Small items are half-size icons, two per line, clicked
    like any item (rules 14–16).
    Where they stand, per group: the small items are paired in the fixed order (first with
    second, third with fourth; an odd last one stays alone, on the left). A pair's line stands
    in the middle of the large items between its two members: after half of them, rounded down.
    Large items never move. Order 1 2 3 4 with 2 and 4 small gives `1, [2 4], 3`; with 1 and 4
    small `2, [1 4], 3`. When the set of small items changes, the pairs form anew.
10a. **Sections**: the strip is a run of sections, each on a piece of background of its own
    (setting `background`): the Accessibility warning, the live section (rule 20), each group
    (rule 9) and the hide handle (rule 13a). Two pieces are 8 pt apart, and what lies behind
    the strip shows between them; a click there goes to the window behind.
    - With one group per desktop, the piece of the Space being shown is tinted in the accent
      colour, so the strip says which Space is the current one. On a Space switch only the
      tint moves. A desktop none of whose items is shown has no group and so no piece: then
      nothing is tinted. In the one list for all desktops nothing is tinted either. The
      warning, the live section and the handle belong to no Space and are never tinted.
    - `glass`: the tint is the tint of the glass. `plain`: an accent wash over the piece.
      `none`: no pieces, the accent wash alone.
    - A small item (rule 9a) that is alone in its section stands in the middle.
11. **Fixed order**: one stored list of item keys (`order`), the top one first, the same for
    every group. A key keeps its place for good, also while it has no item. A key seen for the
    first time is added at the end (several at once: the frontmost app first); a multi-app key
    directly after the highest-placed of its apps, so a stage of two apps stands next to one of
    them. On first launch the list starts with the apps of the Dock in their order
    (`orderSeeded`), after the items pinned in an earlier version. Keys of apps without a
    bundle id are not kept.
    **Pins**: a key can be pinned to "Keep in Strip" (never hidden) or "Keep Large" (never
    small) from the context menu (`pins`). A pin says nothing about the place.
11a. **Dragging** changes the fixed order, and nothing else does. The strip normally shows
    the order compacted (rule 9a moves small items together), so a small item often does not
    stand at its true place, and a drop there could not say where it should go. Therefore:
    - Lifting an item (pointer moved 4 pt with the button down; less is a click) switches its
      group to the **true order**: every item at its own place, two small ones on one line only
      when they are neighbours in the order. Other groups stay compact. The item leaves a gap
      and a copy of it follows the pointer.
    - When the pointer passes the centre of another item of the group, the dragged item moves
      to that item's other side: above or below a large item; for a small one, left or right
      of its centre while the pointer is on its line. The gap moves along. Hidden items in
      between keep their neighbours: the dragged key is placed directly next to the item
      passed. Sizes do not change while dragging.
    - Letting go stores the order once and the group moves together again, so a small item can
      end up drawn elsewhere than dropped; its place in the order is where it was dropped.

    A drag stays inside its group: it cannot take a window to another desktop. There is one
    list, so with groups the new order of two apps holds in every group that has both. Live
    items, full-screen items (they follow their app), status items and loose items cannot be
    dragged. While an item is dragged the system is not read, so nothing changes by itself
    under the pointer; a dragged item that goes live is let go.
12. **Windows on other Spaces**: an item with no stage on the current Space is drawn at
    `otherSpaceOpacity` with a badge (`showSpaceNumbers`): the number of its desktop, or an
    arrow when its windows are on several. An app whose windows here are all minimized gets
    such an item too. It has the multi-window look only when it stands for more than one
    window; with one window a click activates it directly (the system switches Space), with
    more the chooser lists its windows. Stages on other Spaces cannot be read, so the tracker's
    memory is used: windows last seen together in a stage holding several apps form a multi-app
    item (merged by app set like rule 4). A Space not visited since launch has no remembered
    stages and shows per app.
13. On a full-screen Space the strip is there too: that Space has no stages, so every app is an
    app on another Space (rule 12), the full-screen window's own item (rule 18) is the active
    one, in the tinted section (rule 10a), and nothing is stamped (rule 8). Places and sizes stay as they were. The remembered stages are neither used nor changed.
    The strip starts hidden there (rule 13a).
13a. **Hiding**: on every Space the strip is shown or hidden. A desktop starts shown, a
    full-screen Space hidden (setting `hideInFullScreen`, default on). The strip's last
    section is a small grey chevron on a short piece of its own; a click hides the strip (live
    section, items and loose items) on the current Space only, or shows it there. What the click set is remembered per
    Space until Sidestage quits and goes before the start value.
    - A hidden strip leaves a small glass tab with a chevron at the screen edge on a desktop
      (a click shows the strip there), and nothing on a full-screen Space.
    - **Coming out**: when the pointer touches the strip's screen edge (its whole length, the
      outermost 2 pt) with no button down, the hidden strip slides out after `revealDelay`
      (default 0, up to 0.5 s; a pointer that leaves the edge before that ends it). It stays
      while the pointer is over the strip or in the band beside it: the whole length of the
      edge, from the edge to the strip's inner side and twice the strip's thickness beyond
      (196 pt at the default size). 0.3 s after the pointer left the band it slides back;
      a pointer back in the band keeps it. It never slides back while an item is dragged or
      a menu of the strip is open.
    - While it is out, the chevron of the last section points inward and a click keeps the
      strip shown on that Space.
    - A status or a call on a hidden Space shows when the strip comes out; an announcement
      (rule 24) appears and fades in place while the strip is not drawn.
13b. **Position**: setting `stripPosition`, `automatic` (default), `left`, `right`, `top` or
    `bottom`: the screen edge the strip stands at. Everything that has a side follows it: the
    place in the panel, the way the strip slides out and back, the edge that brings a hidden
    strip out (rule 13a), the marker of the active item (on the side of the screen edge), the
    chevrons of the handle and the tab, and the window list, which opens toward the middle of
    the screen.
    - At the top or bottom edge the strip is the column turned by a quarter, a row. The rules
      describe the column; for the row read left for above and right for below, and above
      and below for the left and right of a line. So the order runs left to right with the
      live section first, small items (rule 9a) pair one above the other (the first on top),
      the loose items (rule 17) stand left or right of the strip, a drag (rule 11a) decides
      left or right of an item's centre, and the handle is the last thing on the right.
    - `automatic` takes the first free side of left, right, bottom. A side is taken by Stage
      Manager's own strip whenever Stage Manager is on, also while that strip hides itself
      (the left side, or the right one when the Dock is on the left), and by a Dock that is
      always shown. A Dock that hides itself takes nothing. So: Dock at the bottom → left,
      with Stage Manager right; Dock hidden on the left → left; Dock shown on the left →
      right, with Stage Manager bottom. It never takes the top.
    - A set side is taken as it is. A Dock that is always shown there has the strip beside
      it, not beneath it. At the top the strip stands below the menu bar, also on a
      full-screen Space, where the menu bar comes out with the strip.
    - The Dock and Stage Manager are read with every snapshot, so the strip moves within
      about a second of a change.

### Full-screen windows
18. Setting `showFullScreenWindows` (default on): every full-screen window is an item of its
    own — the app icon on a small dark screen — and no longer a window of its app's item. So
    it gives that item neither the multi-window look nor a layer of the pile, an app that is
    full screen only has no item besides, and rule 15 always gets native App Exposé.
    In the one list it stands directly after the item of its app, or where that item would be.
    With groups it stands at the place of its Space in the Mission Control order (rule 9),
    as a group of its own: every full-screen window has its own piece of background
    (rule 10a). It is sized like an app of its own that is
    kept in the strip (rules 9a, 11): it is used while its Space is the current one, stays
    large after that until enough other items were used, then turns small and is never hidden;
    one never used ranks last. It is always large while
    its Space is shown or its app has a `keep` status (rule 21). It cannot be pinned or dragged. A click goes to the window. Off: a full-screen window is a window on another Space
    like any other (rules 6, 12, 15).

### Loose windows
17. Some windows get no stage from Stage Manager and are easy to lose: the real windows of apps
    that are not regular apps (menu-bar apps and the like; Sidestage's own settings window is
    one), and floating panels of any app (an incoming-call window of Telephone, for example),
    on whichever desktop they sit. Setting `showLooseWindows` (default on): every app with such
    a window gets one ghost item — a pale blue glowing outline with the app icon as light
    inside, standing still — above or below the strip (`looseWindowsPosition`, default
    `top`), 8 pt from it like a section (rule 10a). The items are an overlay: the strip keeps its place
    and size. A click brings the app's front loose window forward (for Sidestage: opens
    Settings). Raising a floating panel on another desktop does not switch desktop (log:
    `space=5-not-9`), so the click first activates a normal window of that desktop — one of
    the same app if there is one, else its front window — and raises the panel on arrival. Loose items cannot be pinned, have no place in the order and use
    none of rule 9a.

### Status, live section, announcements
19. **Status**: a lasting state of an app, set from outside (rule 26) or by Sidestage itself.
    It has a `state` name, `flags`, a `prominence` (`normal`, `keep`, `top`) and optional look
    fields. One status per app and source: `api` (set over the local API), `announce` (the mark
    an announcement leaves, rule 24), `mic` and `sound` (rule 25). The status of an app is the `api` one
    if there is one, else `announce`, else `mic`, else `sound`; its prominence is the highest of all sources,
    its start the earliest. An `api` status expires after its `ttl` (default 30 s, at most
    3600 s) unless it is sent again, so a helper that died leaves nothing behind.
20. **Live section**, the first section (rule 10a), above the groups. For each app whose prominence
    is `top`, the item holding the app's front window moves there: it and the app's items on
    other desktops leave their groups and return to their places when the status ends (same
    item id, so it slides). An app that is full screen only goes there with its full-screen
    item. Order: start of the status, oldest first. Live items use no place of rule 9a and
    cannot be pinned or dragged.
21. `keep`: the item stays at its place and is large for as long as the status lasts
    (rule 9a). A `normal` status changes the look only.
22. An app with a `keep` or `top` status and no window gets a **status item** in the live
    section: its plain icon. Loose windows do not count as windows here. A click opens the
    status's `open` address, else starts or activates the app.
23. **Looks**: what a status draws on the icon of its app. First match wins: the file
    `Looks/<app id>/<state>.png` (or `.apng`, `.gif`) in Sidestage's Application Support
    folder; the `image` address sent with the status (http, https or file; fetched once per
    address, at most 5 MB, animated images play); the built-in looks — `call` lights the tile
    around the icon orange, breathing, with an orange microphone badge at the corner, the
    colour macOS marks a microphone in use with; with the flag `mic-off` the tile is steady yellow-green with a struck-out microphone (only sound is left, so it is the colour of `sound`), with
    `deafened` steady white with grey struck-out headphones (nothing is heard); `sound` lights
    the tile steady yellow-green with a loudspeaker badge (greener than plain yellow, to stand
    clear of the orange); `attention` is a blue dot at the
    corner. A microphone in the middle of the icon was tried and hid the app.
    `mode` says whether an image lies over the icon (`over`, default) or stands in for it
    (`replace`). `effect` (`glow`, `pulse`) with `color` adds light behind the icon, a `count`
    above 0 a blue number badge. A state without any of these leaves the icon as it is.
24. **Announcement**: a text shown for some seconds (default 8, 1–60) in a panel in the upper
    middle of the screen, above all windows and without taking focus; one at a time, later ones
    wait. As it appears its app gets an `attention` status (source `announce`, `keep`, no
    expiry). When the time is up the panel shrinks and flies to the app's item. A click on the
    panel or, later, on the item removes the mark and opens the announcement's `open` address.
    While the screen is shared (rule 28) no panel appears: the mark is set and that is all, and
    a panel on screen when sharing starts fades at once; unless announcements are allowed for
    this share (rule 28a).
25. **Calls**, setting `detectCalls` (default on): a regular app that holds the microphone,
    unless it is in `micIgnoredApps`, gets the status `call` with prominence `top` (source `mic`), until 2 s after it
    lets the microphone go. On a full-screen Space the live section is shown too (rule 13).
    Setting `callsAtTop` (default off); off, every `call` status asking for `top` is placed as
    `keep`, whoever set it (the detector, or a helper through the API): the app glows in place
    and stays in the list. Other states asking for `top` are not affected.
    **Sound**, setting `detectSound` (default on): a regular app with an audio output stream
    running, unless it is in `micIgnoredApps`, gets the status `sound` with prominence `keep`
    (source `sound`), until 2 s after the stream stops. It stays where it is; a call of the
    same app wins. A Chromium browser plays the sound of its web apps (`<browser id>.app.…`)
    itself: of the browser and its web apps, those with a window whose accessible title says
    that it plays sound get the status; with none saying so it is the browser's (a background
    tab, a browser language other than English). A title that still says so after 5 s in which
    no browser played is a leftover (Chrome keeps the mark on a window paused out of sight): it
    does not count next to a fresh one, and counts when it is the only one (the video was
    resumed, its title is the same). A web app in a call still shows as the
    browser.
26. **Local API**, setting `apiEnabled` (default on): HTTP on `127.0.0.1`, port `apiPort`
    (default 47600). Every request carries `Authorization: Bearer <token>`; the token is in
    `api-token` in the Application Support folder, readable by the user only. A request from a
    web page (it has an `Origin`) is answered only if that origin is in `apiAllowedOrigins`.
    `PUT /v1/apps/<app id>/status` sets, `DELETE` removes a status (with `?source=announce` the
    mark of rule 24; the `mic` status cannot be touched), `POST
    /v1/apps/<app id>/announce` announces, `GET /v1/status` lists. The same binary is the
    command-line client: `Sidestage status …`, `Sidestage announce …`. README has the fields.

### Helpers
27. At launch Sidestage starts every executable file in `Contents/Helpers` of its bundle and
    in `Helpers` in its Application Support folder (a file there replaces a bundled one of the
    same name), without arguments and output. One that exits is started again after 5 s,
    doubling up to 5 minutes, back to 5 s after a run of a minute. On quit they get SIGTERM.
    Sidestage knows nothing else about them; they speak the local API (rule 26) like any
    other client. Bundled: `sidestage-discord`. With the user's own Discord application in
    `discord.json` it logs in to Discord's local socket (spike S11) and, while the user is in
    a voice channel, sets `call` with prominence `top` on `com.hnc.Discord`, flags `mic-off`
    when muted or deafened and `deafened` when deafened; it sends again every 15 s (ttl 30)
    and clears the status when the user leaves the channel, Discord quits or it is stopped.
    Its `api` status wins over the microphone detection of rule 25.

### Screen sharing
28. Setting `detectScreenSharing` (default on): while something records or shares the screen
    (a display or a window as a stream; a screenshot does not count; read once a second), the
    every piece of the strip's background (rule 10a) has a purple wash and rim, over the tint
    of the current Space, drawn also for background `none` and on the tab of a hidden strip,
    and announcements only set their mark (rule 24). Sharing ends 2 s after the
    capture stops. macOS does not say which app captures, so no item is marked.
28a. **Announcements while sharing**: while the screen is shared the strip's context menu (on
    the background, the tab of a hidden strip and every item) has the toggle "Show Announcements While
    Sharing". On, announcements show as usual for the rest of this share; turned off again, a
    panel on screen fades as when sharing starts. It is not a setting: it turns itself off when
    the share ends (after the 2 s of rule 28, so a share that restarts keeps it), and the next
    share starts with marks only again.

### Click
14. Item without the multi-window look: activate the front window of its stage. If it is already
    active, do nothing.
15. Item with the multi-window look, setting `multiWindowClick`:
    - `automatic` (default): native App Exposé, unless the app has a full-screen window that is
      no item of its own (rule 18 off) — then the own window list. From a full-screen Space the
      click first goes to the app's desktop, through its front window there, and opens Exposé
      on arrival.
    - `windowList`: always the own window list (all windows of the app on every Space).
    - `activateThenChoose`: activate the most recent stage; a click while active opens the chooser.
16. Multi-app items with more than one stage use the first app's windows for the chooser.

### Board
29. The **board** shows everything at once: every Space with every window on it, which of them
    the strip left out (rule 9a), and the apps that have no window. It opens from a small grid
    button in the strip's last section, before the hide handle.
    - **Where**: a glass card in the middle of the strip's screen, as large as its content
      and at most the usable screen less 48 pt on every side. The rest of the screen is
      dimmed.
    - **Columns**: one per Space, in the Mission Control order, headed "Desktop n" or, for a
      full-screen Space, by its app's name. A desktop without windows has an empty column.
      The column of the Space being shown is tinted.
    - **The line**: a window stands above it when the item that stands for it is drawn in
      the strip (large, small or live), below it ("Not in the strip") when that item is
      hidden. So in the one list for all desktops every window of an app is on the same
      side, each in its own column; with one group per desktop an app can be above the line
      on one desktop and below it on another. A full-screen window that is an item of its
      own (rule 18) is always above. Loose windows (rule 17) come last in their column,
      above the line while `showLooseWindows` is on. The line runs through all columns at
      one height.
    - **Order**: in both bands by the fixed order of the items (rule 11), the windows of one
      item together, front to back. An app is at the same place in every column, as in the
      strip.
    - **A window** is a tile of a fixed size: its image fitted into 160×100 pt with the app
      icon on its corner, and one line of title. Without an image the tile shows the app
      icon. A minimized window is drawn pale. Tiles never shrink: a column grows wider (the
      one with the most rows first) while the screen has room, after that the windows scroll.
    - **Images** need the Screen Recording permission. They are taken only when the board
      opens, one window after the other, never in the background; the last image of every
      window still there is kept in memory, so the board is filled at once the next time.
      A window the window server has no image of (an overflow stage, spike S18) keeps the
      image it had, or the icon. Without the permission the board works with icons, and a
      line at its top offers to allow it; nothing is asked at launch. With the permission
      the titles of windows on other Spaces are read too.
    - **Not open**: below a second line, every installed app without a window, by name:
      the apps of `/Applications`, `/System/Applications` and `~/Applications`, each with
      one level of folders, and the Finder, as far as the system offers them. An app that
      runs without a window stands among them with a dot, as in the Dock. Three rows show;
      the rest scrolls. Sidestage itself is left out.
    - **Clicks**: a click on a window closes the board and brings the window forward, like a
      click on its item (the system switches Space). A click on an app closes the board and
      opens the app. Esc, a click beside the card, a Space switch or another app coming
      forward closes it. The board is the key window while open, without making Sidestage
      the active app.
    - While open it follows the strip: a window that goes or an app that starts shows at
      the next reading.

### Settings
`groupByDesktop`, `largeCount`, `smallCount`, `multiWindowClick`, `iconSize`,
`background` (`glass` / `plain` / `none`), `itemSpacing` (distance between icon squares, 0–24, default 2; below 8 the active item
keeps the room its highlight needs and its neighbours move aside),
`otherSpaceOpacity` (0.2–1, default 1), `showSpaceNumbers` (default off),
`showLooseWindows`, `looseWindowsPosition` (`top` / `bottom`), `showFullScreenWindows`,
`stripAboveWindows` (default on: the panel at the floating level, above app windows, which
without Stage Manager would cover it; off: just above the desktop icons, beneath every window),
`stripPosition` (rule 13b), `hideInFullScreen` (default on) and `revealDelay` (seconds, 0–0.5,
default 0; rule 13a),
`detectCalls`, `callsAtTop`, `detectSound`, `detectScreenSharing`, `micIgnoredApps`, `apiEnabled`, `apiPort`, `apiAllowedOrigins`,
and the state the strip keeps: `order`, `orderSeeded`, `pins` (rule 11).
A settings file of an earlier version is taken over: its pinned items start the order and are
pinned "Keep in Strip" (the ones kept full size "Keep Large"), `showOtherSpaces` becomes
`groupByDesktop`. `sectionSpacing` and `showSectionDivider` of an earlier version are ignored:
the distance between sections is fixed (rule 10a).

## Architecture

Swift Package, built with `swift build`, bundled and signed by script.

- `SidestageCore` — pure Swift, no AppKit, fully unit-tested. Takes immutable snapshots of system
  state and produces the strip. Owns every rule above.
- `SidestageSystem` — real implementations: private-symbol bindings (all in one file, resolved with
  `dlsym`, nil-checked), Spaces, window inventory, stage reader, activation, Exposé, observers, the microphone reading, the loopback HTTP server, window images and the installed apps (rule 29).
- `Sidestage` — the app: panel, SwiftUI views, icon cache, settings window, the status centre
  (statuses of all sources, expiry), the API router, looks, the announcement panel, the helper
  launcher, the board.
- `SidestageDiscordKit` and `SidestageDiscord` (product `sidestage-discord`) — the Discord
  helper of rule 27: a separate program that depends on no other target and reaches Sidestage
  only over HTTP. The kit holds the testable parts (frames, RPC messages, voice state, when to
  send, files); the executable the socket session, OAuth and the main loop.

Private prototypes are declared by hand, not copied from GPL sources.

## Tried and dropped
One section per Space (current Space expanded, other Spaces as clickable icon piles): felt
chaotic in use, and switching Spaces from the strip was not wanted.
One background for the whole strip, the sections separated by a gap with an optional line in
it (settings `sectionSpacing`, `showSectionDivider`): nothing showed which Space was the
current one. Replaced by a piece per section with the current one tinted (rule 10a).
Items ordered by recency below a pinned part, per desktop: an app was never at the same place
twice, and it needed the Spaces set up just so. Replaced by the fixed order (rule 11), where
recency decides the size only.

## Later
Zoom padding, thumbnails in the strip, multi-display, further buttons and widgets
(the strip model is a list of typed items so these slot in), hiding the strip while Exposé is open.
The board (rule 29): a search field that has the keyboard, choosing with the keys, a shortcut
to open it.
Status: a helper for the microphone and camera state of Teams (Discord's mute state is done,
rule 27), the camera as a call sign, one item for a call app's loose call window and its live item, further
announcement styles (corner, bubble beside the icon).
