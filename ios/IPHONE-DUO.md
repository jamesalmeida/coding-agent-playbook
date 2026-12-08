# iPhone Duo field notes

What we learned building for the iPhone Duo (iPhone19,4, iOS 27.1+), so the next Duo app doesn't start from zero. Read this before designing any layout that has to work on a Duo, and before testing on one.

> **Status.** Measured on a real iPhone Duo on **iOS 27.3** (December 2026), and on the Xcode 27.2 simulator (iOS 27.2 and 27.1 Duo runtimes). Where the two disagree, the hardware value wins and the difference is called out. Re-measure after major iOS releases.

## The short version

1. **Posture comes from `UIHingeInteraction`'s `status`. The hinge's position on screen comes from `reservedRegions(kind: .division)`.** `UIHinge` has status and angle only, with no rect, axis, or screen.
2. **Decide closed, partially open, and open by `status`, never by angle.** On hardware the screen switch happens near 85° when the phone is held in the hand. On a table, or when opening a phone that has been shut a while, it can happen anywhere from about 21° to 69°. Use the angle only *inside* `partiallyOpen`.
3. **"Closed" is a different screen, not laptop mode.** When the hinge closes, the app moves to the **outer panel**, which has a different size, aspect, size class, safe areas, and vertical bar. Give it its own layout.
4. **Every posture change is a window resize, and `status` arrives first.** The window moves to the other panel **54–145 ms after** the status changes. For a moment traits and reserved regions can still describe the old panel. Content must ride through the resize without tearing down state, and geometry should be read only after the window settles.
5. **Size classes can't identify a Duo.** The inner panel is **regular × regular with the phone idiom**, the same as an iPad. A size-class-only layout puts an iPad layout on an unfolded Duo.
6. **A second `UIScreen` is not an external display.** `UIScreen.screens.count` is 2 while the Duo is open (the dark outer panel is listed) and 1 when closed.
7. **Don't wait for the division's `isActive`.** On hardware it turns on 0.3–0.8 s after the hinge comes to rest, and no callback fires. Take the geometry from the division frame whether or not it's active (pass `.includeInactive`).
8. **The inner panel isn't really @3x.** UIKit renders at `scale` 3 (2007 × 2853), but the panel is **1878 × 2670 native pixels** (`nativeScale` ≈ 2.807) and the system scales down. For pixel-exact work such as video, Metal, or anything sent off-device, use `nativeScale`.
9. **Each panel has its own rotation lock.** If the inner lock is on, opening the phone onto a table stays in landscape (book) and **laptop mode never happens**. Your app can't override that, so detect "book with one half flat" and tell the user.
10. **Lay out by interface orientation, never `UIDevice.orientation`.** `UIDevice.orientation` is reported in the *outer* panel's frame. An upright inner-panel portrait reads as landscape.
11. **The vertical bar is real.** On the outer panel and on the inner panel in landscape, the status bar moves to an **84 pt** trailing bar (leading in landscape-right), and the safe area shifts. Full-screen media UIs can opt out with `preferredVerticalBarBehavior = .disabled`.
12. **You can fold the simulator.** `agent-device fold closed | half-open | open` drives the real hinge API on the iPhone Duo simulator. All point geometry matched hardware exactly, so most layout checks don't need a device.

## Vocabulary

Use these names in specs and code; "folded" and "unfolded" are ambiguous.

| Name | `UIHinge.Status` | Panel | Orientation | What it is |
|---|---|---|---|---|
| **closed** | `.closed` | outer | portrait or landscape | Shut. Runs on the small outer screen. |
| **laptop** | `.partiallyOpen` | inner | portrait (hinge horizontal) | Bottom half on the table, top half upright. |
| **book** | `.partiallyOpen` | inner | landscape (hinge vertical) | Held like a book. |
| **open** (flat) | `.fullyOpen` | inner | any | One flat tablet-like surface. |

How you get into laptop mode on hardware:
- Opening the phone in the hand gives **book**.
- Resting it on a table with one half flat makes the system rotate the UI to portrait (**laptop**). This happens about 0.5 s after the division becomes active, 1–2 s after opening, but only if the inner rotation lock is off.
- The inner panel allows **both portrait orientations**, so either half can be on top. Support `portraitUpsideDown`.
- The outer panel refuses upside-down.

Usable laptop angles on a table: about **100–145°**, typically about 133°. The crease is barely visible at 90–130° from a normal seated position, and a drag across it tracks smoothly.

## API surface (iOS 27.1+)

### UIKit

```swift
// Hinge status and angle. Both types are main-actor bound.
let interaction = UIHingeInteraction { interaction, update in
    guard let hinge = update.hinge else { return }   // nil when the hierarchy gives no hinge updates
    hinge.status   // .unknown, .closed, .partiallyOpen, .fullyOpen
    hinge.angle    // radians; rate and precision are "system policy"
}
view.addInteraction(interaction)

// Where the hinge is, in this view's coordinates.
let divisions = view.reservedRegions(kind: .division, options: .includeInactive)
// ReservedRegion: id, kind (.division / .occlusion), frame (includes margins), margins, isActive
```

- The update handler fires once with the initial state, then on every change. It also fires when the interaction moves between view hierarchies, and now and then at rest with nothing changed, so make it idempotent. Setting `isEnabled = false` drops updates rather than queuing them.
- On a phone or iPad without a hinge, the handler never fires.
- **No notification exists for reserved-region changes.** Re-query in `viewDidLayoutSubviews()` and on every hinge update. Don't poll.
- `.occlusion` regions are system overlays:
  - the status-bar clusters;
  - the outer panel's camera, 37 × 37 pt;
  - an **inactive** 39.5 × 62 pt region on the inner panel with nothing visible there. Ignore inactive occlusions for layout.
- Vertical bar:
  - Opt out with `preferredVerticalBarBehavior` (`.automatic` / `.disabled`) and `setNeedsUpdateOfVerticalBarConfiguration()`.
  - Read the edge from `UITraitCollection.verticalBarEdge` (`.unspecified`, `.leading`, `.trailing`).
  - Related: `UINavigationItem.verticalBarCompressionBehavior`, `UIBarButtonItem.axisBehavior`, `UIViewLayoutRegion.layoutRegionForBarOnEdge(_:extent:)`.

### SwiftUI

```swift
struct DeviceHinge { var status: Status; var angle: Angle }   // .closed, .partiallyOpen, .fullyOpen (no .unknown)
view.onHingeChange { old, new in /* DeviceHingeContext.hinge: DeviceHinge? */ }
GeometryReader { proxy in
    let divisions = proxy.reservedRegions(kind: .division)   // no UIKit bridge needed
}
```

### Gating

Every Duo runs iOS 27.1 or later, so `if #available(iOS 27.1, *)` around the hinge code is enough. Below 27.1, the device is not a Duo; fall back to size classes. Before the first hinge update, a view that already has a division region is a Duo whose posture isn't known yet. Treat it as *unknown*, not flat, to avoid a flat-then-jump layout on a cold launch.

If CI runs an older Xcode than you develop with, also wrap the code in `#if compiler(>=6.4)` (the Swift that ships with the iOS 27 SDK). Otherwise CI won't compile the new symbols.

## Geometry (hardware and simulator agree in points)

| Panel | Render (`scale` 3) | **Native pixels** | `nativeScale` | Physical size |
|---|---|---|---|---|
| Inner | 2007 × 2853 | **1878 × 2670** | ≈ 2.8072 | 7.6 in diagonal, about 430 ppi |
| Outer | 1398 × 2034 | 1398 × 2034 | 3 | 5.4 in diagonal, about 460 ppi |

The simulator renders the inner panel at a true @3x (2007 × 2853, 460 ppi), so it can't show the native-pixel difference.

Points are `x, y, w, h`. Safe areas are `top, left, bottom, right` from the window.

| Posture | Orientation | Panel | Window, pt | Division frame, pt | Safe area | Vertical bar | Size class |
|---|---|---|---|---|---|---|---|
| Laptop | portrait (either way up) | inner | 669 × 951 | 0, 455.5, 669, 40 | 82, 0, 34, 0 | none | regular × regular |
| Book | landscape | inner | 951 × 669 | 455.5, 0, 40, 669 | 0, 0, 34, 84 | trailing 84 pt | regular × regular |
| Open | portrait | inner | 669 × 951 | same, inactive | 82, 0, 34, 0 | none | regular × regular |
| Open | landscape | inner | 951 × 669 | same, inactive | 0, 0, 34, 84 | trailing 84 pt | regular × regular |
| Closed | portrait | outer | 466 × 678 | none | 0, 0, 34, 84 | trailing 84 pt | compact × regular |
| Closed | landscape-left | outer | 678 × 466 | none | 0, 0, 34, 84 | trailing 84 pt | compact × compact |
| Closed | landscape-right | outer | 678 × 466 | none | 0, 84, 34, 0 | leading 84 pt | compact × compact |

With the vertical bar `.disabled`, the bar disappears and the safe area becomes `82, 0, 34, 0` in every orientation.

Laptop mode in detail:

| Region | Points | Render px | **Native px** | Notes |
|---|---|---|---|---|
| Upper half | 0, 0, 669 × 475.5 | 2007 × 1426 | **1878 × 1334** | Rounded inward so it never crosses the crease. Native dimensions are both even; render width 2007 is odd. The status bar overlays the top 82 pt. |
| Division | 0, 455.5, 669 × 40 | 0, 1367, 2007 × 120 | 0, 1278.7, 1878 × 112.3 | A 40 pt band, 20 pt either side of the crease. Nothing interactive goes here. |
| Crease | y = 475.5, zero height | 1426.5 | 1334.8 | Exactly half the panel, on a fractional pixel. One continuous surface, no gap. |
| Lower, usable | 0, 495.5, 669 × 421.5 | | | After the division margin and the 34 pt home indicator. |

## Hinge behaviour (hardware, iOS 27.3)

| Motion | `status` change | Window moves to the other panel after |
|---|---|---|
| Close in the hand, slow or fast | `closed` at **84.4–84.8°** | 82–145 ms |
| Close from laptop, in the hand | `closed` at 81.5° | 73 ms |
| Close from laptop on a table | `closed` at **62.9–68.9°** | 108–124 ms |
| Open in the hand, or reopen right away | `partiallyOpen` at **85.1–85.3°** | 54–95 ms |
| Open after being shut a while | `partiallyOpen` at **20.7–21.8°** | 60–75 ms |
| Up to flat | `fullyOpen`, reported as exactly 180°, after 167.6–173.3° (155.7° on a fast open) | no panel change |
| Down from flat | `partiallyOpen` from 174.4–174.9° | no panel change |

- **The thresholds depend on context, not just angle.** That's why posture must come from `status`. We couldn't pin down the rule from one session.
- **Angle updates while the hinge moves:**
  - median **40 ms** apart (90th percentile 118 ms, fastest 8 ms);
  - median step **1.15°** (90th percentile 5.1°, up to 40° on a fast open);
  - two-decimal resolution.
- **There is no flicker at full open on hardware.** The simulator alternates between 180° and 174.8° while held at the top, but a real Duo doesn't.
- **Division `isActive`** turns on 0.28–0.83 s after the last movement (the simulator takes about 5–6 s). It turns off within 4 ms of `fullyOpen`.
- **Transient values during a panel change:**
  - For 25–55 ms after `closed`, traits report compact × regular on the *inner* panel's bounds.
  - For one layout pass after the window moves, `reservedRegions` can return the previous panel's regions.
- **A posture mapping that held up:**
  - **Laptop:** enter at `partiallyOpen` and ≤ 150°, leave above 165°.
  - **Closed and open:** take them straight from `status`.
  - **Debounce:** start at about 300 ms before emitting geometry that leaves the app, such as a resize request to a server. Local layout can follow immediately.

Simulator differences: closing switched at 58–85° and reopening at 99–115°, varying with speed, and updates came about 1° per 82–239 ms. Don't tune thresholds or debounce against the simulator.

## Testing without hardware

- **Simulator:** the iPhone Duo device type needs the iOS 27.1+ runtime. Xcode 27 ships no Simulator.app; Device Hub replaces it and has no hinge control, and `simctl` has none either.
- **Fold it with `agent-device`.** In T3 Code, open the simulator through the Device panel tools.
  - `agent-device fold closed | half-open | open`
  - `agent-device fold --keyframes '[{"atMs":0,"angle":180},{"atMs":5000,"angle":100}]'` sweeps the hinge from 0° to 180° over time.
  - `agent-device orientation portrait | landscape-left | landscape-right`. The simulator refuses upside-down on the Duo, but hardware allows it on the inner panel.
- **The simulator's angle readback differs slightly.** CoreMotion said about 133° while `UIHinge.angle` said 128.6°. Treat the angle as a hint.
- **Other simulators or iOS versions:** build a debug posture override. A launch argument such as `-DuoPostureOverride laptop` synthesises the division as a zero-thickness crease at half the axis with 20 pt margins, which reproduces the real Duo geometry exactly. This lets layouts be checked on an iPhone or iPad simulator. It shows layouts only: it can't test transitions.
- **Collect readouts from logs.** The unified log truncates messages at about 1 KB. Log each readout in numbered chunks and join them afterwards, or also append it to an NDJSON file in the app's Documents folder. Include a monotonic timestamp (`ProcessInfo.systemUptime`) so you can measure rates and latencies.

Suggested split of what runs where:

| Check | Duo simulator + `fold` | Override on another simulator | Hardware |
|---|---|---|---|
| Layouts in all four postures | primary | fallback | before each milestone |
| Transitions without losing state | yes | no | before each milestone |
| Exact point geometry | yes | no | once per major iOS |
| Native pixel sizes | no | no | once per major iOS |
| Thresholds, debounce, rotation-lock behaviour | no | no | yes |
| Touch near the crease, glare, ergonomics | no | no | yes |
| Accessibility across the crease and vertical bar | first pass | first pass | before release |

## Testing on a physical Duo (or any iPhone)

- **First connection:** plug it into the Mac and unlock it, then tap **Trust**. Turn on **Settings › Privacy & Security › Developer Mode**, which needs a restart. If `xcrun devicectl list devices` doesn't show the phone, check `ioreg -p IOUSB` before anything else. If the phone isn't there, the cable is charge-only or it's plugged into the wrong Mac.
- **Build and install without opening Xcode:**
  1. `xcodebuild … -destination 'id=<udid>' DEVELOPMENT_TEAM=<team> -allowProvisioningUpdates build`. Pass the team on the command line; don't commit it.
  2. `xcrun devicectl device install app --device <udid> <path.app>`.
  3. On the first launch, trust the developer under **Settings › General › VPN & Device Management**.
- **Live logs without `sudo`:** launch with the console attached, and set `OS_ACTIVITY_DT_MODE` so `Logger` lines are mirrored, with nothing lost:
  ```sh
  xcrun devicectl device process launch --device <udid> --terminate-existing --console \
    --environment-variables '{"OS_ACTIVITY_DT_MODE":"enable"}' <bundle-id> > raw.log
  ```
  Otherwise iOS keeps `info`-level lines only in memory, and `log collect --device` (which needs `sudo`) returns just the last few minutes.
- **Both panels:**
  - `xcrun devicectl device info displays` lists each panel's bounds, native size and physical size.
  - `xcrun devicectl device capture screenshot --device <udid> --display-unique-id <id> --destination shot.png` captures either panel. It returns the render size, not the native size.
- **Memory numbers** need the app running under Xcode's debugger; a `devicectl` launch can't show them.
- **Local-network apps:**
  - Add `NSLocalNetworkUsageDescription` (and `NSBonjourServices` if you browse).
  - The phone asks for Local Network once. If the user declines, re-enable it in **Settings › Privacy & Security › Local Network**.
  - If the Mac side listens, macOS's firewall prompt has to be allowed before the first connection succeeds.
- **Rotation locks:** before a laptop-mode test, check that the **inner** rotation lock is off. It's separate from the one you see when the phone is closed.

## Still unknown

- **Screen-switch rule:** exactly what decides the switch angle on a table or after the phone has been shut a while.
- **Native-pixel rendering:** whether a Metal layer at `nativeScale` maps 1:1 to the 1878 × 2670 panel. This is expected but not yet verified.
- **Not yet tested:**
  - tap accuracy inside the division margins;
  - corner radii;
  - VoiceOver, Dynamic Type and Reduce Motion across the crease;
  - an external keyboard in laptop posture;
  - thermals in laptop posture.
