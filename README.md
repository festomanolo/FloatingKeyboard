# FloatingKeyboard

An on-screen keyboard for macOS and touchscreen Hackintosh. It opens when you tap a text field,
makes room for itself, and never takes focus from the app you are typing in.

**[Download](https://github.com/festomanolo/FloatingKeyboard/releases/latest/download/FloatingKeyboard.dmg)** ·
[Website](https://tech-x.co.tz/keyboard/) · macOS 15 or later, Apple silicon and Intel

![Tablet Mode](website/assets/screenshots/v3-share.jpg)

## Install

1. Open `FloatingKeyboard.dmg` and drag the app onto **Applications**. If you are updating, quit
   the old version first and choose **Replace**.
2. Open it. macOS blocks the first launch, because the app isn't registered with Apple. Click
   **Done**, then go to **System Settings → Privacy & Security**, scroll down and click
   **Open Anyway**.
3. The setup window takes you to the **Accessibility** switch. Turn on FloatingKeyboard there.
   macOS needs this before any app can type into another.

After an update, the switch can look on while the keyboard doesn't type. Click
**It's already on, but nothing happens** in the setup window and turn it on again.

## What it does

- **Tablet Mode**: large keys from edge to edge, like the Windows touch keyboard. The windows it
  would cover are fitted above it, and go back when it closes.
- **Opens by itself** when you tap a text field, in native apps, browsers and Spotlight. It steps
  aside while Mission Control is open.
- **Five layouts**: Tablet, Touch, Desktop, Compact and Numpad.
- **Suggestions in English and Kiswahili**, worked out on your Mac. Nothing you type is sent anywhere.
- **Seven themes** and **four switch sounds**.
- **Hands-free typing**: hold the pointer still over a key, or step through keys with one switch.
- Modifiers that latch, clipboard history, volume, brightness and opacity sliders, a layout per
  app, and 180° display rotation on displays that support it.

Turn Tablet Mode on in the setup window, or under the gear icon in the keyboard's toolbar.

## Build it

You need Xcode with the macOS 15 SDK or later, and Rust with the `x86_64-apple-darwin` and
`aarch64-apple-darwin` targets.

```bash
git clone https://github.com/festomanolo/FloatingKeyboard.git
cd FloatingKeyboard
open FloatingKeyboard.xcodeproj    # run it from Xcode
./create-dmg.sh                    # or build the installer: build/FloatingKeyboard.dmg
```

The app is Swift and SwiftUI. The language engine in `fk-engine` is Rust. `PLAN.md` explains the
design, and `docs/perf-baseline.md` has the measurements.

## Credits and licence

MIT, see `LICENSE`. Word data comes from English Wikinews (CC BY) and Kiswahili Wikipedia
(CC BY-SA), see `FloatingKeyboard/Models/LANGUAGE-DATA-NOTICE.txt`. Display rotation follows the
method of [fb-rotate](https://github.com/CdLbB/fb-rotate) by Eric Nitardy.
