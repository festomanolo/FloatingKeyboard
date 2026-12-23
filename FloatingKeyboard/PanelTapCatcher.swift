// PanelTapCatcher.swift
// Spotlight, open menus and similar panels close as soon as anything outside them is clicked,
// and tapping a key on this keyboard is a click outside them. So taps on the keyboard are taken
// out of the system's event stream before other apps see them, and handed to the keyboard directly.
//
// Runs on a thread of its own: if the keyboard is ever busy, clicks elsewhere don't wait for it.

import AppKit
import os

nonisolated final class PanelTapCatcher: @unchecked Sendable {
    private struct State {
        var windowNumber = 0
        /// Part of the window to catch taps in, from its top left. Nil: catch nothing.
        var region: CGRect?
        var port: CFMachPort?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// Window position when the current tap began. Only used on the tap thread.
    private var caught: CGRect?

    /// Call when the keyboard appears or changes shape. Needs Accessibility permission; without it nothing is caught.
    @MainActor
    func update(windowNumber: Int, region: CGRect?) {
        let port = state.withLockUnchecked { state in
            state.windowNumber = windowNumber
            state.region = region
            return state.port
        }
        if let port { CGEvent.tapEnable(tap: port, enable: region != nil) } else if region != nil { start() }
    }

    private func start() {
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue },
            callback: { _, type, event, context in
                let catcher = Unmanaged<PanelTapCatcher>.fromOpaque(context!).takeUnretainedValue()
                return catcher.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passRetained(self).toOpaque())      // lives as long as the app
        guard let port else { return }
        state.withLockUnchecked { $0.port = port }
        nonisolated(unsafe) let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "Keyboard taps"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Returns true if the event was for the keyboard, and has been passed to it.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let (number, region, port) = state.withLockUnchecked { ($0.windowNumber, $0.region, $0.port) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port, region != nil { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        if type == .leftMouseDown {
            caught = region.flatMap { region in
                Self.windowOnTop(at: event.location, number: number).flatMap { window in
                    region.offsetBy(dx: window.minX, dy: window.minY).contains(event.location) ? window : nil
                }
            }
        }
        guard let window = caught else { return false }
        if type == .leftMouseUp { caught = nil }

        let point = NSPoint(x: event.location.x - window.minX, y: window.maxY - event.location.y)
        let kind: NSEvent.EventType = type == .leftMouseDown ? .leftMouseDown : (type == .leftMouseUp ? .leftMouseUp : .leftMouseDragged)
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        let clicks = Int(event.getIntegerValueField(.mouseEventClickState))
        DispatchQueue.main.async {
            guard let tap = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: number, context: nil, eventNumber: 0, clickCount: max(1, clicks),
                                               pressure: kind == .leftMouseUp ? 0 : 1) else { return }
            NSApp.postEvent(tap, atStart: false)
        }
        return true
    }

    /// The keyboard's frame (top-left origin), unless it is hidden or a menu or other window covers it at `point`.
    private static func windowOnTop(at point: CGPoint, number: Int) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .optionIncludingWindow], CGWindowID(number)) as? [[String: Any]] ?? []
        for info in list {       // front to back
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.contains(point), info[kCGWindowAlpha as String] as? Double != 0,
                  let layer = info[kCGWindowLayer as String] as? Int, layer < Int(CGWindowLevelForKey(.cursorWindow)) else { continue }
            return info[kCGWindowNumber as String] as? Int == number ? frame : nil
        }
        return nil
    }
}
