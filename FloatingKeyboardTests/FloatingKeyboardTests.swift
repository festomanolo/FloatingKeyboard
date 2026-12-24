// FloatingKeyboardTests.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// Unit tests for core components: KeyEventSender, KeyboardViewModel

import AppKit
import SwiftUI
import Testing
@testable import FloatingKeyboard

// Tests never type into the frontmost app and never touch the user's settings:
// events go to a recorder, and defaults/profiles are throwaway.

@MainActor
final class Recorder {
    struct Press: Equatable { var code: Int64; var flags: UInt64; var text: String }
    private(set) var presses: [Press] = []
    lazy var sender = KeyEventSender { [self] event in
        // macOS turns key code 57 into a flagsChanged event.
        if event.type == .flagsChanged, event.getIntegerValueField(.keyboardEventKeycode) == 57 { capsLockEvents += 1 }
        guard event.type == .keyDown else { return }
        var length = 0
        var units = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &units)
        presses.append(Press(code: event.getIntegerValueField(.keyboardEventKeycode),
                             flags: event.flags.rawValue & (CGEventFlags.maskShift.rawValue | CGEventFlags.maskControl.rawValue
                                | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskCommand.rawValue),
                             text: String(utf16CodeUnits: units, count: length)))
    }
    private var capsLockEvents = 0
    var capsLockPresses: Int { capsLockEvents / 2 }   // down + up
    var codes: [Int64] { presses.map(\.code) }
}

/// Settings that never reach the disk.
final class MemoryDefaults: UserDefaults {
    nonisolated(unsafe) private var values: [String: Any] = [:]
    nonisolated override func object(forKey key: String) -> Any? { values[key] }
    nonisolated override func set(_ value: Any?, forKey key: String) { values[key] = value }
    nonisolated override func set(_ value: Bool, forKey key: String) { values[key] = value }
    nonisolated override func set(_ value: Double, forKey key: String) { values[key] = value }
    nonisolated override func removeObject(forKey key: String) { values[key] = nil }
    nonisolated override func string(forKey key: String) -> String? { values[key] as? String }
    nonisolated override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    nonisolated override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    nonisolated override func data(forKey key: String) -> Data? { values[key] as? Data }
    nonisolated override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    nonisolated override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
}

@MainActor
struct Fixture {
    let recorder = Recorder()
    let defaults: UserDefaults
    let profileURL = URL.temporaryDirectory.appending(path: "fk-tests-\(UUID().uuidString)/profiles.json")
    let vm: KeyboardViewModel

    init(prepare: (UserDefaults) -> Void = { _ in }) {
        defaults = MemoryDefaults()
        prepare(defaults)
        vm = KeyboardViewModel(defaults: defaults, keySender: recorder.sender, profiles: ProfileStore(url: profileURL))
        vm.isCapsLockActive = false
    }

    /// Lays out `layout` at a realistic size and returns the key with this label.
    func key(_ label: String, in layout: KeyboardLayout, layer: TouchLayer = .letters) -> PlacedKey {
        vm.selectLayout(layout)
        vm.touchLayer = layer
        vm.surface.grid = KeyGrid(.init(layout: layout, size: CGSize(width: 1100, height: 270), touchLayer: layer))
        return vm.surface.grid.keys.first { $0.spec.primary == label }!
    }

    func tap(_ key: PlacedKey) {
        vm.surface.pressBegan(at: key.center)
        vm.surface.pressEnded()
    }
}

// MARK: - KeyboardViewModel Tests

@Suite("KeyboardViewModel Tests")
struct KeyboardViewModelTests {
    
    @Test("Initial state is correct")
    @MainActor
    func initialState() {
        let fixture = Fixture()
        let vm = fixture.vm
        #expect(vm.layout == .full)
        #expect(vm.heldModifiers.isEmpty)
        #expect(vm.isUpperCase == false)
    }
    
    @Test("Modifiers: tap arms, quick second tap locks, third releases", arguments: ModifierKey.allCases)
    @MainActor
    func modifierCycle(modifier: ModifierKey) {
        let vm = Fixture().vm
        vm.toggleModifier(modifier)
        #expect(vm.isModifierActive(modifier) && !vm.isModifierLocked(modifier))
        vm.toggleModifier(modifier)
        #expect(vm.isModifierActive(modifier) && vm.isModifierLocked(modifier))
        vm.pressCharacter(keyCode: 0)
        #expect(vm.isModifierActive(modifier))      // a lock survives typing
        vm.toggleModifier(modifier)
        #expect(!vm.isModifierActive(modifier) && !vm.isModifierLocked(modifier))
    }
    
    @Test("Caps lock key sends key code 57")
    @MainActor
    func capsLockToggle() {
        let fixture = Fixture()
        fixture.vm.toggleCapsLock()
        #expect(fixture.recorder.capsLockPresses == 1)
    }
    
    @Test("Auto-release shift after character press")
    @MainActor
    func autoReleaseShift() {
        let fixture = Fixture()
        let vm = fixture.vm
        vm.toggleModifier(.shift)
        #expect(vm.heldModifiers.contains(.shift))
        
        // Pressing a character key should auto-release shift (when caps lock off)
        vm.pressCharacter(keyCode: 0) // 'a'
        #expect(!vm.heldModifiers.contains(.shift))
    }
    
    @Test("Layout change persists to UserDefaults")
    @MainActor
    func layoutPersistence() {
        let fixture = Fixture()
        let vm = fixture.vm
        vm.layout = .numpad
        #expect(fixture.defaults.string(forKey: UserDefaults.Keys.layout) == "Numpad")
        
        vm.layout = .full
        #expect(fixture.defaults.string(forKey: UserDefaults.Keys.layout) == "Desktop")
    }
    
    @Test("Theme change persists to UserDefaults")
    @MainActor
    func themePersistence() {
        let fixture = Fixture()
        let vm = fixture.vm
        for theme in KeyboardTheme.allCases {
            vm.theme = theme
            #expect(fixture.defaults.string(forKey: UserDefaults.Keys.theme) == theme.rawValue)
        }
    }
    
    @Test("Sound toggle persists to UserDefaults")
    @MainActor
    func soundTogglePersistence() {
        let fixture = Fixture()
        let vm = fixture.vm
        vm.soundEnabled = false
        #expect(fixture.defaults.bool(forKey: UserDefaults.Keys.soundEnabled) == false)
        
        vm.soundEnabled = true
        #expect(fixture.defaults.bool(forKey: UserDefaults.Keys.soundEnabled) == true)
    }
    
    @Test("isUpperCase reflects shift OR capsLock")
    @MainActor
    func isUpperCaseDerivation() {
        let fixture = Fixture()
        let vm = fixture.vm
        
        // Neither
        #expect(vm.isUpperCase == false)
        
        // Shift only
        vm.toggleModifier(.shift)
        #expect(vm.isUpperCase == true)
        vm.toggleModifier(.shift)
        
        // Caps only
        vm.isCapsLockActive = true
        #expect(vm.isUpperCase == true)
    }
}

// MARK: - Key Code Mapping Tests

@Suite("Key Code Mapping Tests")
struct KeyCodeMappingTests {
    
    @Test("ModifierKey cgEventFlag mapping is correct")
    func modifierFlagMapping() {
        #expect(ModifierKey.shift.cgEventFlag == .maskShift)
        #expect(ModifierKey.control.cgEventFlag == .maskControl)
        #expect(ModifierKey.option.cgEventFlag == .maskAlternate)
        #expect(ModifierKey.command.cgEventFlag == .maskCommand)
    }
    
    @Test("All keyboard layouts are identifiable")
    func layoutIdentifiable() {
        for layout in KeyboardLayout.allCases {
            #expect(!layout.id.isEmpty)
            #expect(!layout.rawValue.isEmpty)
        }
    }
    
    @Test("All themes have valid properties")
    func themeProperties() {
        for theme in KeyboardTheme.allCases {
            #expect(!theme.id.isEmpty)
            // keyForeground should always return a color (non-optional)
            _ = theme.keyForeground
            // keyBackground is optional but should be defined for all themes
            _ = theme.keyBackground
        }
    }
}

// MARK: - Excluded Apps Tests

@Suite("Excluded Apps Tests")
struct ExcludedAppsTests {
    
    @Test("Add and remove excluded app")
    @MainActor
    func addRemoveExcludedApp() {
        let fixture = Fixture()
        let vm = fixture.vm
        let testBundleId = "com.test.excluded.app"
        
        vm.addExcludedApp(testBundleId)
        #expect(vm.excludedApps.contains(testBundleId))
        
        vm.removeExcludedApp(testBundleId)
        #expect(!vm.excludedApps.contains(testBundleId))
    }
}

// MARK: - Key grid

@Suite("Key grid")
struct KeyGridTests {
    static let sizes = [CGSize(width: 740, height: 190), CGSize(width: 1100, height: 270), CGSize(width: 1920, height: 300)]

    @Test("Every key answers at its own centre, stays inside, and overlaps nothing",
          arguments: KeyboardLayout.allCases, sizes)
    @MainActor
    func geometry(layout: KeyboardLayout, size: CGSize) {
        for layer in [TouchLayer.letters, .symbols, .moreSymbols] {
            for split in [false, true] {
                for row in [[], BuiltInProfiles.terminalRow] {
                    let grid = KeyGrid(.init(layout: layout, size: size, touchLayer: layer, isSplit: split, extraRow: row))
                    let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5)
                    #expect(Set(grid.keys.map(\.id)).count == grid.keys.count)
                    for (i, key) in grid.keys.enumerated() {
                        #expect(grid.key(at: key.center)?.id == key.id)
                        #expect(bounds.contains(key.rect), "\(key.spec.primary) leaves the keyboard")
                        for other in grid.keys[(i + 1)...] {
                            let overlap = key.rect.intersection(other.rect)
                            #expect(overlap.isNull || overlap.width < 0.01 || overlap.height < 0.01)
                        }
                    }
                }
            }
        }
    }

    @Test("Touch letters: all 26, larger keys, and no dead gaps")
    func touch() {
        let size = CGSize(width: 1100, height: 270)
        let grid = KeyGrid(.init(layout: .touch, size: size))
        let desktop = KeyGrid(.init(layout: .full, size: size))
        #expect(Set(grid.keys.filter(\.spec.isLetter).map(\.spec.primary)).count == 26)
        #expect(grid.keys[0].rect.height >= desktop.keys[0].rect.height * 1.5)
        let q = grid.keys[0].rect
        #expect(grid.key(at: CGPoint(x: q.maxX + 2, y: q.midY)) != nil)
        #expect(desktop.key(at: CGPoint(x: desktop.keys[0].rect.maxX + 2.5, y: desktop.keys[0].rect.midY)) == nil)
    }

    @Test("Split gives both thumbs a space bar and keeps every letter")
    func split() {
        let grid = KeyGrid(.init(layout: .touch, size: CGSize(width: 1400, height: 270), isSplit: true))
        #expect(grid.keys.filter(\.spec.isSpaceBar).count == 2)
        #expect(grid.keys.filter(\.spec.isLetter).count == 26)
        #expect(!grid.keys.contains { $0.rect.minX < 700 && $0.rect.maxX > 700 })
    }
}

// MARK: - Pressing keys

@Suite("Key presses")
@MainActor
struct KeyPressTests {
    @Test("A tap types on release; sliding off cancels")
    func tap() {
        let f = Fixture()
        let key = f.key("a", in: .compact)
        f.vm.surface.pressBegan(at: key.center)
        #expect(f.recorder.presses.isEmpty)
        #expect(f.vm.surface.cell(for: key.id).isPressed)
        f.vm.surface.pressEnded()
        #expect(f.recorder.codes == [0])
        #expect(!f.vm.surface.cell(for: key.id).isPressed)

        f.vm.surface.pressBegan(at: key.center)
        f.vm.surface.pressMoved(to: CGPoint(x: key.rect.maxX + 60, y: key.rect.midY))
        f.vm.surface.pressEnded()
        #expect(f.recorder.codes == [0])
    }

    @Test("⌘ is sticky for one key")
    func sticky() {
        let f = Fixture()
        f.tap(f.key("⌘", in: .compact))
        let c = f.key("c", in: .compact)
        f.tap(c); f.tap(c)
        #expect(f.recorder.presses.filter { $0.code == 8 }.map(\.flags) == [CGEventFlags.maskCommand.rawValue, 0])
    }

    @Test("A disabled key does nothing")
    func disabled() {
        let f = Fixture()
        let key = f.key("a", in: .compact)
        f.vm.surface.cell(for: key.id).isDisabled = true
        f.tap(key)
        #expect(f.recorder.presses.isEmpty)
    }

    @Test("Touch: dragging the space bar moves the cursor and types no space")
    func spaceDrag() {
        let f = Fixture()
        let space = f.key("space", in: .touch)
        f.vm.surface.pressBegan(at: space.center)
        f.vm.surface.pressMoved(to: CGPoint(x: space.center.x + 37, y: space.center.y))
        f.vm.surface.pressMoved(to: CGPoint(x: space.center.x + 23, y: space.center.y))
        f.vm.surface.pressEnded()
        #expect(f.recorder.codes == [124, 124, 124, 123])
        f.tap(space)
        #expect(f.recorder.codes.last == 49)
    }

    @Test("Touch: dragging backspace left deletes by word")
    func deleteDrag() {
        let f = Fixture()
        _ = f.key("q", in: .touch)
        let key = f.vm.surface.grid.keys.first(where: \.spec.isBackspace)!
        f.vm.surface.pressBegan(at: key.center)
        f.vm.surface.pressMoved(to: CGPoint(x: key.center.x - 80, y: key.center.y))
        f.vm.surface.pressEnded()
        #expect(f.recorder.presses.map(\.code) == [51, 51])
        #expect(f.recorder.presses.allSatisfy { $0.flags == CGEventFlags.maskAlternate.rawValue })
    }

    @Test("Touch: symbol page types the exact symbol")
    func symbols() {
        let f = Fixture()
        f.tap(f.key("&123", in: .touch))
        #expect(f.vm.touchLayer == .symbols)
        f.tap(f.key("@", in: .touch, layer: .symbols))
        #expect(f.recorder.presses.last?.text == "@")
    }

    @Test("Long press opens accents instead of typing")
    func longPress() async throws {
        let f = Fixture()
        let key = f.key("e", in: .touch)
        f.vm.surface.pressBegan(at: key.center)
        try await Task.sleep(for: .milliseconds(700))
        f.vm.surface.pressEnded()
        #expect(f.vm.surface.cell(for: key.id).isShowingAlternates)
        #expect(f.recorder.presses.isEmpty)
    }
}

// MARK: - Ripple

@Suite("Ripple")
struct RippleTests {
    let origin = CGPoint(x: 500, y: 100)
    let keySize: CGFloat = 50

    func field(_ tuning: RippleTuning = .tap) -> RippleField {
        var field = RippleField()
        field.add(Ripple(origin: origin, start: 0, keySize: keySize, tuning: tuning))
        return field
    }

    func peak(_ field: RippleField, at distance: CGFloat) -> CGFloat {
        stride(from: 0, to: 0.6, by: 1.0 / 120).map {
            abs(field.offset(at: CGPoint(x: origin.x + distance, y: origin.y), now: $0).lift)
        }.max()!
    }

    @Test("Neighbours move, keys beyond two widths never do")
    func local() {
        #expect(peak(field(), at: 52) > 1)
        #expect(peak(field(), at: 52) > peak(field(), at: 90))
        #expect(peak(field(), at: 101) == 0)
        #expect(peak(field(), at: 400) == 0)
    }

    @Test("It ends, and moves smoothly from frame to frame")
    func settles() {
        var f = field()
        var last: CGFloat = 0
        for t in stride(from: 0, to: 0.6, by: 1.0 / 120) {
            let lift = f.offset(at: CGPoint(x: origin.x + 55, y: origin.y), now: t).lift
            #expect(abs(lift - last) < 1.2)
            last = lift
        }
        #expect(last == 0)
        f.removeFinished(now: 0.45)
        #expect(f.isEmpty)
    }

    @Test("Overlapping taps are capped in number and strength")
    func overlap() {
        var f = RippleField()
        for _ in 0..<20 { f.add(Ripple(origin: origin, start: 0, keySize: keySize, tuning: .tap)) }
        #expect(f.ripples.count == RippleField.maxRipples)
        #expect(peak(f, at: 52) <= RippleTuning.tap.lift)
    }

    @Test("Typing on Manolo leaves distant keys untouched")
    @MainActor
    func controller() {
        let f = Fixture()
        f.vm.theme = .manolo
        f.vm.reduceMotion = false
        let g = f.key("g", in: .compact)
        f.vm.surface.pressBegan(at: g.center)
        let start = CACurrentMediaTime()
        var moved = Set<String>()
        for frame in 0..<40 {
            f.vm.surface.tick(now: start + Double(frame) / 60)
            for key in f.vm.surface.grid.keys where f.vm.surface.cell(for: key.id).ripple != .rest { moved.insert(key.spec.primary) }
        }
        #expect(moved.isSuperset(of: ["f", "h"]))
        #expect(!moved.contains("g") && !moved.contains("a") && !moved.contains("l") && !moved.contains("esc"))
        #expect(f.vm.surface.rings.isEmpty)
        #expect(f.vm.surface.grid.keys.allSatisfy { f.vm.surface.cell(for: $0.id).ripple == .rest })
    }
}

// MARK: - App profiles

@Suite("App profiles")
@MainActor
struct ProfileTests {
    @Test("Terminal gets its row, other apps get none, pinning holds it")
    func switching() {
        let vm = Fixture().vm
        vm.frontmostAppChanged(to: "com.apple.Terminal")
        #expect(vm.extraRow == BuiltInProfiles.terminalRow)
        vm.isLayoutPinned = true
        vm.frontmostAppChanged(to: "com.apple.Notes")
        #expect(vm.extraRow == BuiltInProfiles.terminalRow)
        vm.isLayoutPinned = false
        #expect(vm.extraRow.isEmpty)
    }

    @Test("A profile's layout applies until the user picks another")
    func baseLayout() {
        let vm = Fixture().vm
        vm.layout = .full
        vm.profiles.update(AppProfile(bundleID: "app.a", baseLayout: .touch))
        vm.frontmostAppChanged(to: "app.a")
        #expect(vm.activeLayout == .touch)
        vm.selectLayout(.numpad)
        #expect(vm.activeLayout == .numpad)
        vm.frontmostAppChanged(to: "app.b")
        vm.frontmostAppChanged(to: "app.a")
        #expect(vm.activeLayout == .touch)
    }

    @Test("Old excluded apps are migrated once and survive a relaunch")
    func migration() {
        let f = Fixture { $0.set(["com.old.app", "com.apple.Terminal"], forKey: "excludedApps") }
        #expect(f.vm.excludedApps == ["com.old.app", "com.apple.Terminal"])
        #expect(f.defaults.object(forKey: "excludedApps") == nil)
        let reloaded = ProfileStore(url: f.profileURL)
        #expect(reloaded.excludedBundleIDs == ["com.old.app", "com.apple.Terminal"])
        #expect(reloaded["com.apple.Terminal"]?.extraRow == BuiltInProfiles.terminalRow)
    }

    @Test("An unreadable profiles file is kept, not overwritten")
    func corrupt() throws {
        let folder = URL.temporaryDirectory.appending(path: "fk-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "profiles.json")
        try Data("{oops".utf8).write(to: url)
        #expect(!ProfileStore(url: url).profiles.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("unreadable") })
    }

    @Test("Extra-row labels are unique, so keys and drags are unambiguous")
    func labels() {
        for profile in BuiltInProfiles.all { #expect(Set(profile.extraRow.map(\.id)).count == profile.extraRow.count) }
        #expect(Set(BuiltInProfiles.palette.map(\.id)).count == BuiltInProfiles.palette.count)
    }
}

// MARK: - Sound

@Suite("Sound")
@MainActor
struct SoundTests {
    @Test("Every sound in the bundle decodes")
    func decode() { #expect(MechanicalSoundEngine.shared.loadedSoundCount == MechanicalSoundEngine.expectedSoundCount) }
}

// MARK: - Typing help (real models from the app bundle)

@Suite("Typing help")
@MainActor
struct TypingTests {
    func type(_ word: String, _ f: Fixture) {
        for c in word { f.tap(f.key(c == " " ? "space" : String(c), in: .touch)) }
    }

    @Test("English and Kiswahili words complete, without a language switch")
    func suggestions() {
        let f = Fixture()
        type("the govern", f)
        #expect(f.vm.visibleSuggestions.contains("government"))
        f.vm.typing.reset()
        type("watu wa tanz", f)
        #expect(f.vm.visibleSuggestions.contains("tanzania"))
    }

    @Test("Accepting types only the missing letters and a space, in the user's case")
    func accept() {
        let f = Fixture()
        f.vm.selectLayout(.touch)
        f.vm.typing.typed("Govern")
        #expect(f.vm.visibleSuggestions.contains("Government"))
        f.vm.acceptSuggestion("Government")
        #expect(f.recorder.presses.last?.text == "ment ")
        #expect(f.vm.typing.text == "Government ")
        #expect(TypingContext.matchCase("government", to: "GOV") == "GOVERNMENT")
    }

    @Test("Words are saved only when learning is on, and can be forgotten")
    func learning() {
        let f = Fixture()
        f.vm.typing.accepted("manolo")
        #expect(f.vm.typing.learnedWords.isEmpty)
        f.vm.typing.learnsWords = true
        f.vm.typing.accepted("manolo")
        #expect(f.vm.typing.learnedWords == ["manolo": 1])
        f.vm.typing.forgetEverything()
        #expect(f.vm.typing.learnedWords.isEmpty)
    }

    @Test("A tap on the edge of r after 'th' means e; a centred tap is always r")
    func resizing() {
        let f = Fixture()
        let r = f.key("r", in: .touch)
        f.vm.typing.typed("th")
        let edge = CGPoint(x: r.rect.minX + 1, y: r.rect.midY)
        #expect(f.vm.surface.intendedKey(at: edge)?.spec.primary == "e")
        #expect(f.vm.surface.intendedKey(at: r.center)?.spec.primary == "r")

        f.vm.surface.pressBegan(at: edge)
        f.vm.surface.pressEnded()
        #expect(f.recorder.codes == [14])
        #expect(f.vm.typing.text == "the")
    }

    @Test("Resizing is off for shortcuts, terminals, and other layouts")
    func resizingOff() {
        let f = Fixture()
        _ = f.key("r", in: .touch)
        #expect(f.vm.resizingStrength > 0)
        f.vm.toggleModifier(.command)
        #expect(f.vm.resizingStrength == 0)
        f.vm.releaseTransientModifiers()
        f.vm.frontmostAppChanged(to: "com.apple.Terminal")
        f.vm.selectLayout(.touch)
        #expect(f.vm.resizingStrength == 0)
        f.vm.frontmostAppChanged(to: "com.apple.Notes")
        f.vm.selectLayout(.full)
        #expect(f.vm.resizingStrength == 0)
    }

    @Test("The context follows deletes, symbols, shortcuts and arrows")
    func context() {
        let f = Fixture()
        type("abc", f)
        f.tap(f.vm.surface.grid.keys.first(where: \.spec.isBackspace)!)
        #expect(f.vm.typing.text == "ab")
        f.tap(f.key("?", in: .touch))
        #expect(f.vm.typing.text == "ab?")
        f.tap(f.key("⌘", in: .touch))
        f.tap(f.key("a", in: .touch))
        #expect(f.vm.typing.text.isEmpty)
    }
}

// MARK: - Hands-free input

@Suite("Hands-free input")
@MainActor
struct AccessTests {
    @Test("Dwell types once, does not repeat, and rests between keys")
    func dwell() async throws {
        let f = Fixture()
        f.vm.access.mode = .dwell
        f.vm.access.dwellTime = 0.3
        let key = f.key("a", in: .touch)
        f.vm.surface.pointerMoved(to: key.center)
        try await Task.sleep(for: .milliseconds(150))
        #expect(f.recorder.presses.isEmpty)
        try await Task.sleep(for: .milliseconds(1000))
        f.vm.surface.pointerMoved(to: CGPoint(x: key.center.x + 3, y: key.center.y))
        try await Task.sleep(for: .milliseconds(500))
        #expect(f.recorder.codes == [0])
        f.vm.surface.pointerMoved(to: nil)
        try await Task.sleep(for: .milliseconds(500))
        #expect(f.recorder.codes == [0])
    }

    @Test("Scanner: pick a group, then an item")
    func scanner() {
        let scanner = Scanner()
        var chosen: [ScanItem] = []
        scanner.makeGroups = { [[.suggestion("a"), .suggestion("b")], [.key("x"), .key("y")]] }
        scanner.choose = { chosen.append($0) }
        scanner.start(interval: 1000)
        scanner.advance()
        #expect(scanner.highlighted == [.key("x"), .key("y")])
        scanner.select()
        scanner.advance()
        scanner.select()
        #expect(chosen == [.key("y")])
        #expect(scanner.highlighted.count == 2)          // back at the first group
        scanner.select()
        for _ in 0..<4 { scanner.advance() }             // twice round: leaves the group
        #expect(scanner.highlighted.count == 2)
        scanner.stop()
        scanner.select()
        #expect(chosen.count == 1)
    }

    @Test("Prediction-first scanning needs fewer steps and presses than row by row")
    func scanCost() {
        let engine = LanguageEngine()
        let keys = KeyGrid(.init(layout: .touch, size: CGSize(width: 1100, height: 270))).keys
        func id(_ c: Character) -> ScanItem {
            .key(keys.first { c == " " ? $0.spec.isSpaceBar : $0.spec.primary == String(c) }!.id)
        }
        for sentence in ["the government said that the people will vote in the next election",
                         "watu wengi wanaishi katika mji huu na wanafanya kazi ya kilimo"] {
            var smart = 0, plain = 0, smartPresses = 0, plainPresses = 0
            var typed = ""
            for word in sentence.split(separator: " ") {
                var done = 0
                while done <= word.count {                 // letters, then the space
                    let suggestions = engine.complete(typed)
                    let groups = ScanPlan.groups(suggestions: suggestions, letters: engine.nextLetters(after: typed), keys: keys)
                    smartPresses += 2
                    if suggestions.contains(String(word)) {
                        smart += ScanPlan.cost(of: .suggestion(String(word)), in: groups)!
                        typed += word.dropFirst(done) + " "
                        break
                    }
                    let next: Character = done < word.count ? Array(word)[done] : " "
                    smart += ScanPlan.cost(of: id(next), in: groups)!
                    typed.append(next)
                    done += 1
                }
                let rows = ScanPlan.groups(suggestions: [], letters: nil, keys: keys)
                for c in word + " " { plain += ScanPlan.cost(of: id(c), in: rows)!; plainPresses += 2 }
            }
            print("SCAN steps \(smart) vs \(plain), presses \(smartPresses) vs \(plainPresses): \(sentence)")
            #expect(Double(smart) < Double(plain) * 0.7)
            #expect(smartPresses < plainPresses)
        }
    }
}

// MARK: - Through the real window

@Suite("Window")
@MainActor
struct WindowTests {
    @Test("Mouse events reach the right key in every layout; the toolbar still works", arguments: KeyboardLayout.allCases)
    func clicks(layout: KeyboardLayout) async throws {
        let f = Fixture()
        f.vm.selectLayout(layout)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 345), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: KeyboardContainerView(viewModel: f.vm))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()

        let keys = f.vm.surface.grid.keys
        #expect(keys.count > 15)
        func windowPoint(_ p: CGPoint) -> NSPoint {
            NSPoint(x: f.vm.surface.originInWindow.x + p.x, y: 345 - (f.vm.surface.originInWindow.y + p.y))
        }
        for key in keys {
            #expect(host.hitTest(windowPoint(key.center)) is KeyInputView, "\(key.spec.primary) can't be clicked")
        }
        #expect(!(host.hitTest(NSPoint(x: 60, y: 345 - 24)) is KeyInputView))

        let digit = try #require(keys.first { $0.spec.primary == (layout == .touch ? "g" : "5") })
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: windowPoint(digit.center), modifierFlags: [], timestamp: 0,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let target = try #require(host.hitTest(event.locationInWindow))
            type == .leftMouseDown ? target.mouseDown(with: event) : target.mouseUp(with: event)
        }
        #expect(f.recorder.presses.count == 1)
        window.close()
    }
}

// MARK: - Tablet Mode

@Suite("Tablet Mode")
@MainActor
struct TabletTests {
    // A 1920 × 1080 screen with a 30 pt menu bar and the keyboard at 48%.
    let area = CGRect(x: 0, y: 30, width: 1920, height: 532)

    @Test("Large keys by default, and the floating layout is left alone")
    func layout() {
        let vm = Fixture().vm
        vm.layout = .full
        vm.isTabletModeEnabled = true
        #expect(vm.activeLayout == .tablet)
        vm.selectLayout(.compact)
        #expect(vm.activeLayout == .compact)
        vm.isTabletModeEnabled = false
        #expect(vm.activeLayout == .full)
    }

    @Test("On a 1080p screen the keyboard takes 48% and keys are about 100 pt tall")
    func size() async throws {
        let height = (1080 * TabletGeometry.heightShare(.docked)).rounded()
        let f = Fixture()
        f.vm.theme = .dark
        f.vm.isTabletModeEnabled = true
        let host = NSHostingView(rootView: KeyboardContainerView(viewModel: f.vm))
        host.frame = NSRect(x: 0, y: 0, width: 1920, height: height)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        #expect(height == 518)
        #expect(f.vm.surface.grid.keys.allSatisfy { $0.rect.height > 70 })
    }

    @Test("Every row of the Windows layout reaches both edges, on one grid")
    func windowsLayout() throws {
        for layer in [TouchLayer.letters, .function] {
            let grid = KeyGrid(.init(layout: .tablet, size: CGSize(width: 1920, height: 400), touchLayer: layer))
            let rows = Dictionary(grouping: grid.keys, by: \.rect.minY)
            #expect(rows.count == 5)
            for row in rows.values {
                #expect(abs(row.map(\.rect.minX).min()! - 2.5) < 0.01)
                #expect(abs(row.map(\.rect.maxX).max()! - 1917.5) < 0.01)
            }
            // A tap on the very edge of the screen still presses the outer key.
            for y in rows.keys { #expect(grid.key(at: CGPoint(x: 0, y: y + 20)) != nil && grid.key(at: CGPoint(x: 1919.5, y: y + 20)) != nil) }
            func arrow(_ code: CGKeyCode) throws -> CGRect {
                try #require(grid.keys.first { if case .fixed(code) = $0.spec.action { return true }; return false }).rect
            }
            #expect(try abs(arrow(126).midX - arrow(125).midX) < 0.01)
        }
    }

    @Test("The real window fills the bottom of the screen, and stays that way", arguments: ["com.apple.Terminal", "com.google.Chrome"])
    func realWindow(app: String) async throws {
        let panel = KeyboardPanel()
        let vm = panel.viewModel
        let before = (vm.isTabletModeEnabled, vm.isAutoShowEnabled)
        defer {
            panel.orderOut(nil)
            (vm.isTabletModeEnabled, vm.isAutoShowEnabled) = before
        }
        vm.isTabletModeEnabled = true
        vm.frontmostAppChanged(to: app)
        let screen = try #require(NSScreen.main).frame
        let expected = NSRect(x: screen.minX, y: screen.minY, width: screen.width,
                              height: (screen.height * TabletGeometry.heightShare(vm.activeSizePreset)).rounded())
        for round in 1...2 {
            panel.present()
            for _ in 0..<8 {        // later layout passes must not resize it either
                try await Task.sleep(for: .milliseconds(150))
                panel.contentView?.needsLayout = true
            }
            #expect(panel.frame == expected, "round \(round)")
            #expect(!(panel.contentView is NSHostingView<KeyboardContainerView>), "SwiftUI must not control the window's size")
            let keys = vm.surface.grid.keys
            #expect(Set(keys.map(\.rect.minY)).count == 5, "Terminal's extra row repeats keys that are already there")
            #expect(keys.allSatisfy { $0.rect.height > 50 }, "round \(round): \(keys.map(\.rect.height).min() ?? 0)")
            panel.hide()
            try await Task.sleep(for: .milliseconds(400))
        }
    }

    @Test("Setup: out of the disk image first, then the permission, then nothing")
    func setupSteps() {
        #expect(SetupStep.current(isOnDiskImage: true, isTrusted: false) == .moveToApplications)
        #expect(SetupStep.current(isOnDiskImage: true, isTrusted: true) == .moveToApplications)
        #expect(SetupStep.current(isOnDiskImage: false, isTrusted: false) == .allowAccessibility)
        #expect(SetupStep.current(isOnDiskImage: false, isTrusted: true) == .ready)
        #expect(!SetupStep.isOnDiskImage)
    }

    @Test("Mission Control puts the keyboard aside and brings it back unchanged")
    func missionControl() {
        let panel = KeyboardPanel()
        let observer = AccessibilityObserver(panel: panel)
        defer { panel.orderOut(nil) }
        // Hidden before: stays hidden after.
        observer.missionControl(isOpen: true)
        observer.missionControl(isOpen: false)
        #expect(!panel.isVisible)

        panel.show(animated: false)
        let frame = panel.frame
        observer.missionControl(isOpen: true)
        #expect(!panel.isVisible)
        observer.missionControl(isOpen: true)       // Mission Control → App Exposé
        observer.missionControl(isOpen: false)
        #expect(panel.isVisible && panel.frame == frame)

        // Dismissed meanwhile: doesn't come back.
        observer.missionControl(isOpen: true)
        panel.hide()
        observer.missionControl(isOpen: false)
        #expect(!panel.isVisible)
    }

    @Test("Fn swaps the number row for F1–F12 and back")
    func functionKeys() {
        let f = Fixture()
        f.vm.isTabletModeEnabled = true
        f.tap(f.key("Fn", in: .tablet))
        #expect(f.vm.touchLayer == .function)
        f.tap(f.key("Fn", in: .tablet, layer: .function))
        #expect(f.vm.touchLayer == .letters)
        #expect(!kTabletFunction[0].contains { $0.primary == "1" } && kTabletFunction[0].contains { $0.primary == "F12" })
    }

    @Test("Browsers that hide web text fields are recognised")
    func browsers() {
        #expect(TextFieldFinder.isBrowser("com.google.Chrome") && TextFieldFinder.isBrowser("company.thebrowser.Browser"))
        #expect(!TextFieldFinder.isBrowser("com.apple.Safari") && !TextFieldFinder.isBrowser("com.apple.Terminal"))
    }

    @Test("A big window fills the space above; halves stay side by side")
    func tiling() {
        #expect(TabletGeometry.fit(CGRect(x: 40, y: 60, width: 1700, height: 950), in: area, resizable: true) == area)
        let left = TabletGeometry.fit(CGRect(x: 0, y: 30, width: 960, height: 1050), in: area, resizable: true)
        let right = TabletGeometry.fit(CGRect(x: 960, y: 30, width: 960, height: 1050), in: area, resizable: true)
        #expect(left == CGRect(x: 0, y: 30, width: 960, height: 532))
        #expect(right == CGRect(x: 960, y: 30, width: 960, height: 532))
    }

    @Test("Windows already clear of the keyboard stay; fixed-size ones only move up")
    func exceptions() {
        #expect(TabletGeometry.fit(CGRect(x: 100, y: 100, width: 600, height: 400), in: area, resizable: true) == nil)
        #expect(TabletGeometry.fit(CGRect(x: 100, y: 600, width: 300, height: 400), in: area, resizable: false)
                == CGRect(x: 100, y: 162, width: 300, height: 400))
        // Too tall to fit: the title bar stays reachable.
        #expect(TabletGeometry.fit(CGRect(x: 0, y: 200, width: 300, height: 800), in: area, resizable: false)?.minY == 30)
    }
}
