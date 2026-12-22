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
