# FloatingKeyboard: Plan (Option B)

Status: **plan only, nothing implemented yet.** Written 2026-12-22.

Approach chosen: **keep the Swift/SwiftUI app, fix what makes it heavy, and use Rust only
where the work is genuinely heavy** (the language engine behind key resizing and
suggestions). No full rewrite.

Phases, in the order I propose to build them:

| # | Phase | Size | Depends on |
|---|-------|------|------------|
| 0 | Measure, then remove the heavy parts | S–M | none |
| 1 | Manolo theme: local wave on tap (no more wiggle) | S | 0 |
| 2 | Touch layout (large keys, Windows tablet style) | M | 0 |
| 3 | **Invisible key resizing** | M–L | 0, Rust engine |
| 4 | Layout per app | M | 2 |
| 5 | On-device suggestions | M–L | 3 (same engine) |
| 6 | Phone/iPad as the keyboard | L | 4 |
| 7 | Accessibility input (dwell, switch scanning) | M–L | 5 |

---

## Phase 0: Measure, then remove the heavy parts

**First, a baseline** so every later claim is a measurement: idle CPU, CPU while typing,
memory footprint (`footprint <pid>`, Instruments: Time Profiler, Allocations, Animation
Hitches) for each theme, keyboard visible and hidden. Recorded in `docs/perf-baseline.md`.

Fixes, each one checked against the baseline:

1. **Per-key 60 fps timers** (`KeyboardView.swift:1235`, `startWarpAnimation`): every key
   starts its own `Timer` on a shockwave, about 90 at once. Replaced by Phase 1's single
   driver.
2. **Theme backgrounds redraw every frame**: `TimelineView(.animation)` in
   `ThunderBackgroundEffect`, `ThunderGlowEffect`, `ShockwaveLayer`, `LiveFireBackground`,
   `ReactiveNeonBackground`, `ThunderRainBackground` (lines ~2138–2567). Change: pause when the
   panel is hidden or occluded (`NSWindow.occlusionState`), cap at 30 fps, and honour
   "Reduce Motion" (static background).
3. **Polling replaced by events**:
   - Focus poll every 0.4 s (`AccessibilityObserver.swift:125`). Today `AXObserverCreate(0, …)`
     watches pid 0, which is why the poll exists. Create the observer **for the frontmost
     app's pid**, and rebuild it on `didActivateApplicationNotification`. Keep a slow 2 s
     fallback poll for apps with broken AX.
   - Caps lock poll every 0.5 s (`KeyboardViewModel.swift:187`): replace with a
     `flagsChanged` global event monitor.
   - Volume poll every 2 s (`KeyboardView.swift:276`): CoreAudio property listener
     (`kAudioDevicePropertyVolumeScalar`).
   - Clipboard poll every 1 s: keep it (macOS has no pasteboard notification), but only
     compare `changeCount`, and pause while the panel is hidden.
4. **Sounds loaded three ways** (`KeyEventSender.swift`): 21 files × 5 `NSSound`, plus
   `SystemSoundID`, plus raw `Data`. Replace with **one** `AVAudioEngine` and a pool of 8
   `AVAudioPlayerNode`s playing PCM buffers decoded once at launch. Lower latency, roughly
   a third of the audio memory, and volume per key.
5. **Broken development path**: `findAudioURL` looks in
   `/Users/festomanolo/Desktop/projects/...`, but the project now lives on `/Volumes/MacX`.
   Delete that fallback and keep sounds only in the bundle.
6. **`UserDefaults` read on every keystroke** (`sendKey`, `playClickSound`): read the settings
   once into the view model.
7. Remove `print` calls from the hot paths (the event tap and the AX callback).

**Done when:** idle CPU with the keyboard visible on the Glass theme is about 0%, and the
numbers sit next to the baseline in `docs/perf-baseline.md`.

---

## Phase 1: Manolo theme, local wave on tap

**What goes:**
- `applyBoundEffect()`: every key jumps to a random offset on every tap (the wiggle).
- The `ShockwaveTriggered` notification broadcast to all keys on every tap.
- The per-key timers in `startWarpAnimation`.

**What replaces it:** a tap sends a wave out from **that key only**. The tapped key presses
in, the keys right around it rise and settle like a ripple in water, and keys further away
stay still.
