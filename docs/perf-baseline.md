# Measurements (2026-12-23)

Release builds on the same Intel Mac, keyboard visible and untouched, Desktop layout.
CPU is time used over a 6 s window (100% = one core); memory is `footprint`.

| Theme | CPU before | CPU after | Memory before | Memory after |
|---|---|---|---|---|
| Glass | 47.0% | 0.2% | 46 MB | 45 MB |
| Manolo | 9.8% | 0.2% | 45 MB | 45 MB |
| Neon | 78.3% | 14.7% | 50 MB | 51 MB |
| Fire | 67.5% | 16.7% | 52 MB | 52 MB |
| Thunder | 83.5% | 23.7% | 52 MB | 53 MB |

"After" includes both language models. Not measured: CPU while typing, CPU while hidden, and
Instruments' Animation Hitches.

## Key resizing: share of letters typed wrong

Simulated taps on the Touch layout over 1000 sentences per row that the models never saw.
Noise is the spread of the finger, as a share of key height. `fk-engine/src/bin/bench.rs`.

| Text | Noise | Off | Light | Normal | Strong |
|---|---|---|---|---|---|
| English | 0.05 | 0.00% | 0.00% | 0.00% | 0.00% |
| English | 0.20 | 0.73% | 0.41% | 0.46% | 0.49% |
| English | 0.27 | 5.02% | 3.22% | 3.35% | 3.46% |
| English | 0.35 | 14.76% | 10.29% | 10.48% | 10.63% |
| Kiswahili | 0.05 | 0.00% | 0.00% | 0.00% | 0.00% |
| Kiswahili | 0.20 | 0.74% | 0.46% | 0.51% | 0.56% |
| Kiswahili | 0.27 | 5.02% | 3.28% | 3.44% | 3.55% |
| Kiswahili | 0.35 | 14.77% | 10.74% | 10.92% | 11.10% |
| Mixed | 0.05 | 0.00% | 0.00% | 0.00% | 0.00% |
| Mixed | 0.20 | 0.74% | 0.48% | 0.54% | 0.59% |
| Mixed | 0.27 | 5.03% | 3.25% | 3.39% | 3.50% |
| Mixed | 0.35 | 14.77% | 10.81% | 11.05% | 11.25% |

Light is the default because it was best in every row.

Suggestions save 41% (English), 39% (Kiswahili) and 39% (mixed) of key presses in the same
kind of simulation. Engine time per key: about 23 µs for letters, 0.15 ms for suggestions.
