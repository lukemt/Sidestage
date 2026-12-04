# Sidestage — design

A vertical strip on the left screen edge that shows the Stage Manager stages of the
current Space as app-icon items, ordered most-recently-used, with a pinned area. Optionally
also the apps on other Spaces.
Personal tool for macOS 26+, Apple Silicon. Private APIs allowed; no sandbox.

## Spike outcomes (verified on macOS 26.7.1, Stage Manager on, Dock hidden left)

| Topic | Decision | Evidence |
|---|---|---|
| Panel level | Borderless non-activating `NSPanel` at `CGWindowLevelForKey(.desktopIconWindow) + 1`, `[.canJoinAllSpaces, .stationary, .ignoresCycle]` | Stays visible, clicks arrive, no "reveal desktop", absent on full-screen Spaces. A normal-level panel overlapped full-screen apps. |
| Window inventory | Per Space: `CGSCopyWindowsWithOptionsAndTags(cid, 0, [space], 0x2, …)`, then `SLSWindowQueryWindows`; keep `level == 0`, `parent == 0`, `(attrs & 0x2 or tags & 0x0400000000000000)` and `tags & 0x1` (windows with `tags & 0x2 and tags & 0x80000000` but without bit 0x1 are panels, see "Loose windows"); regular apps only; drop own pid | Includes overflow stages that `CGWindowList` on-screen misses. See `spikes/s3-inventory`. |
| Stage membership | WindowManager AX tree: `AXApplication → AXGroup → AXList → AXButton`, attribute `AXWindowsIDs` = window ids of one parked stage | Works with the Stage Manager strip auto-hidden. Lists only the visible stages (4 here); overflow stages are missing. |
| Active stage | Current-Space windows that are on-screen (`kCGWindowIsOnscreen`) and not in any AX stage | Parked visible stages are on-screen but in AX; overflow stages are off-screen. |
| Activation | `NSRunningApplication.activate`, verify frontmost after ~250 ms, retry with `_SLPSSetFrontProcessWithOptions(psn, wid, 0x200)` + make-key event + `kAXRaiseAction` | Native Stage Manager animation with every path. Public call alone missed ~1 in 5 clicks in the log. |
| App Exposé | `AXShowExpose` on the app's Dock item (`AXApplicationDockItem`) | Works for non-frontmost apps with the Dock hidden. Never shows full-screen windows — no setting changes that. |
| Signing | Self-signed identity `Sidestage Local Signing`, fixed bundle id and install path | Accessibility grant survived rebuilds. |
| Loose windows | Accessory apps: the normal inventory filter. Floating panels: `parent == 0`, level 1–25 (above 19 regular apps only), attribute `0x2` set, at least 100×60 | Seen on 26.7.1: Telephone's call window level 3, tags 0x1004c2002, 300×145; Webex's ringing banner level 25, tags 0x2001004c2802, 332×152; Webex's call window level 8, tags 0x1804c2002, 260×298. Each is listed on one desktop only. Chrome's unused Picture in Picture panel has level 3 but attribute 0x2 clear. Webex's call window is at level 8 only while its desktop is shown; from another desktop it reads level 0 with the same tags, and App Exposé does not list it. So a level-0 window without tag bit 0x1 (every ordinary window seen has it) is a loose window too, not a stage window. `WIN` log lines record every such window. |
| Full-screen Spaces | `CGSCopyManagedDisplaySpaces` lists them as `type == 4` | Research probe; each also holds an untitled companion window to drop. |

| Full-screen window id | The Space dictionary's `fs_wid` is the real window, `pid` its app | Spike S8: companion window has other tags; `fs_wid` matched the known window. |
| Window titles | Without Screen Recording `SLSWindowIteratorCopyTitle` returns nil for every window. AX titles work for current-Space windows only (some apps give none) | Spike S8. So: cache AX titles by window id while a window is on the current Space; fall back to "App — Desktop n" / "App — Full screen". |

| Moving windows between Spaces | Not possible without SIP changes | Spike S9 on 26.7.1: `SLSMoveWindowsToManagedSpace` silently does nothing for another app's window; the `SLSSpaceSetCompatID` + `SLSSetWindowListWorkspace` workaround returns errors (1006). So an item whose windows are elsewhere is shown dimmed with a desktop badge and a click goes there. |
| Cross-Space activation | Find the AX window with `_AXUIElementCreateWithRemoteToken`, `kAXRaiseAction` first, then front the process | Fronting first gave two animations (stage swap, then Space switch); without the raise the Space never switched. |

| Change signals from Stage Manager | None exist; poll and validate | Probe on 26.7.1: WindowManager accepts no AX notification that fires on a stage change (most return -25207), sends no distributed notification, and `SLSRegisterConnectionNotifyProc` delivered nothing. During every stage swap or Space switch its AX stage list is empty for ~0.6 s while all windows are on screen, then jumps straight to the correct state. |
| Readings during transitions | The tracker's memory is the reference | A reading whose active stage holds windows remembered in different stages is the animation, not a state: it is published only if it persists 2.5 s. On a Space switch the remembered stages of that Space are shown at once and confirmed by the next clean reading. |

Open: minimized-window tag (bit 60) untested; AX remote-token brute force for titles of
windows never seen on the current Space (only if the cache proves too thin).

## Vocabulary

- **Window**: a real app window (passes the inventory filter).
- **Stage**: a set of windows Stage Manager shows together. Always within one Space.
- **Item**: what the strip draws — one or more app icons. Built from stages.
- **Item key**: the sorted set of app ids in the item, e.g. `com.google.Chrome` or
  `com.apple.iCal+com.microsoft.Outlook`. Identity for pins, ordering and animation.

## Rules

### Stages (current Space)
1. Stages reported by AX are authoritative. The active stage is authoritative.
2. Every other current-Space window keeps the stage it was last seen in (minus
   windows that have gone or have since been claimed by an authoritative stage).
3. Windows never seen in any stage are grouped per app: all such windows of one app form one stage.

### Items
4. Each stage has an app set. Stages with an identical app set merge into one item.
   So two Chrome-only stages are one Chrome item; a Chrome+Outlook stage is a separate two-icon item.
5. Icons inside an item are ordered by window recency (front-to-back order), most recent first.
6. **Multi-window look** applies to an item when it has more than one stage, or when it is a
   single-app item whose app also has windows on other Spaces (including full-screen Spaces).
   Several windows of one app inside one stage are not "multi".
6a. The pile of the multi-window look has two layers when it stands for exactly two windows and
   three layers otherwise. A single-app item stands for every window of its app on every Space,
   a multi-app item for its stages.
7. An item is **active** when it contains the active stage. No active stage, no highlight.
   Which app is frontmost does not matter (helper apps such as Raycast must not move the highlight).

### Ordering and sections
8. Recency: each time the active stage changes, its item gets the next value of a counter.
   Items are ordered by that stamp, newest first. Items never stamped come after, ordered by the
   system's front-to-back app order (best-ranked app in the item).
9. **Pinned part** (top): items whose key is pinned. Not counted toward the cap. It is drawn as
   one group per Space, in the Mission Control order of the Spaces (left to right = top to
   bottom, full-screen Spaces at their own place). The order never depends on which Space is
   current, so the groups do not move on a Space switch; other Spaces appear only with rule 12. Inside a group the user's fixed order applies, and
   "move up / down" stays inside the group. An other-Space item belongs to the Space of its
   front window, the one that also gives it its badge.
10. **Recent part**: all other items in recency order, capped at `maxRecent` (default 3). One
    list, not grouped by Space.
10a. **Section gap**: the pinned groups and the recent part are separated by a gap of
    `sectionSpacing` points (default 24, 0–32), with a thin line in it when `showSectionDivider`
    is on (default off).
11. Pinned order is stored as a fractional rank per item key; inserting between two neighbours
    takes the midpoint, with renumbering when precision runs out.
12. Other Spaces, setting `showOtherSpaces` (default on). Off: only the current Space. On: apps
    whose windows are all on other Spaces are added as single-app items — in the pinned part
    if pinned, else in the recent part — drawn dimmed with a desktop-number badge. Such an item
    has the multi-window look only when the app has more than one window; with one window a
    click activates it directly (the system switches Space). Stages on other Spaces cannot be
    read, so the tracker's memory is used: windows last seen together in a stage holding several
    apps form a multi-app item (merged by app set like rule 4). A Space not visited since launch
    has no remembered stages and shows per app.
13. On a full-screen Space the strip shows nothing.

### Full-screen windows
18. Setting `showFullScreenWindows` (default on): every full-screen window is an item of its
    own — the app icon on a small dark screen — and no longer a window of its app's item. So
    it gives that item neither the multi-window look nor a layer of the pile, an app that is
    full screen only has no dimmed item besides, and rule 15 always gets native App Exposé.
    The items sit between the pinned groups, each at the place of its Space in the Mission
    Control order (rule 9); full-screen windows next to each other form one group. They are
    shown with `showOtherSpaces` off too, need no pinned item around them, cannot be pinned
    or moved and do not count toward `maxRecent`. A click goes to the window. Off: a
    full-screen window is a window on another Space like any other (rules 6, 12, 15).

### Loose windows
17. Some windows get no stage from Stage Manager and are easy to lose: the real windows of apps
    that are not regular apps (menu-bar apps and the like; Sidestage's own settings window is
    one), and floating panels of any app (an incoming-call window of Telephone, for example),
    on whichever desktop they sit. Setting `showLooseWindows` (default on): every app with such
    a window gets one ghost item — a pale blue glowing outline with the app icon as light
    inside, slowly drifting — above or below the strip (`looseWindowsPosition`, default
    `top`), at the section gap from it. The items are an overlay: the strip keeps its place
    and size. A click brings the app's front loose window forward (for Sidestage: opens
    Settings). Raising a floating panel on another desktop does not switch desktop (log:
    `space=5-not-9`), so the click first activates a normal window of that desktop — one of
    the same app if there is one, else its front window — and raises the panel on arrival. Loose items cannot be pinned and never count toward
    `maxRecent`.

### Click
14. Item without the multi-window look: activate the front window of its stage. If it is already
    active, do nothing.
15. Item with the multi-window look, setting `multiWindowClick`:
    - `automatic` (default): native App Exposé, unless the app has a full-screen window that is
      no item of its own (rule 18 off) — then the own window list.
    - `windowList`: always the own window list (all windows of the app on every Space).
    - `activateThenChoose`: activate the most recent stage; a click while active opens the chooser.
16. Multi-app items with more than one stage use the first app's windows for the chooser.

### Settings
`maxRecent`, `showOtherSpaces`, `multiWindowClick`, `iconSize`,
`background` (`glass` / `plain` / `none`), `itemSpacing` (distance between icon squares, 0–24, default 2; below 8 the active item
keeps the room its highlight needs and its neighbours move aside), `sectionSpacing`,
`showSectionDivider`,
`otherSpaceOpacity` (0.2–1, default 0.75), `showSpaceNumbers` (default off),
`showLooseWindows`, `looseWindowsPosition` (`top` / `bottom`), `showFullScreenWindows`,
`launchAtLogin`, pinned ranks.

## Architecture

Swift Package, built with `swift build`, bundled and signed by script.

- `SidestageCore` — pure Swift, no AppKit, fully unit-tested. Takes immutable snapshots of system
  state and produces the strip. Owns every rule above.
- `SidestageSystem` — real implementations: private-symbol bindings (all in one file, resolved with
  `dlsym`, nil-checked), Spaces, window inventory, stage reader, activation, Exposé, observers.
- `Sidestage` — the app: panel, SwiftUI views, icon cache, settings window.

Private prototypes are declared by hand, not copied from GPL sources.

## Tried and dropped
One section per Space (current Space expanded, other Spaces as clickable icon piles): felt
chaotic in use, and switching Spaces from the strip was not wanted.

## Later
Edge-hover reveal, zoom padding, thumbnails, multi-display, extra buttons and widgets
(the strip model is a list of typed items so these slot in), hiding the strip while Exposé is open.
