# macOS Menu Bar UI — Full Rebuild Plan

**Status:** proposal
**Date:** 2026-11-11
**Scope:** the entire SwiftUI/AppKit presentation layer of `macos/` (15 files, 1,767 lines).
**Out of scope:** `HandoffCoordinator`, `MeshNetworkManager`, `BluetoothController`, `MediaRemoteObserver`, `AudioActivityMonitor`, the wire protocol, iOS, Android.

This is a rebuild, not a redesign pass. The existing UI files are deleted and replaced, not refactored.

---

## 0. TL;DR

| Item | Decision |
| --- | --- |
| Surfaces | Menu bar glyph · 320pt popover · real Settings window |
| Visible sections in popover | 3 (status header, current route, device list) |
| States to design for | 10 (see [state matrix](#5-state-matrix-the-contract)) |
| New files under `macos/Sources/UI/` | 17 |
| Files deleted | 15 |
| Core/handoff changes | none |
| New dependencies | none |
| `Package.swift` change | one pure library target + one test target |
| Effort | ~3.5 focused days over 6 phases |
| Branch | `ui/rebuild` |

Why a rebuild and not a tweak: the current popover is not a design that needs refinement. It is a presentation layer that was rebuilt three times (commits `87e7d3a`, `0c74595`, then again on Nov 6) while accumulating a parallel dead API, two competing device models, and presentation logic inside an 800-line state object. From the outside it looks like it needs "polish"; structurally it needs to be thrown away.

---

## 1. Why the current UI cannot be fixed incrementally

Each item below is verifiable in the repo today.

### 1.1 The design exists in comments, not in code

`MenubarViewModel.swift` and `MenubarViewModel+PopoverTiers.swift` define a complete alternate presentation API that no view ever calls:

| Symbol | Location | Callers |
| --- | --- | --- |
| `menuBarIconName` | `MenubarViewModel.swift:549` | none |
| `menuBarTint` | `MenubarViewModel.swift:560` | none |
| `showNowPlayingHero` | `MenubarViewModel.swift:576` | none |
| `heroPrimaryTitle` | `MenubarViewModel.swift:584` | none |
| `headerSubline` | `MenubarViewModel.swift:588` | none |
| `isLocalRowConnecting` | `MenubarViewModel.swift:617` | none |
| `peerSections` | `MenubarViewModel.swift:651` | none |
| `revealLog` | `MenubarViewModel.swift:788` | none |
| `toggleLaunchAtLogin` | `MenubarViewModel.swift:420` | none |
| `toggleManaged(device:)` | `MenubarViewModel.swift:426` | none |
| `heroState` / `heroStateHash` | `+PopoverTiers.swift:16,61` | none |
| `bannerToShow` | `+PopoverTiers.swift:51` | none |
| `performHeroPrimaryAction` | `+PopoverTiers.swift:69` | none |

The whole `BannerModel` pipeline (`activeBanner`, `dismissBanner`, `performBannerFix`, `noHeadphonesBanner`) is also unreachable: `activeBanner` is only read by `bannerToShow`, and nothing reads `bannerToShow`. Roughly 250 lines of "the UI" is dead code that makes every later edit ambiguous.

### 1.2 Two device models, three sources for one fact

- `devices: [DeviceRowModel]` — paired Bluetooth devices (headphone facts).
- `ecosystemDevices: [EcosystemDevice]` — mesh peers and this Mac (machine facts).

The hero (`HeadphoneHeroView`) speaks in headphones, built from `devices`. The list (`MacListView` → `macRows`) speaks in machines, built from `ecosystemDevices`. The fact "who holds the headphones right now" is derived three different ways: `localConnectedHeadphone`, `activePeerHolder`, and `ClusterPeerInfo.heldDeviceName`. They can disagree, and the UI has no single answer to show.

### 1.3 The UI uses the wrong nouns

`MacListView` is titled **"Macs"** but renders `availablePeers`, which comes from `ClusterPeerInfo` — a list that includes iPad, iPhone and TV peers (`HandoffCoordinator.swift:76-86` maps them to `ipad` / `iphone` / `tv` icons). The popover literally labels an iPad as a Mac. Meanwhile the trailing `contextMenu` on a peer row offers **"Copy Address"**, which copies a peer ID that is not a Bluetooth address, and **"Reveal in Bluetooth Settings"**, which is meaningless for a remote device.

### 1.4 Presentation logic lives inside the state object

`MenubarViewModel` (800 lines) is simultaneously: a SwiftUI `ObservableObject`, a Bluetooth action executor, a mesh broadcaster, a preferences store, a launch-agent plist writer, an error-copy formatter, and a color policy. Views cannot be previewed or tested without the whole handoff stack alive. This is the root cause of "every change breaks something else".

### 1.5 Fragile string contracts

`statusSummary == "No Headphones Selected"` is compared as a literal in three separate presentation properties. A wording change in `HandoffCoordinator.statusDescription` silently breaks the empty state.

### 1.6 Layout ownership is split

`PopoverRootView` hardcodes `.frame(width: 380)`; `MacListView` hardcodes `ScrollView.maxHeight: 280`; `AppDelegate` sizes the popover from `contentViewController.view.fittingSize` and falls back to `350×100`. Nothing owns the popover's size, so content changes and popover size drift independently.

### 1.7 Popover dismissal is handled twice

`NSPopover.behavior = .transient` already closes on outside clicks. `AppDelegate` adds a global event monitor that closes again on any outside click, plus a local monitor that is never installed. Two mechanisms, one bug surface.

### 1.8 Custom styling where AppKit already solved it

`MacRowView` stacks three `.overlay` layers, a `DragGesture` for press state, and `NSCursor.pointingHand.set()` in `onHover`. The cursor is never restored if the row disappears while hovered, and the triple overlay is what makes the rows read as heavy next to a native Control Center panel.

### 1.9 No tokens, no accessibility, no verification

- Font sizes inline everywhere: 8.5, 10, 10.5, 11, 12, 13, 15, 18. Radii inline: 5, 7, 8, 10, 12.
- Zero `accessibilityLabel` / `accessibilityValue` / `accessibilityAction`.
- Zero tests. No way to see the empty/error/busy states without reproducing them live, which is why every iteration was validated by "looks fine on my Mac right now".
- `DeviceRow.swift` and `PopoverCards.swift` are stub files whose entire content is a private enum named `Retired…`. The previous rebuild left its scaffolding in the tree.

### 1.10 Destructive actions have no separation

`MacRowView`'s row tap calls `handleDeviceAction`, which **connects if no headphones are held and disconnects if they are**. A single click on a row can drop the user's audio. In a panel the width of a business card, that is the wrong default.

---

## 2. Goals, non-goals, invariants

### Goals

1. One question per surface. The popover answers *"where is my audio and how do I move it?"* and nothing else.
2. One source of truth per fact, enforced by types rather than by comments.
3. Every state the handoff engine can be in has a designed, reachable screen.
4. Actions report in-flight, success, failure, and refusal distinctly.
5. Native-first: standard controls, materials, and SF Symbols; no fake glass, no cursor hacks.
6. Maintainable: views are dumb, presentation is pure and unit-tested, and the whole UI can be inspected offline from fixtures.
7. No regressions in handoff behaviour, idle CPU (~0%), or the 0-dependency build.

### Non-goals

- Changing arbitration, mesh protocol, Bluetooth strategy, or media detection.
- iOS/Android UI parity (separate work).
- Dropping macOS 13 support.
- New packages, new frameworks, or a Xcode project.

### Invariants

- `Package.swift` stays dependency-free, `.macOS(.v13)`, one executable product.
- The app stays `LSUIElement` (menu bar only, no Dock icon).
- UI refresh stays event-driven. A repeating timer is allowed **only while the popover is open** (for relative timestamps), and must be cancelled on close.
- The coordinator's public API is consumed read-only. No new state is invented inside views.

---

## 3. Design brief

### 3.1 Principles

1. **Ambient state belongs to the menu bar.** The glyph shows disabled / idle / holding / peer-holding / attention. The popover is detail, never the only place a state is visible.
2. **Provenance over abstraction.** Every screen says which physical device is involved and which machine holds it. No "Audio active" without a subject.
3. **Destructive is never the default.** Clicking a device row means *move audio here*. Disconnect lives on the active route card and in Settings.
4. **Actions are slow, so the UI must admit it.** Handoffs take 0.8–12s. Rows lock, show progress, and expose a cancel affordance instead of silently changing state.
5. **Refusal is a first-class outcome.** `AUDIO_IN_USE` / busy / permission errors get designed copy and one fix action — not a red row and a shrug.
6. **Progressive disclosure.** Three sections maximum in the popover. Diagnostics, volume, launch-at-login and headphone management live in a real Settings window.

### 3.2 Surfaces

| Surface | Owner | Content |
| --- | --- | --- |
| **A. Menu bar glyph** | `StatusItemController` | 18pt template symbol reflecting `AppState`; tooltip carries the one-line status |
| **B. Popover** | `PopoverView` | 320pt wide: status header, route card, device list, footer |
| **C. Settings window** | `SettingsWindowController` | General / Headphones / Advanced tabs, standard AppKit window |
| **D. First-run coach** | inline in popover | shown when nothing is managed; no separate onboarding window |

### 3.3 The popover's one job

Everything that is not *"where is audio"* or *"move it"* is banned from the popover: no counters, no peer counts, no port numbers, no diagnostics log, no volume, no launch-at-login, no "last change 14:02:11".

---

## 4. Layout and wireframes

Fixed content width **320pt**, horizontal padding 14, vertical padding 12, section gap 12. Maximum popover height 460 with the device list scrolling internally.

```
┌──────────────────────────────────────────┐  320
│  AudioHandoff              [  On  ]      │  header: 13 semibold + switch
│  Headphones on iPhone                    │  status line: 11 secondary
├──────────────────────────────────────────┤
│  ┌────────────────────────────────────┐  │
│  │ (◉)  Sony WH-1000XM4               │  │  route card: 40pt icon tile
│  │      Held by iPhone · Apple Music  │  │  + name 13 semibold + meta 11
│  │                      [ Disconnect ]│  │  + trailing bordered button
│  └────────────────────────────────────┘  │
│                                          │
│  DEVICES                                 │  section header 10 uppercase
│  ┌────────────────────────────────────┐  │
│  │ ▣  Chris's MacBook Pro   This Mac  │  │  row 44pt, no card chrome
│  │    Not connected              ›    │  │  hover shows chevron
│  ├────────────────────────────────────┤  │
│  │ ▢  Chris's iPhone                  │  │  active row: green check
│  │    Playing · Apple Music      ✓    │  │  non-interactive
│  ├────────────────────────────────────┤  │
│  │ ▢  Living Room TV                  │  │
│  │    Idle · seen 20s ago        ›    │  │
│  └────────────────────────────────────┘  │
├──────────────────────────────────────────┤
│  ● Mesh connected              ⚙︎        │  footer 28pt: status dot + gear
└──────────────────────────────────────────┘
```

Route card is the only card. Rows are flat separators inside one grouped container (like macOS System Settings), not eight individual glass rectangles.

### 4.1 Local holds (default happy path)

```
┌──────────────────────────────────────────┐
│  AudioHandoff              [  On  ]      │
│  Playing on this Mac                     │
├──────────────────────────────────────────┤
│  ┌────────────────────────────────────┐  │
│  │ (◉)  Sony WH-1000XM4               │  │
│  │      Connected here · Apple Music  │  │
│  │                      [ Disconnect ]│  │
│  └────────────────────────────────────┘  │
│  DEVICES                                 │
│  │ ▣  Chris's MacBook Pro   This Mac ✓│  │
│  │ ▢  Chris's iPhone   Idle · 5s ago ›│  │
├──────────────────────────────────────────┤
│  ● Mesh connected                      ⚙︎ │
└──────────────────────────────────────────┘
```

### 4.2 Nothing managed (first run / unmanaged)

```
│  AudioHandoff              [  On  ]      │
│  No headphones selected                  │
├──────────────────────────────────────────┤
│  ( )  Choose headphones                  │
│       AudioHandoff needs to know which   │
│       headphones it may move between     │
│       your devices.                      │
│                            [ Choose… ]   │
│  DEVICES                                 │
│  │ ▣  Chris's MacBook Pro   This Mac   │  │
├──────────────────────────────────────────┤
│  ○ Mesh not found                      ⚙︎ │
```

`Choose…` opens Settings → Headphones with the list focused.

### 4.3 Transfer in flight

```
│  AudioHandoff              [  On  ]      │
│  Moving audio to this Mac…               │
├──────────────────────────────────────────┤
│  ┌────────────────────────────────────┐  │
│  │ (◉)  Sony WH-1000XM4               │  │
│  │      Waiting for iPhone to release │  │
│  │                       [ Cancel ]   │  │
│  └────────────────────────────────────┘  │
│  DEVICES                                 │
│  │ ▣  Chris's MacBook Pro   ◌  Connecting│
│  │ ▢  Chris's iPhone   Holding   (dim) │  │  other rows disabled
```

### 4.4 Refused / busy / error

One inline message block below the route card, never a banner system:

```
│  ┌──────────────────────────────────────┐│
│  │ ⚠︎  iPhone is still playing           ││  orange, 11pt, 2 lines max
│  │    Pause it there, then try again.   ││
│  │    [ Try Again ]        [ Details ]  ││
│  └──────────────────────────────────────┘│
```

`Details` opens Settings → Advanced with the relevant diagnostic highlighted. `Try Again` re-runs the same transfer.

---

## 5. State matrix (the contract)

`AppState` is a single derived enum. Every screenshot, test and fixture refers to one of these ten cases.

| # | State | Glyph | Header status | Route card | List | Primary action |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `disabled` | `arrow.triangle.2.circlepath.slash` | "Automatic switching paused" | shows last known route, dimmed | rows disabled | header switch to resume |
| 2 | `noHeadphones` | `headphones.circle` | "No headphones selected" | coach card | local + peers listed | Choose… |
| 3 | `noPeers` (mesh empty, local only) | `headphones` | "Local only" | local route card if connected | single local row, no "DEVICES" header | row hidden (already here) |
| 4 | `idle` (headphones off, peers visible) | `headphones` | "Headphones not connected" | none | peers listed, "DEVICES" header | row actions per row |
| 5 | `localHoldingPlaying` | `waveform.circle.fill` (green dot) | "Playing on this Mac" | connected here + media | active local row check | Disconnect (card) |
| 6 | `localHoldingIdle` | `headphones.circle.fill` | "Connected here, idle" | connected here | active local row check | Disconnect (card) |
| 7 | `peerHolding` | `arrow.triangle.swap` | "Headphones on iPhone" | held by peer + peer media | peer row check, local row "Transfer here" | Transfer to this Mac |
| 8 | `transferring` | animated `arrow.triangle.swap` | "Moving audio to this Mac…" | progress + Cancel | rows locked, target spinner | Cancel |
| 9 | `attention` (busy / refused / permission) | `exclamationmark.circle` | "Couldn't move audio" | last route | target row normal | Try Again / Open Settings |
| 10 | `error` (Bluetooth / permission failure) | `headphones.slash` (red tint) | "Audio needs attention" | last route dimmed | rows disabled | Open Bluetooth Settings |

Rules:

- When a message is showing it owns the primary action; the route card drops its button so the same action never appears twice.
- Exactly one glyph per state. No combinations decided ad hoc inside a view.
- `attention` and `error` clear when the next successful state transition arrives, not on a timer.
- Local media (`isPlaying`) is shown **only** inside the route card and inside the local row's meta line. Never in the header, footer, or a second hero.
- Peer "seen 20s ago" text is the only relative time, rendered in row meta, updated by the popover-only ticker.
- Header switch is the single on/off control in the entire app.

---

## 6. Interaction spec

### Popover

| Trigger | Result |
| --- | --- |
| Click inactive device row | transfer audio to that device (route card switches to `transferring`) |
| Click active row | nothing (row is inert, cursor stays arrow) |
| Click row while `transferring` | ignored; target shows Cancel |
| Hover row | background tint + trailing `chevron.right`; no cursor change |
| Trailing `…` (hover only) | menu: *Copy device name*, *Show in Settings*, *Forget in AudioHandoff* (peers: *Copy name*, *Details*) |
| Click route card button | Disconnect (local holds) / Transfer here (peer holds) / Cancel (in flight) |
| Escape | close popover (`.transient` handles this; no custom monitor) |
| ↑ / ↓ then Return | activate focused row |
| Tab / Shift-Tab | move focus through switch → card button → rows → gear |
| Click gear | open Settings window, close popover |
| Click header switch | toggle `isEnabled`; popover stays open, state becomes `disabled` |

### Status item

| Trigger | Result |
| --- | --- |
| Left click | toggle popover |
| Right click / ctrl-click | menu: *Open AudioHandoff*, *Pause Automatic Switching* (dynamic), separator, *Settings…* (⌘,), *Quit AudioHandoff* (⌘Q) |
| Tooltip | one line of `statusDescription` — never the only carrier of state |

### Settings window (new, standard, resizable, 480×400, remembers position)

- **General** — Automatic switching (master toggle, mirrored), Auto-Transfer when playing, Show notifications, Launch at login (already implemented in the view model, currently unreachable), Volume after connect (toggle + slider + reset).
- **Headphones** — all paired audio devices with checkboxes for "manage", plus Disconnect for the connected one; empty state explains pairing via Bluetooth Settings with a button.
- **Advanced** — mesh port + peer table (name, platform, last seen, holding), recent diagnostics (15 rows, expandable reason/details), *Copy diagnostics*, *Reveal log file*, *Reset managed headphones*.

Settings is a real `NSWindow` owned by `SettingsWindowController`, not a slide-over inside a 380pt popover.

### In-flight and failure policy

- On transfer: lock the list, show target spinner, start a 12s ceiling (matches `manualTakeoverWindow`).
- On `AUDIO_IN_USE`: state `attention`, copy names the holder, offer *Try Again*; do not clear the previous holder info.
- On timeout: state `attention` with "iPhone didn't respond", offer *Try Again* and *Details*.
- No new notification types. System notifications remain owned by `HandoffCoordinator`.

---

## 7. Design system

`UI/DesignSystem/` is the only place literal values are allowed.

### Tokens

| Token | Value |
| --- | --- |
| `AHColor.route` | `.green` (route here / playing) |
| `AHColor.attention` | `.orange` |
| `AHColor.failure` | `.red` |
| `AHColor.idle` | `.secondary` |
| `AHColor.rowHover` | `Color.primary.opacity(0.05)` |
| `AHColor.separator` | `Color.primary.opacity(0.08)` |
| `AHColor.cardFill` | `.regularMaterial` (single material, one per screen) |
| `AHFont.title` | 13 semibold |
| `AHFont.body` | 12 regular |
| `AHFont.meta` | 11 regular, secondary |
| `AHFont.section` | 10 semibold, uppercase, tracking 0.4 |
| `AHFont.numeric` | 11 monospacedDigit |
| `AHSpace.xs/s/m/l` | 4 / 8 / 12 / 16 |
| `AHRadius.card/control` | 10 / 6 |
| `AHMotion.quick` | `.easeOut(duration: 0.16)` |
| `AHMotion.state` | `.spring(response: 0.28, dampingFraction: 0.86)` |

Motion is used only for state transitions (row check appears, card changes, list lock). Hover is instant.

### Components (7 total, all in `Components.swift`)

`AHRouteCard` · `AHDeviceRow` (structure: icon, title, meta, trailing accessory) · `AHStatusLine` · `AHSectionHeader` · `AHIconTile` · `AHInlineMessage` · `AHFooter`.

Rules: no view may contain a raw `.font(.system(size:))`, a raw `Color.green`, or a `.overlay` stack. Components take a `*Presentation` struct, never the store.

### Accessibility (part of the build, not a later pass)

- Each row: `.accessibilityElement(children: .combine)`, label `"<name>, <platform>"`, value `"<playing/idle/holding>, <detail>"`, hint `"Transfers audio to this device"`.
- Route card: value names holder and media; button labeled *Disconnect* / *Transfer here*.
- Glyph: `accessibilityDescription` from the state, e.g. "AudioHandoff, headphones on iPhone".
- Respect `NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency` (solid `Color(nsColor: .windowBackgroundColor)` instead of material), `…ShouldIncreaseContrast` (separator 0.18, borders visible), and Reduce Motion (no spring, no pulse).
- Minimum hit target 24pt; rows are 44pt.
- All strings go through a `Copy` enum (localization-ready, no concatenation in views).

---

## 8. Architecture

### 8.1 Layer rule

```
Core (unchanged)      HandoffCoordinator · MeshNetworkManager · BluetoothController
                      MediaRemoteObserver · AudioActivityMonitor
        ↓ read-only
Model                 AppSnapshot (value type) · SnapshotBuilder (main actor)
        ↓
Presentation (pure)   PopoverPresenter · SettingsPresenter · StatusItemPresenter
        ↓
Views (dumb)          SwiftUI, no logic, no direct coordinator access
```

The single rule that prevents the last three rewrites from repeating: **no view and no presenter may call `HandoffCoordinator`, `BluetoothController` or `MeshNetworkManager`.** Only `SnapshotBuilder` does, and only to read.

### 8.2 Snapshot

```swift
struct AppSnapshot: Equatable {
    var isEnabled: Bool
    var managed: [HeadphoneSnapshot]      // name, address, isConnected
    var devices: [DeviceSnapshot]         // id, name, icon, isLocal, playback, holder, lastSeen
    var localRoute: RouteSnapshot?        // which headphone is here, media app/title
    var peerRoute: RouteSnapshot?         // which peer holds it, media app
    var mesh: MeshHealth                  // .connected(peerCount) / .notFound / .failed
    var transfer: TransferSnapshot?       // .idle / .toLocal(since:) / .toPeer(id, since:)
    var notice: Notice?                   // .busy(holder) / .permission / .timeout / .error(String)
    var timestamp: Date
}
```

`AppSnapshot` is the only input to presentation. It is a plain value type, so every state in §5 is reproducible in a fixture.

### 8.3 Store and refresh

`StateStore: ObservableObject` holds `@Published var snapshot: AppSnapshot`.

- Rebuild on `HandoffCoordinator.onStateChanged`, media state change, BT connect/disconnect completion, app wake, and popover open.
- Coalesce rebuilds on a 200ms trailing debounce; skip publish if `snapshot` is unchanged.
- 1s ticker for relative times **only while the popover is open**; invalidated on close.
- No direct `Timer` polling of Bluetooth or mesh from the UI layer.

### 8.4 Package change

`Package.swift` gains one dependency-free library target and one test target so the state matrix is unit-testable without AppKit:

```swift
.target(name: "AudioHandoffPresentation", path: "Sources/Presentation"),
.testTarget(name: "AudioHandoffPresentationTests",
            dependencies: ["AudioHandoffPresentation"],
            path: "Tests/AudioHandoffPresentationTests"),
.executableTarget(name: "AudioHandoffMac",
                  dependencies: ["AudioHandoffPresentation"], ...)
```

`Sources/Presentation` contains only the snapshot, presenters, copy, icons and fixtures — no SwiftUI, no AppKit. The executable target lists `exclude: ["Presentation"]` so both targets share one source tree; everything else stays in the executable target.

### 8.5 Offline gallery (the reason this rebuild will converge)

Launch with `--ui-gallery` to open a debug window rendering the popover for all ten fixture states side by side, plus one "stress" fixture: 8 peers, long names, dark mode, Reduce Transparency. This makes design review a 5-second loop instead of a hardware scavenger hunt, and it is the acceptance gate for phases 2–4.

Fixtures live in `Sources/Presentation/Fixtures.swift`, plain `AppSnapshot` values, no coordinator, shared by the gallery and the tests.

---

## 9. File plan

### Deleted (15 files, 1,767 lines)

| File | Lines | Reason |
| --- | --- | --- |
| `Sources/MenubarViewModel.swift` | 800 | split into snapshot model + store + actions |
| `Sources/MenubarViewModel+PopoverSSoT.swift` | 110 | replaced by presenters |
| `Sources/MenubarViewModel+PopoverTiers.swift` | 87 | dead API |
| `Sources/AppDelegate.swift` | 212 | replaced by `MenuBarController` + app bootstrap |
| `Sources/MacRowView.swift` | 136 | replaced by `AHDeviceRow` |
| `Sources/HeadphoneHeroView.swift` | 99 | replaced by `AHRouteCard` |
| `Sources/SettingsSheetView.swift` | 96 | replaced by real Settings window |
| `Sources/FooterBarView.swift` | 57 | replaced by `AHFooter` |
| `Sources/MacListView.swift` | 39 | replaced by `DeviceListView` |
| `Sources/PopoverRootView.swift` | 32 | replaced by `PopoverView` |
| `Sources/TopBarView.swift` | 32 | replaced by header component |
| `Sources/PopoverTokens.swift` | 31 | replaced by `DesignSystem` |
| `Sources/MenubarPopdownView.swift` | 22 | replaced by `PopoverView` |
| `Sources/PopoverCards.swift` | 7 | retired stub |
| `Sources/DeviceRow.swift` | 7 | retired stub |

### Added (under `macos/Sources/`)

```
App/
  AudioHandoffApp.swift        bootstrap: NSApplication, accessory policy, wiring
  MenuBarController.swift      NSStatusItem + NSPopover lifecycle, glyph rendering
  SettingsWindowController.swift
Model/
  StateStore.swift             ObservableObject, debounce, ticker lifecycle
  SnapshotBuilder.swift        coordinator/observer → AppSnapshot (only importer)
  PopoverActions.swift         transfer/disconnect/toggle, in-flight bookkeeping
Presentation/                  (library target, no AppKit)
  AppSnapshot.swift            value types + stale/route helpers
  AppState.swift               ten-state derivation with fixed precedence
  Copy.swift                   every user-visible string
  Icons.swift                  name/platform → SF Symbol
  PopoverViewModel.swift       section/row/card view models
  PopoverPresenter.swift       AppSnapshot → PopoverViewModel (pure)
  StatusItemPresenter.swift    AppSnapshot → glyph + tint + tooltip (pure)
  Fixtures.swift               ten states + 8-peer stress, shared with tests
  SettingsPresenter.swift
UI/DesignSystem/
  DesignSystem.swift
  Components.swift
UI/Popover/
  PopoverView.swift
  RouteCardView.swift
  DeviceListView.swift
  DeviceRowView.swift
  PopoverHeader.swift
  PopoverFooter.swift
  InlineMessageView.swift
UI/Settings/
  SettingsWindowView.swift
  GeneralTab.swift
  HeadphonesTab.swift
  AdvancedTab.swift
UI/Gallery/
  GalleryWindow.swift          --ui-gallery presenter preview
Tests/AudioHandoffPresentationTests/
  StateMatrixTests.swift       10 states × (glyph, header, primary action)
  PresenterTests.swift         long names, 8 peers, stale peers, mesh empty
```

`AppDelegate`-style global singleton access disappears from views; `AudioHandoffApp` owns one `StateStore` and injects it via `.environmentObject`.

---

## 10. Execution phases

Each phase ends with a runnable app and a rollback point (a commit on `ui/rebuild`).

### Phase 0 — Branch, baseline, gallery scaffold (0.5 day)

- `git switch -c ui/rebuild`; tag the current build as `ui/legacy` for comparison.
- Add `--ui-gallery` argument handling that opens a window with one static fixture.
- Add the test target and one trivial passing test to prove `swift test` works.
- Record baseline: idle CPU/RSS of the current build (`ps -o pid,rss,%cpu`), popover height with 0/1/8 peers.

**Acceptance:** `swift build && swift test` green; gallery opens with a placeholder; baseline numbers recorded in this doc's appendix.

### Phase 1 — Model, builder, presenter (0.5 day)

- `AppSnapshot`, `PopoverViewModel`, `Copy`, `PopoverPresenter`, `StatusItemPresenter`.
- `SnapshotBuilder` mapping every existing signal (including the three holder sources) into exactly one `RouteSnapshot`, with precedence: `localConnectedHeadphone` → `activePeerHolder` → `ClusterPeerInfo.heldDeviceName` → none.
- 10 state tests.

**Acceptance:** tests cover every row of §5; the app still shows the old UI (no wiring yet).

### Phase 2 — Design system + popover shell against fixtures (1 day)

- Tokens, 7 components, `PopoverView` skeleton, all ten fixtures in the gallery.
- Wire `MenuBarController` to render the new popover from fixtures only (no live data).

**Acceptance:** gallery passes design review in light + dark, Reduce Transparency, Increase Contrast, 8-peer stress; no literal colors/fonts outside DesignSystem.

### Phase 3 — Live data and actions (0.75 day)

- `StateStore` + debounce + popover-only ticker; `PopoverActions` with in-flight bookkeeping and the 12s ceiling.
- Row click / card button / trailing menu / cancel; `attention` and `error` transitions.
- Delete the old popover wiring from `AppDelegate` as soon as the new one renders live.

**Acceptance:** manual matrix below green with mock peers; no view imports a core class.

### Phase 4 — Status item, Settings window, menus (0.5 day)

- `StatusItemController` glyph state machine (template symbol + colored dot only for attention/error), tooltip.
- Right-click menu, ⌘, and ⌘Q commands.
- Settings window: General / Headphones / Advanced, including launch-at-login and diagnostics that were previously unreachable.

**Acceptance:** all ten states reflected in the glyph; Settings controls round-trip to `UserDefaults`; window restores position.

### Phase 5 — Delete legacy, accessibility, polish (0.5 day)

- Remove the 15 files; delete `BannerModel`, `DeviceSection`, `MenuBarTint`, and the presentation extension from the tree (not just unreferenced).
- VoiceOver pass over all ten states; keyboard pass; Reduce Motion; hit targets.
- Remove the custom global event monitor; rely on `.transient`.

**Acceptance:** `rg "MenubarViewModel|BannerModel|ultraThinMaterial" macos/Sources` returns nothing; VoiceOver announces every state sensibly.

### Phase 6 — Ship and soak (0.25 day)

- `./build_app.sh`, install, 24h soak with real headphones and at least one peer.
- Verify idle CPU ~0% with the popover closed, 320pt width with 0/1/8 peers, and no popover content jumping when state changes.
- Update `README.md` (menu bar section) and `docs/DEBUGGING.md` (states, gallery, where diagnostics moved).

**Acceptance:** DoD checklist (§14).

---

## 11. Verification

### Automated

```bash
cd macos
swift build                 # compile gate
swift test                  # state matrix + presenter tests
swift run AudioHandoffMac --ui-gallery   # visual gate for all fixtures
```

### Manual state matrix (per state)

For each of the ten states: glyph correct · header sentence correct · no stale data · primary action does the right thing · secondary elements disabled where specified. State 8 and 9 must be reachable via `scripts/mock_mesh.py` (`request`, `release`, `announce`) and by disabling Bluetooth, not by guessing.

### Energy

`top -pid <pid> -l 3` with the popover closed must show ~0.0% CPU and the ticker must not exist (`sample` should show no repeating timer). With the popover open, the 1s ticker is the only periodic work.

### Not claimed as verified

Anything this plan cannot check from a terminal: appearance on other macOS versions, VoiceOver quality, real handoff timing with physical devices. Those are checked by the person running the build; the plan does not treat a successful compile as evidence of a working UI.

---

## 12. Risks

| Risk | Mitigation |
| --- | --- |
| Regressing handoff behaviour while replacing the UI | Core untouched; UI only reads; regression script = manual matrix + one real handoff per platform |
| Popover sizing drift | one owner (`MenuBarController`), fixed 320 width, max height 460, tested at 0/1/8 peers |
| New UI hides a failure the old banner surfaced | `attention`/`error` states are part of the matrix and covered by fixtures |
| Losing diagnostics during the move | Settings → Advanced ships in Phase 4, before legacy deletion in Phase 5 |
| Phase 2 design review churn | fixtures first, live wiring after; review the ten states, not the app |
| `build_app.sh` kills by name pattern (`pkill -9 -f AudioHandoffMac`) | out of scope for this rebuild, but note it: a pattern kill can hit unrelated processes; replace with recorded PID or `osascript -e 'quit app "AudioHandoff"'` in a follow-up |
| Scope creep into protocol/coordinator | any core change is a separate branch and PR |

---

## 13. Open decisions

1. **Popover width** — 320 (recommended, matches Control Center density) vs 340–360 for longer device names. Names truncate with a tooltip either way.
2. **Menu bar glyph** — SF Symbol driven by state (recommended, automatic dark/light, no asset upkeep) vs keeping the custom template `MenuBarIcon` with an overlaid state dot. If brand matters, keep the custom glyph for `idle`/`holding` and use symbols only for `error`.
3. **Settings surface** — separate window (recommended, ⌘, works, room to grow) vs in-popover sheet. Sheet keeps one window but cannot hold three tabs with diagnostics.
4. **Paired-headphone management** — expose "manage/unmanage + disconnect" in Settings → Headphones (recommended, since `toggleManaged` and `toggleLaunchAtLogin` already exist but are unreachable) vs keeping management implicit.

---

## 14. Definition of done

- [ ] All 15 legacy UI files deleted; no reference to `MenubarViewModel` anywhere.
- [ ] Ten states implemented, each reachable in the gallery and in the app.
- [ ] No literal font sizes, colors, radii or spacings outside `DesignSystem.swift`.
- [ ] No view or presenter references a core class; `SnapshotBuilder` is the only bridge.
- [ ] `swift build`, `swift test` green; tests cover the full state matrix.
- [ ] Settings window implements General / Headphones / Advanced, including previously unreachable controls.
- [ ] VoiceOver, keyboard, Reduce Transparency, Increase Contrast, Reduce Motion verified by hand.
- [ ] Idle CPU ~0% with popover closed; no timer alive when closed.
- [ ] `README.md` and `docs/DEBUGGING.md` describe the new surfaces and the `--ui-gallery` flag.
- [ ] 24h soak with real hardware and at least one peer, no missed handoff attributable to the UI layer.


---

## Appendix A — Progress log

**2026-11-11 — Phases 0 and 1 shipped on branch `ui/rebuild` (base `483eee6`).**

- `Package.swift` now builds `AudioHandoffPresentation` (pure) + `AudioHandoffPresentationTests`; the executable depends on both, with `exclude: ["Presentation"]`.
- Snapshot model: `AppSnapshot`, `HeadphoneSnapshot`, `DeviceSnapshot`, `RouteSnapshot`, `MeshHealth`, `TransferSnapshot`, `Notice`, `PlaybackPhase`.
- `AppState` derives ten states in one place with fixed precedence: disabled → noHeadphones → transferring → notice.failure → notice → route → mesh.
- Pure presenters: `PopoverPresenter`, `StatusItemPresenter`, plus `Copy` and `Icons`. All display strings and symbol names live here.
- `Sources/Model/SnapshotBuilder.swift` is the only bridge to the coordinator/observers (read-only), with route precedence: local Bluetooth → `activePeerHolder` → peer `heldDeviceName`.
- `--ui-gallery` opens a presenter preview for all ten states plus an 8-peer stress case, with no Bluetooth, mesh, or coordinator started.
- Legacy UI untouched and still shipping: this phase changed no behaviour.
- Known gap found while implementing: the original nine-state matrix had no state for "enabled, managed, headphones simply not connected, peers visible". `idle` was added as state 4 and the matrix above updated.

- **Browser prototype:** `design/popover-demo.html` (self-contained, no build step) renders all ten states plus an
  8-peer stress case with the real copy, live transfer simulation, light/dark, and a Reduce Transparency variant.
  It also prototypes the interaction surfaces: the row “…” / right-click menu, the status-item right-click menu,
  and a Settings window with General / Headphones / Advanced tabs (opened by the gear, or by a menu action).
  It is the visual reference for Phase 2; any change agreed there should land in the SwiftUI components, not the demo.
**2026-11-12 — V2 adopted and implemented (Phases 2–4 landed together).**

The functionality-first direction from `design/popover-v2.html` replaced the V1 dashboard. The popover is now:
banner (only when paused) → hero (the headphones are the header) → coach OR one action → quiet line → targets →
message. No title band, no device list, no footer, no section headers, no master switch.

- **Model:** `PopoverModel` / `HeroModel` / `PopoverActionModel` / `TargetModel` / `MessageModel` replace the row-based
  `PopoverViewModel`. Targets carry both `isDisabled` (inert) and `isDimmed` (faded), so the holder keeps full-strength
  green while being un-clickable. The action bar disappears whenever a message is present.
- **View:** `Sources/PopoverView.swift` — 320pt, 12pt padding, 50pt hero tile, 32pt action bar, 9pt targets,
  9.5pt uppercase section label, `TargetWrapLayout` reproducing `flex: 1 1 64px` (4 tiles per row at 320pt).
  Height is intrinsic; `AppDelegate` sets `popover.contentSize` from `fittingSize` on every model change.
- **Store:** `PopoverStore` builds exactly one snapshot per change, owns the in-flight `TransferSnapshot`
  (8s window, ends early when the route reaches the target), and maps every control to the existing
  `MenubarViewModel` / `HandoffCoordinator` actions. No view touches a core class.
- **Status item:** `StatusItemPresenter` now drives the glyph (template, or palette-tinted green/orange/red).
- **Settings:** real window (`SettingsWindowController`) with General / Headphones / Advanced. Headphones is the
  first reachable management surface for paired devices; Advanced carries mesh port, peers and diagnostics.
- **Deleted:** `PopoverRootView`, `MenubarPopdownView`, `TopBarView`, `HeadphoneHeroView`, `MacListView`,
  `MacRowView`, `FooterBarView`, `SettingsSheetView`, `PopoverTokens`, `PopoverCards`, `DeviceRow`,
  `MenubarViewModel+PopoverSSoT`, `MenubarViewModel+PopoverTiers`.
- **Bugs found and fixed while porting:** `arrow.triangle.2.circlepath.slash` is not an SF Symbol (the paused glyph
  and menu bar icon rendered blank); the holder target was dimmed like a disabled one; failure copy could print the
  headline twice; the presenter produced targets in the no-headphones state.
- **Verification:** `swift build` clean, `swift test` 25/25. `AH_UI_EXPORT=<dir> swift run AudioHandoffMac --ui-gallery`
  renders every state offscreen to PNG for layout review (screen capture needs a permission the build machine lacks).
  The “⋯” control is AppKit-backed and appears as a placeholder in those PNGs; it is not broken in the app.

Remaining (Phase 5+): VoiceOver/keyboard pass, 300/320/340pt width comparison, removal of the unused
`MenuBarIcon*.png` assets, idle-CPU and 24h soak checks, README/DEBUGGING updates.
