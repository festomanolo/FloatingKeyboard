// KeyEventSender.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// Posts CGEvent key presses to the HID event stream so they reach
// whichever app currently has keyboard focus — Chrome, Notes, Terminal, etc.
// ─────────────────────────────────────────────────────────────────────────────

import CoreGraphics
import Foundation
import AppKit

// MARK: – KeyEventSender

@MainActor
final class KeyEventSender {

    /// Shared singleton – one CGEventSource is reused for all key events.
    static let shared = KeyEventSender()
    
    private let soundEngine = MechanicalSoundEngine.shared

    // A private event source to avoid being affected by or affecting other system states.
    private let source = CGEventSource(stateID: .privateState)

    /// Kept in step by the view model, so a keystroke never reads UserDefaults.
    var isSoundEnabled = true
    var soundProfile: SoundProfile = .clicky
    var soundVolume = 0.85

    /// Tests set this to receive events instead of typing into whatever app is in front.
    let eventSink: ((CGEvent) -> Void)?

    init(eventSink: ((CGEvent) -> Void)? = nil) { self.eventSink = eventSink }

    private func post(_ event: CGEvent, tap: CGEventTapLocation = .cghidEventTap) {
        if let eventSink { eventSink(event) } else { event.post(tap: tap) }
    }

    private func playSound(keyCode: CGKeyCode) {
        guard isSoundEnabled, eventSink == nil else { return }
        soundEngine.playKeystroke(keyCode: keyCode, profile: soundProfile, userVolume: soundVolume)
    }

    // MARK: – Public

    /// Mechanical click for UI buttons (tabs, presets, actions).
    func playClickSound() { playSound(keyCode: 0xFFFF) }

    /// Types `text` as Unicode, whatever the active keyboard language.
    func sendText(_ text: String) {
        let units = Array(text.utf16)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return }
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            post(event, tap: .cgSessionEventTap)
        }
        playSound(keyCode: 0xFFFF)
    }

    /// Opens the macOS emoji picker using NSApp.sendAction – more reliable
    /// than posting Cmd+Ctrl+Space via CGEvent.
    func openEmojiPicker() {
        playClickSound()
        NSApp.sendAction(#selector(NSApplication.orderFrontCharacterPalette(_:)), to: nil, from: nil)
    }

    /// Sends a keyboard press with active modifier flags.
    /// Handles sticky and combined shortcuts (Cmd+C, Cmd+V, Cmd+Shift+4, Ctrl+C, etc.)
    func sendKey(
        keyCode: CGKeyCode,
        modifiers: Set<ModifierKey> = []
    ) {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            flags.insert(modifier.cgEventFlag)
        }
        
        // If modifiers are active, broadcast flagsChanged first so target application
        // updates its modifier state before processing the key down event.
        if !flags.isEmpty {
            postFlags(flags)
        }
        
        // Post keyDown and keyUp with exact modifier flags
        postEvent(keyCode: keyCode, keyDown: true,  flags: flags)
        postEvent(keyCode: keyCode, keyDown: false, flags: flags)
        
        // Clear flagsChanged after keyUp if modifiers were armed, ensuring system-level state resets cleanly
        if !flags.isEmpty {
            postFlags([])
        }
        
        playSound(keyCode: keyCode)
    }

    // MARK: – Private

    private func postEvent(keyCode: CGKeyCode, keyDown: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(
            keyboardEventSource: source,
            virtualKey: keyCode,
            keyDown: keyDown
        ) else {
            return
        }
        event.flags = flags
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(keyCode))
        
        // .cghidEventTap is most robust for system-wide injection across all apps
        post(event)
    }

    private func postFlags(_ flags: CGEventFlags) {
        guard let event = CGEvent(source: source) else { return }
        event.type = .flagsChanged
        event.flags = flags
        post(event)
    }
}
