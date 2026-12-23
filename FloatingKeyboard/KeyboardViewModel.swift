// KeyboardViewModel.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// @Observable state shared between the KeyboardPanel and every SwiftUI key button.
// Because it is @MainActor the UI and key-event logic run on the main thread.
// ─────────────────────────────────────────────────────────────────────────────

import SwiftUI
import Observation
import AppKit
import IOKit
import IOKit.hidsystem

// MARK: – Layout mode

enum KeyboardLayout: String, CaseIterable, Identifiable, Codable {
    case full    = "Desktop"
    case compact = "Compact"
    case numpad  = "Numpad"
    case touch   = "Touch"
    case tablet  = "Tablet"
    var id: String { rawValue }
    /// Made for fingers: no dead strips between keys, slide on space and ⌫, word predictions.
    var isTouchFirst: Bool { self == .touch || self == .tablet }
}

enum WindowSizePreset: String, CaseIterable, Identifiable {
    case compact  = "Compact"
    case standard = "Standard"
    case comfort  = "Comfort"
    case docked   = "Docked"
    
    var id: String { rawValue }
    
    var icon: String {
        switch self {
        case .compact: return "arrow.down.right.and.arrow.up.left"
        case .standard: return "rectangle.center.inset.filled"
        case .comfort: return "arrow.up.left.and.arrow.down.right"
        case .docked: return "dock.rectangle"
        }
    }
}

// MARK: - Core Data Models

enum ModifierKey: String, CaseIterable, Identifiable {
    case shift = "Shift"
    case control = "Control"
    case option = "Option"
    case command = "Command"
    
    var id: String { rawValue }
    
    var cgEventFlag: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .command: return .maskCommand
        }
    }
}

enum KeyboardTheme: String, CaseIterable, Identifiable {
    case glass = "Glass"
    case dark = "Dark"
    case light = "Light"
    case manolo = "Manolo"
    case neon = "Neon"
    case fire = "Fire"
    case thunder = "Thunder"
    
    var id: String { rawValue }
    
    var keyBackground: Color? {
        switch self {
        case .glass: return Color.white.opacity(0.15)
        case .dark: return Color(white: 0.15)
        case .light: return Color.white
        case .manolo: return Color.clear
        case .neon: return Color.black.opacity(0.85)
        case .fire: return Color(red: 0.25, green: 0.05, blue: 0).opacity(0.8)
        case .thunder: return Color(red: 0.05, green: 0.05, blue: 0.15).opacity(0.8)
        }
    }
    
    var keyForeground: Color {
        switch self {
        case .dark: return .white
        case .light: return .black
        case .glass, .manolo: return .primary   // glass is light or dark with the system
        case .neon: return Color(red: 0, green: 1, blue: 1) // Vibrant cyan
        case .fire: return Color(red: 1, green: 0.8, blue: 0) // Vibrant gold
        case .thunder: return Color(red: 0.9, green: 0.9, blue: 1) // Off-white/blue
        }
    }
    
    var textShadow: Bool {
        switch self {
        case .dark, .neon, .fire, .thunder: return true
        default: return false
        }
    }
    
    var adaptiveForeground: Color {
        if self == .dark || self == .neon || self == .fire || self == .thunder {
            return .white
        }
        return .primary
    }
    
    var adaptiveSecondaryForeground: Color {
        if self == .dark || self == .neon || self == .fire || self == .thunder {
            return .white.opacity(0.7)
        }
        return .secondary
    }
    
    var borderStyle: Bool {
        return self == .manolo
    }
}

enum SoundProfile: String, CaseIterable, Identifiable {
    case thocky = "Thocky (Holy Panda)"
    case clicky = "Clicky (Cherry Blue)"
    case tactile = "Tactile (Cherry Brown)"
    case futuristic = "Futuristic"
    
    var id: String { rawValue }
}

extension UserDefaults {
    enum Keys {
        static let layout = "keyboardLayout"
        static let opacity = "keyboardOpacity"
        static let theme = "keyboardTheme"
        static let soundEnabled = "soundEnabled"
        static let soundProfile = "selectedSoundProfile"
        static let excludedApps = "excludedApps"
        static let autoShowEnabled = "autoShowEnabled"
        static let isTabletModeEnabled = "isTabletModeEnabled"
        static let isInternalKeyboardDisabled = "isInternalKeyboardDisabled"
        static let isPositionLocked = "isPositionLocked"
        static let splitEnabled = "touchSplitEnabled"
    }
}

let alternateCharacters: [String: [String]] = [
    "a": ["á", "à", "ä", "â", "ã", "å"],
    "e": ["é", "è", "ë", "ê"],
    "i": ["í", "ì", "ï", "î"],
    "o": ["ó", "ò", "ö", "ô", "õ"],
    "u": ["ú", "ù", "ü", "û"],
    "c": ["ç", "ć", "č"],
    "n": ["ñ", "ń"],
    "s": ["ß", "ś", "š"],
    "y": ["ÿ", "ý"],
    "z": ["ž", "ź", "ż"]
]

struct ClipboardItem: Codable, Identifiable, Equatable {
    let id: UUID
    let content: String
    var isPinned: Bool
    let timestamp: Date
    let sourceApp: String?
    let sourceBundleId: String?
    
    init(content: String, isPinned: Bool = false, sourceApp: String? = nil, sourceBundleId: String? = nil) {
        self.id = UUID()
        self.content = content
        self.isPinned = isPinned
        self.timestamp = Date()
        self.sourceApp = sourceApp
        self.sourceBundleId = sourceBundleId
    }
}


// MARK: – ViewModel

@Observable
@MainActor
final class KeyboardViewModel {

    // ── Init ────────────────────────────────────────────────────────────────
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let keySender: KeyEventSender
    @ObservationIgnored let surface = KeySurfaceController()
    @ObservationIgnored private(set) lazy var systemVolume = SystemVolume()
    @ObservationIgnored let typing: TypingContext
    @ObservationIgnored let access: AccessInput
    @ObservationIgnored private var capsLockMonitors: [Any] = []

    init(defaults: UserDefaults = .standard, keySender: KeyEventSender = .shared, profiles: ProfileStore? = nil) {
        self.defaults = defaults
        self.keySender = keySender
        self.profiles = profiles ?? ProfileStore()
        typing = TypingContext(defaults: defaults)
        access = AccessInput(defaults: defaults)
        loadPreferences()
        syncSoundSettings()
        updateCapsLockState()
        surface.viewModel = self
        access.attach(to: self)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            }
        }
    }

    /// Caps Lock is pushed to us by the system. The global monitor needs Accessibility
    /// permission, so this is called once that has been granted.
    func startCapsLockMonitor() {
        guard capsLockMonitors.isEmpty else { return }
        let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCapsLockState() }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.updateCapsLockState() }
            return event
        }
        capsLockMonitors = [global, local].compactMap { $0 }
        typing.startClickMonitor()
        updateCapsLockState()
    }

    // ── Visibility & motion ─────────────────────────────────────────────────

    /// Set by the panel from its occlusion state.
    var isPanelVisible = true { didSet { access.apply() } }
    var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var effectsEnabled: Bool { isPanelVisible && !reduceMotion }

    // ── Layout: user choice, app profile, Touch options ─────────────────────

    let profiles: ProfileStore
    private(set) var frontmostBundleID: String?
    /// Set when the user picks a layout by hand while an app's profile is in charge.
    private var profileLayoutDismissed = false

    var isLayoutPinned = false {
        didSet {
            // Pinning freezes what is on screen, extra row included.
            pinnedProfile = isLayoutPinned ? frontmostProfile : nil
        }
    }
    private var pinnedProfile: AppProfile?

    private var frontmostProfile: AppProfile? { frontmostBundleID.flatMap { profiles[$0] } }
    var activeProfile: AppProfile? { isLayoutPinned ? pinnedProfile : frontmostProfile }

    var activeLayout: KeyboardLayout {
        let own = isTabletModeEnabled ? tabletLayout : layout
        return profileLayoutDismissed ? own : (activeProfile?.baseLayout ?? own)
    }

    var extraRow: [ExtraKey] { activeProfile?.extraRow ?? [] }

    /// Tablet Mode has its own layout: the full Windows one unless the user picks another.
    var tabletLayout: KeyboardLayout = .tablet {
        didSet { defaults.set(tabletLayout.rawValue, forKey: "tabletModeLayout") }
    }

    func selectLayout(_ newLayout: KeyboardLayout) {
        if isTabletModeEnabled { tabletLayout = newLayout } else { layout = newLayout }
        profileLayoutDismissed = true
        touchLayer = .letters
    }

    func frontmostAppChanged(to bundleID: String?) {
        guard bundleID != Bundle.main.bundleIdentifier, bundleID != frontmostBundleID else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            if !isLayoutPinned { profileLayoutDismissed = false }
            frontmostBundleID = bundleID
        }
    }

    var touchLayer: TouchLayer = .letters

    // ── Typing help ─────────────────────────────────────────────────────────

    /// Light gave the fewest typos in the benchmark (docs/perf-baseline.md).
    var keyResizing: KeyResizing = .light {
        didSet { defaults.set(keyResizing.rawValue, forKey: "keyResizing") }
    }
    var suggestionsEnabled = true {
        didSet { defaults.set(suggestionsEnabled, forKey: "suggestionsEnabled") }
    }
    var suggestionsOnAllLayouts = false {
        didSet { defaults.set(suggestionsOnAllLayouts, forKey: "suggestionsOnAllLayouts") }
    }
    /// ⌥-click the About button: draws each key's effective touch area.
    var showsTouchAreas = false

    var showsSuggestionStrip: Bool {
        guard suggestionsEnabled, activeLayout != .numpad else { return false }
        return activeLayout.isTouchFirst || suggestionsOnAllLayouts
    }
    var visibleSuggestions: [String] { showsSuggestionStrip ? typing.suggestions : [] }

    /// Zero whenever a touch must mean exactly the key under it.
    var resizingStrength: Float {
        guard activeLayout.isTouchFirst, touchLayer == .letters, activeProfile?.keyResizing != false,
              heldModifiers.subtracting([.shift]).isEmpty else { return 0 }
        return keyResizing.strength
    }

    func acceptSuggestion(_ word: String) {
        let rest = typing.remainder(of: word)
        keySender.sendText(rest)
        typing.accepted(word)
        typing.typed(rest)
        releaseTransientModifiers()
    }

    var isSplitEnabled: Bool = false {
        didSet { defaults.set(isSplitEnabled, forKey: UserDefaults.Keys.splitEnabled) }
    }

    private func syncSoundSettings() {
        keySender.isSoundEnabled = soundEnabled
        keySender.soundProfile = selectedSoundProfile
        keySender.soundVolume = soundVolume
    }

    // ── UI state ────────────────────────────────────────────────────────────
    
    var layout: KeyboardLayout = .full {
        didSet { defaults.set(layout.rawValue, forKey: UserDefaults.Keys.layout) }
    }
    
    var theme: KeyboardTheme = .glass {
        didSet { defaults.set(theme.rawValue, forKey: UserDefaults.Keys.theme) }
    }
    
    var soundEnabled: Bool = true {
        didSet { defaults.set(soundEnabled, forKey: UserDefaults.Keys.soundEnabled); syncSoundSettings() }
    }
    
    var selectedSoundProfile: SoundProfile = .clicky {
        didSet { defaults.set(selectedSoundProfile.rawValue, forKey: UserDefaults.Keys.soundProfile); syncSoundSettings() }
    }
    
    var heldModifiers: Set<ModifierKey> = []
    var lockedModifiers: Set<ModifierKey> = []
    private var lastModifierTapTime: [ModifierKey: Date] = [:]
    var isCapsLockActive: Bool = false
    
    var soundVolume: Double = 0.85 {
        didSet { defaults.set(soundVolume, forKey: "soundVolume"); syncSoundSettings() }
    }
    
    var activeSizePreset: WindowSizePreset = .standard {
        didSet {
            defaults.set(activeSizePreset.rawValue, forKey: "sizePreset")
            NotificationCenter.default.post(name: NSNotification.Name("WindowSizePresetChanged"), object: activeSizePreset)
        }
    }
    
    /// Apps whose profile says "don't pop up here".
    var excludedApps: Set<String> { profiles.excludedBundleIDs }
    
    var isLightningActive: Bool = false
    
    /// Window opacity controlled by the top-bar slider.
    var opacity: Double = 0.92 {
        didSet { debouncedSaveOpacity() }
    }
    
    var isAutoShowEnabled: Bool = true {
        didSet { defaults.set(isAutoShowEnabled, forKey: UserDefaults.Keys.autoShowEnabled) }
    }
    
    var isTabletModeEnabled: Bool = false {
        didSet { 
            defaults.set(isTabletModeEnabled, forKey: UserDefaults.Keys.isTabletModeEnabled) 
            if isTabletModeEnabled {
                isAutoShowEnabled = true // Force auto-show on when Tablet mode is enabled
            }
            NotificationCenter.default.post(name: NSNotification.Name("TabletModeToggled"), object: nil)
        }
    }

    var isInternalKeyboardDisabled: Bool = false {
        didSet { 
            defaults.set(isInternalKeyboardDisabled, forKey: UserDefaults.Keys.isInternalKeyboardDisabled)
            NotificationCenter.default.post(name: NSNotification.Name("InternalKeyboardToggleChanged"), object: nil)
        }
    }

    var isPositionLocked: Bool = true {
        didSet {
            defaults.set(isPositionLocked, forKey: UserDefaults.Keys.isPositionLocked)
            NotificationCenter.default.post(name: NSNotification.Name("KeyboardPositionLockChanged"), object: isPositionLocked)
        }
    }

    var isSettingsVisible: Bool = false {
        didSet {
            if isSettingsVisible {
                isClipboardVisible = false
                isAboutVisible = false
            }
        }
    }
    
    var isClipboardVisible: Bool = false {
        didSet {
            if isClipboardVisible {
                isSettingsVisible = false
                isAboutVisible = false
            }
        }
    }
    
    var isAboutVisible: Bool = false {
        didSet {
            if isAboutVisible {
                isSettingsVisible = false
                isClipboardVisible = false
            }
        }
    }
    
    /// Keyboard-wide wave from the theme button. `location` is in window coordinates.
    func triggerShockwave(at location: CGPoint) { surface.triggerWideRipple(atWindowPoint: location) }

    var clipboardItems: [ClipboardItem] = [] {
        didSet { saveClipboardItems() }
    }
    
    private var opacitySaveWorkItem: DispatchWorkItem?

    // ── Preferences Management ──────────────────────────────────────────────
    
    func loadPreferences() {
        if let layoutString = defaults.string(forKey: UserDefaults.Keys.layout),
           let savedLayout = KeyboardLayout(rawValue: layoutString) {
            layout = savedLayout
        }
        
        if let themeString = defaults.string(forKey: UserDefaults.Keys.theme),
           let savedTheme = KeyboardTheme(rawValue: themeString) {
            theme = savedTheme
        }
        
        if defaults.object(forKey: UserDefaults.Keys.soundEnabled) != nil {
            soundEnabled = defaults.bool(forKey: UserDefaults.Keys.soundEnabled)
        }
        
        if let soundProfileString = defaults.string(forKey: UserDefaults.Keys.soundProfile),
           let savedProfile = SoundProfile(rawValue: soundProfileString) {
            selectedSoundProfile = savedProfile
        }
        
        if defaults.object(forKey: UserDefaults.Keys.opacity) != nil {
            opacity = defaults.double(forKey: UserDefaults.Keys.opacity)
        }
        
        if defaults.object(forKey: UserDefaults.Keys.autoShowEnabled) != nil {
            isAutoShowEnabled = defaults.bool(forKey: UserDefaults.Keys.autoShowEnabled)
        }
        
        if defaults.object(forKey: UserDefaults.Keys.isTabletModeEnabled) != nil {
            isTabletModeEnabled = defaults.bool(forKey: UserDefaults.Keys.isTabletModeEnabled)
        }

        if defaults.object(forKey: UserDefaults.Keys.isInternalKeyboardDisabled) != nil {
            isInternalKeyboardDisabled = defaults.bool(forKey: UserDefaults.Keys.isInternalKeyboardDisabled)
        }
        
        if defaults.object(forKey: UserDefaults.Keys.isPositionLocked) != nil {
            isPositionLocked = defaults.bool(forKey: UserDefaults.Keys.isPositionLocked)
        } else {
            isPositionLocked = true
        }
        
        if defaults.object(forKey: "soundVolume") != nil {
            soundVolume = defaults.double(forKey: "soundVolume")
        }
        
        if let presetStr = defaults.string(forKey: "sizePreset"),
           let preset = WindowSizePreset(rawValue: presetStr) {
            activeSizePreset = preset
        }
        
        isSplitEnabled = defaults.bool(forKey: UserDefaults.Keys.splitEnabled)
        tabletLayout = defaults.string(forKey: "tabletModeLayout").flatMap(KeyboardLayout.init(rawValue:)) ?? .tablet
        keyResizing = defaults.string(forKey: "keyResizing").flatMap(KeyResizing.init(rawValue:)) ?? .light
        suggestionsEnabled = defaults.object(forKey: "suggestionsEnabled") as? Bool ?? true
        suggestionsOnAllLayouts = defaults.bool(forKey: "suggestionsOnAllLayouts")
        // One-time move of the old "excluded apps" list into profiles.
        if let old = defaults.stringArray(forKey: UserDefaults.Keys.excludedApps), profiles.migrate(excludedApps: old) {
            defaults.removeObject(forKey: UserDefaults.Keys.excludedApps)
        }
        loadClipboardItems()
    }
    
    private func debouncedSaveOpacity() {
        opacitySaveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.defaults.set(self.opacity, forKey: UserDefaults.Keys.opacity)
        }
        opacitySaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    func addExcludedApp(_ bundleId: String) { profiles.setAutoShow(false, for: bundleId) }
    func removeExcludedApp(_ bundleId: String) { profiles.setAutoShow(true, for: bundleId) }

    // ── Clipboard Management ────────────────────────────────────────────────
    
    private func loadClipboardItems() {
        if let data = defaults.data(forKey: "clipboardItems"),
           let items = try? JSONDecoder().decode([ClipboardItem].self, from: data) {
            clipboardItems = items
        }
    }
    
    private func saveClipboardItems() {
        if let data = try? JSONEncoder().encode(clipboardItems) {
            defaults.set(data, forKey: "clipboardItems")
        }
    }
    
    func addClipboardContent(_ content: String, sourceApp: String? = nil, sourceBundleId: String? = nil) {
        // If it's already there (unpinned), move to top. If pinned, leave it.
        if let index = clipboardItems.firstIndex(where: { $0.content == content }) {
            if !clipboardItems[index].isPinned {
                let item = clipboardItems.remove(at: index)
                clipboardItems.insert(item, at: 0)
            }
            return
        }
        
        let newItem = ClipboardItem(content: content, sourceApp: sourceApp, sourceBundleId: sourceBundleId)
        // Insert after pinned items
        let firstUnpinnedIndex = clipboardItems.firstIndex(where: { !$0.isPinned }) ?? clipboardItems.count
        clipboardItems.insert(newItem, at: firstUnpinnedIndex)
        
        // Keep max 25 items
        if clipboardItems.count > 25 {
            clipboardItems.removeLast()
        }
    }
    
    func togglePin(item: ClipboardItem) {
        if let index = clipboardItems.firstIndex(where: { $0.id == item.id }) {
            clipboardItems[index].isPinned.toggle()
            // Re-sort: pinned items at top
            clipboardItems.sort { (a, b) -> Bool in
                if a.isPinned != b.isPinned {
                    return a.isPinned
                }
                return a.timestamp > b.timestamp
            }
        }
    }
    
    func removeClipboardItem(item: ClipboardItem) {
        clipboardItems.removeAll(where: { $0.id == item.id })
    }

    // ── Derived ─────────────────────────────────────────────────────────────
    var isUpperCase: Bool { heldModifiers.contains(.shift) || isCapsLockActive }

    // ── Modifier toggles & Combinations ─────────────────────────────────────

    func isModifierActive(_ modifier: ModifierKey) -> Bool {
        return heldModifiers.contains(modifier)
    }

    func isModifierLocked(_ modifier: ModifierKey) -> Bool {
        return lockedModifiers.contains(modifier)
    }

    func toggleModifier(_ modifier: ModifierKey) {
        let now = Date()
        let isDoubleTap = lastModifierTapTime[modifier].map { now.timeIntervalSince($0) < 0.35 } ?? false
        
        if isDoubleTap {
            // Double-tap locks the modifier (like Caps Lock)
            if lockedModifiers.contains(modifier) {
                lockedModifiers.remove(modifier)
                heldModifiers.remove(modifier)
            } else {
                lockedModifiers.insert(modifier)
                heldModifiers.insert(modifier)
            }
            lastModifierTapTime[modifier] = nil
        } else {
            lastModifierTapTime[modifier] = now
            if lockedModifiers.contains(modifier) {
                // If it was locked, tap unlocks and clears it
                lockedModifiers.remove(modifier)
                heldModifiers.remove(modifier)
            } else if heldModifiers.contains(modifier) {
                // Single tap disarms a sticky modifier
                heldModifiers.remove(modifier)
            } else {
                // Arm single-tap sticky modifier
                heldModifiers.insert(modifier)
            }
        }
        
        // Audio tactile feedback on modifier tap
        keySender.sendKey(keyCode: 0xFFFF, modifiers: [])
    }

    func releaseTransientModifiers() {
        // Automatically release sticky modifiers after a key shortcut executes,
        // preserving any explicitly double-tapped locked modifiers.
        heldModifiers = heldModifiers.intersection(lockedModifiers)
    }

    func shouldAutoReleaseModifier(_ modifier: ModifierKey) -> Bool {
        return heldModifiers.contains(modifier) && !lockedModifiers.contains(modifier)
    }

    func toggleCapsLock() {
        toggleSystemCapsLock()
    }

    func updateCapsLockState() {
        let isSysCapsActive = NSEvent.modifierFlags.contains(.capsLock)
        if isCapsLockActive != isSysCapsActive {
            isCapsLockActive = isSysCapsActive
        }
    }

    private func toggleSystemCapsLock() {
        // CGEvent posted with .cghidEventTap for key code 57 correctly toggles the Caps Lock hardware state
        keySender.sendKey(keyCode: 57, modifiers: [])
    }

    // ── Key press actions ───────────────────────────────────────────────────

    /// Press a character key, applying all active modifiers (Cmd, Ctrl, Opt, Shift, Caps Lock).
    /// Auto-releases transient sticky modifiers so shortcuts (Cmd+C, Cmd+V, etc.) feel completely natural.
    func pressCharacter(keyCode: CGKeyCode) {
        let effectiveModifiers = isCapsLockActive ? heldModifiers.union([.shift]) : heldModifiers
        keySender.sendKey(
            keyCode: keyCode,
            modifiers: effectiveModifiers)
        releaseTransientModifiers()
    }

    /// Press a non-character key (backspace, enter, tab, arrow keys, etc.) with active modifiers.
    func pressRaw(keyCode: CGKeyCode) {
        keySender.sendKey(
            keyCode: keyCode,
            modifiers: heldModifiers)
        releaseTransientModifiers()
    }

    /// Types exact text (symbols, accents) independent of the keyboard language.
    func pressText(_ text: String) {
        keySender.sendText(text)
        releaseTransientModifiers()
    }

    func pressShortcut(keyCode: CGKeyCode, modifiers: Set<ModifierKey>) {
        keySender.sendKey(keyCode: keyCode, modifiers: modifiers.union(heldModifiers))
        releaseTransientModifiers()
    }

    /// Toggles a modifier (Cmd, Opt, Ctrl, Shift).
    func pressModifier(modifier: ModifierKey) {
        toggleModifier(modifier)
    }

    /// Play tactile mechanical switch sound for any UI button (tabs, presets, quick actions, settings).
    func playButtonSound() {
        if soundEnabled {
            keySender.playClickSound()
        }
    }
    
    // ── System Utilities ────────────────────────────────────────────────────
    
    func toggleSystemDock() {
        let script = "tell application \"System Events\" to set autohide of dock preferences to not (autohide of dock preferences)"
        _ = runShellCommand("/usr/bin/osascript", arguments: ["-e", script])
    }
    
    func setSystemDockAutoHide(_ enabled: Bool) {
        let script = "tell application \"System Events\" to set autohide of dock preferences to \(enabled)"
        _ = runShellCommand("/usr/bin/osascript", arguments: ["-e", script])
    }
    
    @discardableResult
    func runAppleScript(_ script: String) -> String? {
        var error: NSDictionary?
        if let scriptObject = NSAppleScript(source: script) {
            let output = scriptObject.executeAndReturnError(&error)
            if error == nil {
                return output.stringValue
            }
        }
        return nil
    }

    @discardableResult
    func runShellCommand(_ command: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        
        let pipe = Pipe()
        process.standardOutput = pipe
        
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    // MARK: – Native Brightness Control
    
    func setBrightness(_ level: Float) {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator)
        
        if result == kIOReturnSuccess {
            var service = IOIteratorNext(iterator)
            while service != 0 {
                IODisplaySetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, level)
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            IOObjectRelease(iterator)
        }
    }
    
    func getBrightness() -> Float {
        var level: Float = 0.7
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator)
        
        if result == kIOReturnSuccess {
            let service = IOIteratorNext(iterator)
            if service != 0 {
                IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &level)
                IOObjectRelease(service)
            }
            IOObjectRelease(iterator)
        }
        return level
    }
}
