// KeyLayouts.swift
// The keys themselves, as data: KeySpec and every layout table.

import CoreGraphics
import Foundation

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – KeySpec (data model for one key)
// ═══════════════════════════════════════════════════════════════════════════

struct KeySpec: Identifiable {
    enum Action {
        case character(CGKeyCode)   // normal printable key (respects shift)
        case fixed(CGKeyCode)       // fixed key: backspace, return, tab, esc …
        case shift                  // toggles shift modifier
        case capsLock               // toggles caps lock
        case modifier(ModifierKey, CGKeyCode) // modifier key with its ModifierKey enum!
        case emojiPicker            // opens system emoji picker
        case displayRotation        // toggles display 180° rotation
        case text(String)           // types this exact text, whatever the keyboard language
        case shortcut(CGKeyCode, Set<ModifierKey>)  // e.g. ⌘D
        case touchLayer(TouchLayer) // Touch layout: letters / symbols
        case hideKeyboard
        case gap                    // empty space that shapes a row
    }

    var isGap: Bool { if case .gap = action { return true }; return false }
    var isSpaceBar: Bool { if case .fixed(49) = action { return true }; return false }
    var isBackspace: Bool { if case .fixed(51) = action { return true }; return false }

    let id        : String
    let primary   : String          // label when un-shifted
    let secondary : String          // label when shifted (or Caps Lock on)
    let sfSymbol  : String?         // SF Symbols name to show instead of text
    let flex      : CGFloat         // relative key width (1.0 = one standard key)
    let action    : Action

    // ── Convenience: normal character key ───────────────────────────────────
    init(_ primary: String, _ secondary: String, keyCode: CGKeyCode, flex: CGFloat = 1) {
        self.id       = UUID().uuidString
        self.primary  = primary
        self.secondary = secondary
        self.sfSymbol = nil
        self.flex     = flex
        self.action   = .character(keyCode)
    }

    // ── Convenience: special/fixed key ──────────────────────────────────────
    init(id: String = UUID().uuidString, label: String, symbol: String? = nil, flex: CGFloat, action: Action) {
        self.id        = id
        self.primary   = label
        self.secondary = label
        self.sfSymbol  = symbol
        self.flex      = flex
        self.action    = action
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – QWERTY Key-layout tables
// ═══════════════════════════════════════════════════════════════════════════
// macOS virtual key codes (Carbon/HID, same since Mac OS X 10.0):
//   https://developer.apple.com/documentation/carbon/1klkb13_virtualkeys

let kRowF: [KeySpec] = [
    .init(label: "F1",  flex: 1, action: .fixed(122)), .init(label: "F2",  flex: 1, action: .fixed(120)),
    .init(label: "F3",  flex: 1, action: .fixed(99)),  .init(label: "F4",  flex: 1, action: .fixed(118)),
    .init(label: "F5",  flex: 1, action: .fixed(96)),  .init(label: "F6",  flex: 1, action: .fixed(97)),
    .init(label: "F7",  flex: 1, action: .fixed(98)),  .init(label: "F8",  flex: 1, action: .fixed(100)),
    .init(label: "F9",  flex: 1, action: .fixed(101)), .init(label: "F10", flex: 1, action: .fixed(109)),
    .init(label: "F11", flex: 1, action: .fixed(103)), .init(label: "F12", flex: 1, action: .fixed(111))
]

let kRow1: [KeySpec] = [
    .init("`", "~",  keyCode: 50),  .init("1", "!",  keyCode: 18),
    .init("2", "@",  keyCode: 19),  .init("3", "#",  keyCode: 20),
    .init("4", "$",  keyCode: 21),  .init("5", "%",  keyCode: 23),
    .init("6", "^",  keyCode: 22),  .init("7", "&",  keyCode: 26),
    .init("8", "*",  keyCode: 28),  .init("9", "(",  keyCode: 25),
    .init("0", ")",  keyCode: 29),  .init("-", "_",  keyCode: 27),
    .init("=", "+",  keyCode: 24),
    .init(label: "", symbol: "delete.backward.fill", flex: 1.7,
          action: .fixed(51)),
]

let kRow2: [KeySpec] = [
    .init(label: "tab", symbol: "arrow.right.to.line", flex: 1.5, action: .fixed(48)),
    .init("q","Q", keyCode: 12), .init("w","W", keyCode: 13),
    .init("e","E", keyCode: 14), .init("r","R", keyCode: 15),
    .init("t","T", keyCode: 17), .init("y","Y", keyCode: 16),
    .init("u","U", keyCode: 32), .init("i","I", keyCode: 34),
    .init("o","O", keyCode: 31), .init("p","P", keyCode: 35),
    .init("[", "{", keyCode: 33), .init("]", "}", keyCode: 30),
    .init("\\","|", keyCode: 42),
]

let kRow3: [KeySpec] = [
    .init(label: "caps", symbol: nil, flex: 1.8, action: .capsLock),
    .init("a","A", keyCode:  0), .init("s","S", keyCode:  1),
    .init("d","D", keyCode:  2), .init("f","F", keyCode:  3),
    .init("g","G", keyCode:  5), .init("h","H", keyCode:  4),
    .init("j","J", keyCode: 38), .init("k","K", keyCode: 40),
    .init("l","L", keyCode: 37), .init(";",":", keyCode: 41),
    .init("'","\"",keyCode: 39),
    .init(label: "", symbol: "return.left", flex: 2.1, action: .fixed(36)),
]

let kRow4: [KeySpec] = [
    .init(label: "", symbol: "shift.fill", flex: 2.3, action: .shift),
    .init("z","Z", keyCode:  6), .init("x","X", keyCode:  7),
    .init("c","C", keyCode:  8), .init("v","V", keyCode:  9),
    .init("b","B", keyCode: 11), .init("n","N", keyCode: 45),
    .init("m","M", keyCode: 46), .init(",","<", keyCode: 43),
    .init(".",">" ,keyCode: 47), .init("/","?", keyCode: 44),
    .init(label: "", symbol: "shift.fill", flex: 2.3, action: .shift),
]

let kRow5: [KeySpec] = [
    .init(label: "esc",   symbol: nil, flex: 1.2, action: .fixed(53)),
    .init(label: "ctrl",  symbol: nil, flex: 1.2, action: .modifier(.control, 59)),
    .init(label: "opt",   symbol: nil, flex: 1.2, action: .modifier(.option, 58)),
    .init(label: "⌘",     symbol: nil, flex: 1.3, action: .modifier(.command, 55)),
    .init(label: "space", symbol: nil, flex: 5.0, action: .fixed(49)),
    .init(label: "⌘",     symbol: nil, flex: 1.3, action: .modifier(.command, 55)),
    .init(label: "", symbol: "rotate.right", flex: 1.2, action: .displayRotation),
    .init(label: "", symbol: "face.smiling", flex: 1.2, action: .emojiPicker),
    .init(label: "", symbol: "arrow.left",  flex: 1.0, action: .fixed(123)),
    .init(label: "", symbol: "arrow.down",  flex: 1.0, action: .fixed(125)),
    .init(label: "", symbol: "arrow.up",    flex: 1.0, action: .fixed(126)),
    .init(label: "", symbol: "arrow.right", flex: 1.0, action: .fixed(124)),
]

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – Standard Desktop Numpad Rows (on the right of normal keys)
// ═══════════════════════════════════════════════════════════════════════════
// Key codes:
//   clear=71  equal=81  divide=75  multiply=67
//   7=89  8=91  9=92  minus=78
//   4=86  5=87  6=88  plus=69
//   1=83  2=84  3=85  enter=76
//   0=82  decimal=65

let kNumpadRowF: [KeySpec] = [
    .init(label: "clear", flex: 1.0, action: .fixed(71)),
    .init(label: "=",     flex: 1.0, action: .character(81)),
    .init(label: "/",     flex: 1.0, action: .character(75)),
    .init(label: "*",     flex: 1.0, action: .character(67))
]

let kNumpadRow1: [KeySpec] = [
    .init("7", "7", keyCode: 89, flex: 1.0),
    .init("8", "8", keyCode: 91, flex: 1.0),
    .init("9", "9", keyCode: 92, flex: 1.0),
    .init("-", "-", keyCode: 78, flex: 1.0)
]

let kNumpadRow2: [KeySpec] = [
    .init("4", "4", keyCode: 86, flex: 1.0),
    .init("5", "5", keyCode: 87, flex: 1.0),
    .init("6", "6", keyCode: 88, flex: 1.0),
    .init("+", "+", keyCode: 69, flex: 1.0)
]

let kNumpadRow3: [KeySpec] = [
    .init("1", "1", keyCode: 83, flex: 1.0),
    .init("2", "2", keyCode: 84, flex: 1.0),
    .init("3", "3", keyCode: 85, flex: 1.0),
    .init(label: "", symbol: "return.left", flex: 1.0, action: .fixed(76))
]

let kNumpadRow4: [KeySpec] = [
    .init("0", "0", keyCode: 82, flex: 2.05),
    .init(".", ".", keyCode: 65, flex: 1.0),
    .init(label: "", symbol: "return.left", flex: 1.0, action: .fixed(76))
]

let kNumpadRow5: [KeySpec] = [
    .init("00", "00", keyCode: 82, flex: 1.0),
    .init(",", ",", keyCode: 43, flex: 1.0),
    .init(label: "", symbol: "delete.backward.fill", flex: 1.0, action: .fixed(51)),
    .init(label: "=", flex: 1.0, action: .character(81))
]

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – Touch layout (large keys, four rows)
// ═══════════════════════════════════════════════════════════════════════════

enum TouchLayer { case letters, symbols, moreSymbols, function }

private func text(_ s: String, flex: CGFloat = 1) -> KeySpec {
    KeySpec(label: s, flex: flex, action: .text(s))
}

private func touchBottomRow(_ label: String, _ target: TouchLayer) -> [KeySpec] {
    [
        .init(label: label, flex: 1.5, action: .touchLayer(target)),
        .init(label: "ctrl", flex: 1, action: .modifier(.control, 59)),
        .init(label: "⌘", flex: 1, action: .modifier(.command, 55)),
        .init(label: "", symbol: "face.smiling", flex: 1, action: .emojiPicker),
        .init(label: "space", flex: 5, action: .fixed(49)),
        .init(label: "", symbol: "arrow.left", flex: 1, action: .fixed(123)),
        .init(label: "", symbol: "arrow.right", flex: 1, action: .fixed(124)),
    ]
}

private let touchBackspace = KeySpec(label: "", symbol: "delete.backward.fill", flex: 1.5, action: .fixed(51))
private let touchReturn = KeySpec(label: "", symbol: "return.left", flex: 2, action: .fixed(36))

let kTouchLetters: [[KeySpec]] = [
    kRow2.filter(\.isLetter) + [touchBackspace],
    [.init(label: "", flex: 0.5, action: .gap)] + kRow3.filter(\.isLetter) + [touchReturn],
    [.init(label: "", symbol: "shift.fill", flex: 1.5, action: .shift)] + kRow4.filter(\.isLetter)
        + [text(","), text("."), text("?")],
    touchBottomRow("&123", .symbols),
]

let kTouchSymbols: [[KeySpec]] = [
    // Digits stay real key presses, so ⌘1 and friends still work.
    [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25), ("0", 29)]
        .map { KeySpec($0.0, $0.0, keyCode: $0.1) } + [touchBackspace],
    [.init(label: "", flex: 0.5, action: .gap)] + ["@", "#", "$", "&", "*", "(", ")", "'", "\""].map { text($0) } + [touchReturn],
    [.init(label: "#+=", flex: 1.5, action: .touchLayer(.moreSymbols))]
        + ["%", "-", "+", "=", "/", ";", ":", ",", "!", "?"].map { text($0) },
    touchBottomRow("abc", .letters),
]

let kTouchMoreSymbols: [[KeySpec]] = [
    ["~", "`", "|", "•", "√", "π", "÷", "×", "°", "^"].map { text($0) } + [touchBackspace],
    [.init(label: "", flex: 0.5, action: .gap)] + ["£", "€", "¥", "{", "}", "[", "]", "\\", "_"].map { text($0) } + [touchReturn],
    [.init(label: "&123", flex: 1.5, action: .touchLayer(.symbols))]
        + ["<", ">", "©", "®", "™", "¿", "¡", "…", "–", "§"].map { text($0) },
    touchBottomRow("abc", .letters),
]

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – Tablet layout (the full Windows touch keyboard)
// ═══════════════════════════════════════════════════════════════════════════
// Five rows, each exactly 15.5 keys wide, so every row reaches both edges of the screen and
// ↑ sits right above ↓. ⌥ and ⌘ stand where Windows has its Windows and Alt keys.

private let tabletBackspace = KeySpec(label: "", symbol: "delete.left", flex: 1.5, action: .fixed(51))

private let tabletMiddle: [[KeySpec]] = [
    [.init(label: "Tab", flex: 1.5, action: .fixed(48))]
        + kRow2.filter(\.isCharacter)
        + [.init(label: "Del", flex: 1, action: .fixed(117))],
    [.init(label: "Caps", flex: 2, action: .capsLock)]
        + kRow3.filter(\.isCharacter)
        + [.init(label: "Enter", flex: 2.5, action: .fixed(36))],
    [.init(label: "Shift", flex: 2.5, action: .shift)]
        + kRow4.filter(\.isCharacter)
        + [.init(label: "", symbol: "chevron.up", flex: 1, action: .fixed(126)),
           .init(label: "Shift", flex: 2, action: .shift)],
]

private func tabletBottomRow(fnOpens target: TouchLayer) -> [KeySpec] {
    [
        .init(label: "Ctrl", flex: 1, action: .modifier(.control, 59)),
        .init(label: "Fn", flex: 1, action: .touchLayer(target)),
        .init(label: "⌥", flex: 1, action: .modifier(.option, 58)),
        .init(label: "⌘", flex: 1, action: .modifier(.command, 55)),
        .init(label: "", symbol: "face.smiling", flex: 1, action: .emojiPicker),
        .init(label: "", flex: 4.5, action: .fixed(49)),
        .init(label: "⌘", flex: 1, action: .modifier(.command, 55)),
        .init(label: "⌥", flex: 1, action: .modifier(.option, 58)),
        .init(label: "", symbol: "chevron.left", flex: 1, action: .fixed(123)),
        .init(label: "", symbol: "chevron.down", flex: 1, action: .fixed(125)),
        .init(label: "", symbol: "chevron.right", flex: 1, action: .fixed(124)),
        .init(label: "", symbol: "keyboard.chevron.compact.down", flex: 1, action: .hideKeyboard),
    ]
}

let kTabletLetters: [[KeySpec]] =
    [[.init(label: "Esc", flex: 1, action: .fixed(53))] + kRow1.filter(\.isCharacter) + [tabletBackspace]]
    + tabletMiddle + [tabletBottomRow(fnOpens: .function)]

/// Fn turns the number row into F1–F12, as on Windows.
let kTabletFunction: [[KeySpec]] =
    [[.init(label: "Esc", flex: 1, action: .fixed(53)), kRow1[0]] + kRowF + [tabletBackspace]]
    + tabletMiddle + [tabletBottomRow(fnOpens: .letters)]

extension KeySpec {
    var isOnTabletLayout: Bool {
        kTabletLetters.joined().contains { key in
            switch (action, key.action) {
            case (.fixed(let a), .fixed(let b)), (.character(let a), .character(let b)): return a == b
            case (.modifier(let a, _), .modifier(let b, _)): return a == b
            case (.text(let text), .character): return key.primary == text || key.secondary == text
            default: return false
            }
        }
    }

    var isCharacter: Bool { if case .character = action { return true }; return false }
    var isLetter: Bool {
        guard case .character = action, primary.count == 1, let c = primary.first else { return false }
        return c.isLetter
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – Grid for a layout
// ═══════════════════════════════════════════════════════════════════════════

extension KeyGrid {
    struct Request: Equatable {
        var layout: KeyboardLayout
        var size: CGSize
        var touchLayer: TouchLayer = .letters
        var isSplit = false
        var extraRow: [ExtraKey] = []
    }

    static let desktopRows = [kRowF, kRow1, kRow2, kRow3, kRow4, kRow5]
    static let numpadRows = [kNumpadRowF, kNumpadRow1, kNumpadRow2, kNumpadRow3, kNumpadRow4, kNumpadRow5]

    static func numpadWidth(for width: CGFloat) -> CGFloat { min(220, max(170, width * 0.20)) }

    init(_ request: Request) {
        var area = CGRect(origin: .zero, size: request.size).insetBy(dx: 0, dy: 2)
        var keys: [PlacedKey] = []

        // The Tablet layout already has Esc, Tab, the arrows and so on; only show what it lacks.
        let extra = request.extraRow.map(\.spec).filter { request.layout != .tablet || !$0.isOnTabletLayout }
        if !extra.isEmpty {
            let rowCount: CGFloat = request.layout == .touch ? 4 : (request.layout == .tablet ? 5 : 6)
            let height = max(20, (area.height - Self.spacing * rowCount) / (rowCount + 1))
            let strip = CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
            keys += Self.place(rows: [request.extraRow.map(\.spec)], in: strip)
            area.origin.y += height + Self.spacing
            area.size.height -= height + Self.spacing
        }

        switch request.layout {
        case .full:
            let numpad = Self.numpadWidth(for: area.width)
            let main = CGRect(x: area.minX, y: area.minY, width: area.width - numpad - 17, height: area.height)
            let side = CGRect(x: area.maxX - numpad, y: area.minY, width: numpad, height: area.height)
            keys += Self.place(rows: Self.desktopRows, in: main) + Self.place(rows: Self.numpadRows, in: side)
        case .compact:
            keys += Self.place(rows: Self.desktopRows, in: area)
        case .numpad:
            let width = min(340, area.width)
            keys += Self.place(rows: Self.numpadRows,
                               in: CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: area.height))
        case .touch:
            let rows: [[KeySpec]]
            switch request.touchLayer {
            case .letters, .function: rows = kTouchLetters
            case .symbols:     rows = kTouchSymbols
            case .moreSymbols: rows = kTouchMoreSymbols
            }
            keys += request.isSplit ? Self.placeSplit(rows: rows, in: area) : Self.place(rows: rows, in: area)
        case .tablet:
            // Half a gap at the sides: with `reach`, a tap on the very edge of the screen still counts.
            keys += Self.placeAligned(rows: request.touchLayer == .function ? kTabletFunction : kTabletLetters,
                                      in: area.insetBy(dx: Self.spacing / 2, dy: 0))
        }
        self.init(keys: keys, reach: request.layout.isTouchFirst ? Self.spacing / 2 : 0)
    }
}
