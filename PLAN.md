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
