# FloatingKeyboard: Plan (Option B)

Status: **all phases built, 2026-12-23.** Measurements are in `docs/perf-baseline.md`.

What differs from the plan below:

- **Volume** was never polled; it is now read, set and observed through CoreAudio.
- **Clipboard** keeps checking its counter while the keyboard is hidden. Pausing would lose
  everything copied in the meantime.
- **Language data** is English Wikinews (CC BY) and Kiswahili Wikipedia (CC BY-SA); the Leipzig
  site could not be reached. See `FloatingKeyboard/Models/LANGUAGE-DATA-NOTICE.txt`.
- **macOS has no Kiswahili completions**, so suggestions use `fk-engine` for both languages.
- **Key resizing defaults to Light**, which had the fewest errors. A key's centre 70% always
  wins, which covers both safety rules in 3.1.
- **Suggestions show on Touch only** by default, so Desktop keys keep their height.

- **Tablet Mode works like Windows'**: the full five-row Windows touch layout (`Tablet`) edge to
  edge, 48% of the screen height (S 38%, M 43%). `WindowTiler` fits covered windows above it, all
  apps at once, and puts them back when the keyboard closes.
- **Opens for every tapped text field**: `TextFieldFinder` checks what was tapped, and switches on
  `AXEnhancedUserInterface` in Chromium browsers and Firefox, which otherwise hide web text fields.

Still to check by hand: a real touchscreen, window tiling with your everyday apps, text reading in each app on the Phase 5 list,
Instruments' Animation Hitches, the switch with real hardware, and the comparison with Apple's
Accessibility Keyboard.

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
| 6 | Accessibility input (dwell, switch scanning) | M–L | 5 |

Languages: **English and Kiswahili**, both from the start (see 3.2).
Dropped: the phone/iPad companion app (decided 2026-12-22).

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

**How it works:**
- **One driver for the whole keyboard**: a `KeyboardRippleField` object on the view model,
  ticked by one `CADisplayLink` (macOS 14+ `NSView.displayLink`) that runs **only while a
  ripple is alive**, then stops.
- Each tap adds a ripple `{origin, startTime, strength}`. Taps that overlap add together (up
  to 6 at once, oldest dropped).
- Each key reads its offset from the field using its **centre in keyboard coordinates**
  (already tracked as `keyCenterInGlobal`):
  - distance `d` from the origin, elapsed time `t`, wavefront at `r = c·t`
  - displacement = `A · e^(−t/τ) · e^(−(d−r)² / 2w²) · sin(k(d−r))`
  - Starting values: `c` ≈ 600 pt/s, `τ` ≈ 0.18 s, `w` ≈ 0.6 key width, radius limited to
    about **2 key widths**, so only the ring of neighbours moves.
  - Output per key: a small **scale** (0.94–1.04) and **vertical lift** (±3 pt), not big
    sideways jumps. The tapped key gets a spring press (`response 0.22, damping 0.55`).
- The ring overlay (`ShockwaveLayer`) is shrunk to one soft ring of the same radius, drawn in
  the same tick, and fades out by 0.4 s.
- The whole effect lasts about 0.35–0.45 s.
- **Reduce Motion** turns it into a brief glow on the tapped key only.
- Haptic (`NSHapticFeedbackManager`) stays.
- Separately, the theme button's full-keyboard shockwave (`ThemeButton`, `triggerShockwave`)
  uses the same field with a larger radius, so there is one physics code path.

**Done when:** typing fast on Manolo shows only local ripples, nothing wiggles, and the
Animation Hitches profile shows no dropped frames. Constants go in one struct so the feel
can be tuned together with you.

---

## Phase 2: Touch layout (large keys)

A fourth layout, **Touch**, next to Desktop, Compact and Numpad (`KeyboardLayout.touch`):

- **Four rows**, about 1.5× today's key height. Letters plus `,` `.` and `?`; no F-row and
  no number row.
- **Layer keys**: `&123` (numbers and symbols, two pages), `😊` (the system emoji picker), and
  `abc` to go back. Shift: tap for one capital, double-tap to lock.
- **Split mode** (toggle): left and right halves at the screen edges for two thumbs.
- **Key preview bubble** above the finger on press. **Long-press** opens the accented letters
  (reuses `alternateCharacters`).
- **Drag along the space bar** moves the cursor (sends ←/→ for each ~12 pt of movement). Drag
  on backspace deletes by word.
- With tablet mode on, it docks **full width at the bottom** of the screen.
- The key tables are data (`KeySpec` rows), like today's layouts.

This phase also moves **hit-testing out of each SwiftUI `Button`** into one hit-test layer
over the key grid (finger point → key). Phase 3 needs that.

---

## Phase 3: Invisible key resizing

**Idea:** keys look exactly the same, but the **touch area** of the letters most likely to
come next grows a little, and unlikely ones shrink a little. A tap that lands between `e` and
`r` after "th" goes to `e`.

### 3.1 Hit-testing (Swift)
- One `KeyHitTester` owns every key's visual rectangle and decides which key a touch hits.
  Keys become views that only draw. Their press state is driven by the hit tester.
- **Decision rule (Bayesian, like the iOS keyboard):** for a touch at `p`, pick the key with
  the highest
  `score(k) = −|p − centre(k)|² / (2σ²) + λ · log P(k | context)`
  - `σ` ≈ 0.4 × key width (touch noise)
  - `λ` is the strength setting
- **Safety rules, so it never feels wrong:**
  - **Dead-centre rule:** a touch inside the inner 55% of a key always hits that key,
    whatever the model says.
  - A key's effective area never shrinks below ~70% of its visual size or grows above
    ~135%.
  - Only letter keys take part. Space, backspace, return, modifiers and symbols keep their
    exact rectangles.
  - **Turned off automatically** while a modifier is held (shortcuts), in secure/password
    fields (`AXSecureTextField`), and in apps where the Phase 4 profile says so (Terminal by
    default).
- The press highlight and sound go to the **chosen** key, so what you see matches what was
  typed.

### 3.2 Language engine (Rust crate `fk-engine`)
- Next-character probabilities from a **character 6-gram model** combined with a
  **word-prefix trie**: if the current word is "keyb", `o` is very likely.
- **Languages: English and Kiswahili.** One model file per language, built at **build
  time** into a compact binary (target < 3 MB each). Licences must be confirmed before
  bundling. Candidates:
  - English: a public-domain or CC-BY word-frequency list.
  - Kiswahili: the Leipzig Corpora Collection Swahili corpus (CC BY), or Kiswahili
    Wikipedia (CC BY-SA, which has attribution and share-alike duties to check).
- **Mixing both languages:** people often switch between Kiswahili and English mid-sentence.
  So the engine does **not** use a global language switch. It blends the two models, weighted
  by which language the last few words look like (scored by each model's likelihood). A
  manual EN / SW / Auto setting overrides this.
- **Kiswahili specifics:**
  - Words are built from prefixes and suffixes (*ni-na-ku-penda*, *wa-li-ki-soma*), so a list
    of whole words misses many real forms. The **character n-gram** model handles this well:
    it predicts letter by letter inside prefix chains it has seen.
  - Letter statistics differ from English (`q` and `x` almost never appear; `c` almost only
    in `ch`; many words end in vowels). This is why the models must stay separate rather than
    trained on one mixed list.
  - Test text: held-out Kiswahili sentences in the Phase 3.4 harness, reported separately
    from English.
- **API** (C ABI via `cbindgen`, or UniFFI):
  - `fk_engine_load(path)`
  - `fk_next_char_probs(context_utf8, out[27])` (a–z plus "other"; blended across languages)
  - `fk_set_language(auto | en | sw)`
  - `fk_reset_context()`
  - Called once per keystroke. Target **< 50 µs**, no allocation in steady state.
- **Context:** the letters this app typed since the last focus change, click, arrow key or
  return. Phase 5 can add the text before the cursor read through Accessibility.
- **Privacy:** context lives in memory only; nothing is written to disk or sent anywhere.
- **Build:** `cargo build --release` for `aarch64-apple-darwin` and `x86_64-apple-darwin`,
  joined with `lipo` into a universal static library, built by an Xcode Run Script phase.
  Rust rules: no `unwrap` on input paths, `clippy -D warnings`, unit tests.
- Why Rust here: this engine is shared with suggestions (Phase 5), swipe typing later, and
  scanning prediction (Phase 6). It is the one genuinely compute-heavy part.
- `rust-anything` isn't used: this is new code, not a port, and its new-app mode only covers
  command-line tools. `rust-best-practices` applies instead.

### 3.3 Settings and debugging
- Setting: **Key resizing: Off / Light / Normal / Strong** (λ = 0, 0.5, 1, 1.6). Default
  **Normal on the Touch layout, Off on Desktop**, where people mostly use a mouse.
- Hidden debug overlay (⌥-click the About pane): draws each key's effective area live, for
  tuning.

### 3.4 Proving it helps
- An offline harness (`fk-engine` bench binary) replays held-out text as simulated taps:
  key centre plus Gaussian noise at several noise levels. It runs **English, Kiswahili and
  mixed** text separately and reports the **error rate with resizing off vs on** for each.
- Ship only if errors drop clearly at realistic noise **and** the dead-centre rule means
  zero errors on precise taps.
- Later, optional: learn **your personal tap offset** per key (people tap low or to one side),
  stored locally.

---

## Phase 4: Layout per app

- Watch `NSWorkspace.didActivateApplicationNotification` (already observed in
  `AccessibilityObserver`).
- **Profiles** in `~/Library/Application Support/FloatingKeyboard/profiles.json`: bundle ID →
  `{baseLayout, extraRow, keyResizing, autoShow}`.
- **Extra row** above the keyboard, built in for:
  - **Terminals** (Terminal, iTerm2, Ghostty, Warp): `Esc` `Tab` `Ctrl` (sticky) `↑` `↓` `←`
    `→` `|` `~` `/` `-`
  - **Code editors** (Xcode, VS Code, Cursor, Zed): `{ } [ ] ( ) < > ; : " = + _`
  - **Figma**: tool shortcuts (V Move, F Frame, R Rectangle, T Text, P Pen), `⌘D` duplicate,
    `⌘G` group, `⇧A` auto layout
- Switching animates the row in and out (≤ 150 ms). A **pin** button keeps the current layout
  regardless of app.
- Settings: an editor to add an app, pick keys for the row, and reorder by drag.
- Replaces the current "excluded apps" list (an excluded app becomes a profile with
  `autoShow: false`), with a one-time migration.

---

## Phase 5: On-device suggestions

- A **suggestion strip** of three candidates above the keys. Tapping one replaces the
  current partial word.
- **Reading the text** (Accessibility): on the focused element, read `kAXValueAttribute` and
  `kAXSelectedTextRangeAttribute`, then take up to 200 characters before the cursor.
  - Never in secure fields.
  - Fall back to this app's own typed buffer where AX returns nothing (many Electron and web
    apps).
- **Inserting:** send backspaces for the partial word, then the word as a Unicode string
  (`sendUnicodeCharacter` already exists). Setting `kAXSelectedTextAttribute` directly is
  more exact where supported.
- **Engine:**
  - Step 1 is the cheap baseline: `NSSpellChecker.completions(forPartialWordRange:…)`. It's
    free and local. **First check whether macOS ships Kiswahili completions.** If it doesn't,
    Kiswahili goes straight to step 2, and English can stay on step 1.
  - Step 2: word unigram/bigram ranking in `fk-engine` (the same data as Phase 3), plus an
    **opt-in personal dictionary** learned from accepted suggestions, stored locally, with a
    "Forget everything" button.
  - Move to step 2 only if step 1's quality or latency is measurably not good enough.
- Suggestions follow the same EN / SW / Auto blending as 3.2. Kiswahili candidates
  complete the whole word (for example *ninaku* → *ninakupenda*, *ninakuja*), drawn from
  the corpus forms.
- Nothing leaves the Mac. The plan includes no network code for this feature.

---

## Phase 6: Accessibility input

The built-in macOS Accessibility Keyboard already offers dwell and switch control. To be
worth choosing, this version bets on four things together:

1. **Prediction-first scanning:** the switch-scanning order starts with the suggestion strip
   and the likeliest next letters (from `fk-engine`), not row by row. Fewer switch presses
   per word, measured with the Phase 3 harness.
2. **Dwell typing** with a progress ring on the key, adjustable time (300–1500 ms), a
   "rest zone" where the pointer can sit without firing, and repeat-key protection.
3. Works with **per-app layouts**, the **large Touch layout**, and both English and
   Kiswahili prediction.
4. **Inputs:** any key, mouse button, or game controller button as the switch
   (GameController framework). Head pointer is left to macOS's built-in Head Pointer.

**Done when:** typing a test sentence needs fewer switch presses than the Accessibility
Keyboard needs for the same sentence.

---

## Risks and open questions

- **Moving hit-testing out of SwiftUI Buttons** (Phase 2) is the riskiest change. Context
  menu, long-press and popover behaviour must be rebuilt on the new layer. Each one is
  checked by hand on touchscreen and mouse.
- **Licence** of the word-frequency data for `fk-engine` must be confirmed before bundling.
- **Accessibility text reading** differs a lot by app. Phase 5 needs a per-app test list
  (Notes, Safari, Chrome, Slack, VS Code, Word).
- **Kiswahili data quality:** Wikipedia text is more formal than everyday typing. A second
  source of everyday Kiswahili (news, conversation) would make predictions feel natural.
- **Open question:** should resizing ever be on for the Desktop layout? (Default for now:
  off.)
