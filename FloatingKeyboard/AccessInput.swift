// AccessInput.swift
// Typing without pressing keys: dwell (hold the pointer still) and switch scanning
// (one button; the keyboard highlights choices and the button picks).
//
//   ScanPlan     – the order choices are offered in. Pure, unit-tested.
//   Scanner      – steps through a plan on a timer
//   SwitchInput  – the button: a key, a mouse button or a game controller button
// ─────────────────────────────────────────────────────────────────────────────

import AppKit
import CFKEngine
import GameController
import Observation
import SwiftUI

// MARK: – Order

enum ScanItem: Equatable {
    case suggestion(String)
    case key(String)      // PlacedKey.id
}

enum ScanPlan {
    static let likelyLetterCount = 6

    /// Suggestions first, then the likeliest letters, then the keyboard row by row.
    static func groups(suggestions: [String], letters: LanguageEngine.Letters?, keys: [PlacedKey]) -> [[ScanItem]] {
        var groups: [[ScanItem]] = []
        if !suggestions.isEmpty { groups.append(suggestions.map { .suggestion($0) }) }

        if let letters {
            // A space often comes next; it scans together with the letters.
            let ranked = keys.compactMap { key -> (String, Float)? in
                if key.spec.isSpaceBar { return (key.id, letters[26]) }
                let letter = FKKey(key).letter
                return letter < 26 ? (key.id, letters[Int(letter)]) : nil
            }.sorted { $0.1 > $1.1 }
            groups.append(ranked.prefix(likelyLetterCount).map { .key($0.0) })
        }

        let rows = Dictionary(grouping: keys) { $0.rect.minY.rounded() }
        for y in rows.keys.sorted() {
            groups.append(rows[y]!.sorted { $0.rect.minX < $1.rect.minX }.map { .key($0.id) })
        }
        return groups.filter { !$0.isEmpty }
    }

    /// Steps until `item` is chosen: group highlights, then item highlights.
    static func cost(of item: ScanItem, in groups: [[ScanItem]]) -> Int? {
        for (g, group) in groups.enumerated() {
            if let i = group.firstIndex(of: item) { return g + 1 + i + 1 }
        }
        return nil
    }
}

// MARK: – Scanner

@Observable
@MainActor
final class Scanner {
    /// What is lit right now: a whole group, or one item of it.
    private(set) var highlighted: [ScanItem] = []

    @ObservationIgnored var makeGroups: () -> [[ScanItem]] = { [] }
    @ObservationIgnored var choose: (ScanItem) -> Void = { _ in }
    @ObservationIgnored private var groups: [[ScanItem]] = []
    @ObservationIgnored private var group = 0
    @ObservationIgnored private var item: Int?
    @ObservationIgnored private var passes = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var interval: TimeInterval = 1

    func start(interval: TimeInterval) {
        self.interval = interval
        restart()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        highlighted = []
    }

    private func restart() {
        groups = makeGroups()
        group = 0
        item = nil
        passes = 0
        show()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
    }

    func advance() {
        guard groups.indices.contains(group) else { return restart() }
        if let current = item {
            item = current + 1
            if current + 1 >= groups[group].count {
                item = 0
                passes += 1
                // Twice round without a choice: that was the wrong group.
                if passes >= 2 { return restart() }
            }
        } else {
            group = (group + 1) % groups.count
        }
        show()
    }

    /// The switch was pressed.
    func select() {
        guard timer != nil, groups.indices.contains(group) else { return }
        if let item {
            let chosen = groups[group][item]
            choose(chosen)
            restart()
        } else {
            item = 0
            passes = 0
            show()
            timer?.fireDate = Date(timeIntervalSinceNow: interval)   // a full beat on the first item
        }
    }

    private func show() {
        guard groups.indices.contains(group) else { highlighted = []; return }
        highlighted = item.map { [groups[group][$0]] } ?? groups[group]
    }
}

// MARK: – The switch

struct SwitchButton: Codable, Equatable {
    enum Kind: String, Codable { case key, mouse, controller }
    var kind: Kind
    var code: Int64 = 0
    var name: String
}

@MainActor
final class SwitchInput {
    var onPress: () -> Void = {}
    /// Set while the user is choosing a button; receives the next press.
    var onCapture: ((SwitchButton) -> Void)?
    var button: SwitchButton?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var controllerToken: NSObjectProtocol?

    /// Returns false when macOS refuses (no Accessibility permission yet).
    @discardableResult
    func start() -> Bool {
        startControllers()
        guard tap == nil else { return true }
        let types: [CGEventType] = [.keyDown, .keyUp, .otherMouseDown, .otherMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                     callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let input = Unmanaged<SwitchInput>.fromOpaque(info).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { input.handle(type, event) }   // the tap runs on the main run loop
            return swallow ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return false }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let controllerToken { NotificationCenter.default.removeObserver(controllerToken) }
        GCController.controllers().forEach { $0.physicalInputProfile.valueDidChangeHandler = nil }
        tap = nil
        source = nil
        controllerToken = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // Keys this app types must never count as the switch.
        guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(ProcessInfo.processInfo.processIdentifier) else { return false }
        let isKey = type == .keyDown || type == .keyUp
        let code = event.getIntegerValueField(isKey ? .keyboardEventKeycode : .mouseEventButtonNumber)
        let pressed = SwitchButton(kind: isKey ? .key : .mouse, code: code, name: isKey ? "Key \(code)" : "Mouse button \(code + 1)")
        let isDown = type == .keyDown || type == .otherMouseDown

        if let onCapture {
            if isDown { self.onCapture = nil; onCapture(pressed) }
            return true
        }
        guard let button, button.kind == pressed.kind, button.code == code else { return false }
        if isDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onPress() }
        return true
    }

    private func startControllers() {
        guard controllerToken == nil else { return }
        GCController.shouldMonitorBackgroundEvents = true
        controllerToken = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attachControllers() }
        }
        attachControllers()
    }

    private func attachControllers() {
        for controller in GCController.controllers() {
            controller.physicalInputProfile.valueDidChangeHandler = { [weak self] _, element in
                guard let press = element as? GCControllerButtonInput, press.isPressed else { return }
                let name = press.localizedName ?? "Controller button"
                MainActor.assumeIsolated { self?.controllerPressed(name) }   // handlers run on the main queue
            }
        }
    }

    private var lastControllerPress = Date.distantPast

    private func controllerPressed(_ name: String) {
        // Analogue triggers report every small change.
        guard Date().timeIntervalSince(lastControllerPress) > 0.2 else { return }
        lastControllerPress = Date()
        if let onCapture {
            self.onCapture = nil
            onCapture(SwitchButton(kind: .controller, name: name))
        } else if button?.kind == .controller, button?.name == name {
            onPress()
        }
    }
}

// MARK: – Settings and wiring

@Observable
@MainActor
final class AccessInput {
    enum Mode: String, CaseIterable, Identifiable {
        case off = "Off", dwell = "Dwell", scanning = "Switch"
        var id: String { rawValue }
    }

    let scanner = Scanner()
    @ObservationIgnored let switchInput = SwitchInput()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var viewModel: KeyboardViewModel?
    private(set) var isCapturing = false
    private(set) var needsPermission = false

    var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: "accessMode"); apply() } }
    /// 0.3–1.5 s
    var dwellTime: Double { didSet { defaults.set(dwellTime, forKey: "dwellTime") } }
    var scanInterval: Double { didSet { defaults.set(scanInterval, forKey: "scanInterval"); apply() } }
    private(set) var button: SwitchButton? {
        didSet {
            defaults.set(button.flatMap { try? JSONEncoder().encode($0) }, forKey: "scanSwitch")
            switchInput.button = button
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        mode = defaults.string(forKey: "accessMode").flatMap(Mode.init(rawValue:)) ?? .off
        dwellTime = min(max(defaults.object(forKey: "dwellTime") as? Double ?? 0.8, 0.3), 1.5)
        scanInterval = min(max(defaults.object(forKey: "scanInterval") as? Double ?? 1.0, 0.3), 3)
        button = defaults.data(forKey: "scanSwitch").flatMap { try? JSONDecoder().decode(SwitchButton.self, from: $0) }
        switchInput.button = button
    }

    func attach(to viewModel: KeyboardViewModel) {
        self.viewModel = viewModel
        switchInput.onPress = { [weak self] in self?.scanner.select() }
        scanner.makeGroups = { [weak viewModel] in
            guard let viewModel else { return [] }
            return ScanPlan.groups(suggestions: viewModel.visibleSuggestions, letters: viewModel.typing.letters,
                                   keys: viewModel.surface.grid.keys)
        }
        scanner.choose = { [weak viewModel] item in
            switch item {
            case .suggestion(let word): viewModel?.acceptSuggestion(word)
            case .key(let id):
                if let key = viewModel?.surface.grid.keys.first(where: { $0.id == id }) { viewModel?.surface.trigger(key.spec) }
            }
        }
    }

    /// Runs the scanner and holds the switch only while the keyboard is on screen, so the
    /// button goes back to its normal job as soon as the keyboard is hidden.
    func apply() {
        let scanning = mode == .scanning && viewModel?.isPanelVisible == true
        guard scanning || isCapturing else {
            scanner.stop()
            switchInput.stop()
            return
        }
        needsPermission = !switchInput.start()
        if scanning, button != nil { scanner.start(interval: scanInterval) } else { scanner.stop() }
    }

    func captureSwitch() {
        isCapturing = true
        switchInput.onCapture = { [weak self] button in
            self?.isCapturing = false
            self?.button = button
            self?.apply()
        }
        apply()
        if needsPermission { cancelCapture() }
    }

    func cancelCapture() {
        isCapturing = false
        switchInput.onCapture = nil
        apply()
    }
}
