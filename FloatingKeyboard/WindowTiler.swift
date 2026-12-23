// WindowTiler.swift
// Tablet Mode: the keyboard takes the bottom of the screen, and the windows it would cover
// are fitted into the space above it. Closing the keyboard puts them back.

import AppKit
import ApplicationServices

/// Pure geometry. Coordinates are Accessibility ones: origin at the top left, y grows downwards.
nonisolated enum TabletGeometry {
    /// Share of the screen height the keyboard takes.
    static func heightShare(_ preset: WindowSizePreset) -> CGFloat {
        switch preset {
        case .compact: return 0.38
        case .standard: return 0.43
        case .comfort, .docked: return 0.48
        }
    }

    /// Where a window goes when only `area` is free. Nil if the keyboard doesn't cover any of it.
    static func fit(_ window: CGRect, in area: CGRect, resizable: Bool) -> CGRect? {
        guard window.maxY > area.maxY + 1 else { return nil }
        var fitted = window
        if resizable {
            // Fill the height; keep the column, so side-by-side windows stay side by side.
            fitted.origin.y = area.minY
            fitted.size.height = area.height
            // A window that nearly spans the screen gets all of it.
            if window.width >= area.width * 0.7 {
                fitted.origin.x = area.minX
                fitted.size.width = area.width
            }
        } else {
            fitted.origin.y = max(area.minY, area.maxY - window.height)
        }
        return fitted
    }
}

/// Talks to other apps' windows off the main thread, so a slow app never stalls the keyboard,
/// and to all apps at once, so a slow app never holds up the others.
nonisolated final class WindowTiler: @unchecked Sendable {
    private struct Moved {
        let window: AXUIElement
        let original: CGRect
        var tiled: CGRect
    }

    private let queue = DispatchQueue(label: "manolo.FloatingKeyboard.tiler", qos: .userInteractive)
    private var moved: [pid_t: [Moved]] = [:]      // only touched on `queue`

    /// Fits every on-screen window that reaches below `area` into it.
    /// Cheap when there is nothing to do, so it can be called for every text field.
    func tile(into area: CGRect, screen: CGRect) {
        queue.async { [self] in
            for pid in Self.visiblePIDs(on: screen) {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.5)
                guard let windows = Self.value(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
                for window in windows { tile(window, into: area, screen: screen) }
            }
        }
    }

    private func tile(_ window: AXUIElement, into area: CGRect, screen: CGRect) {
        AXUIElementSetMessagingTimeout(window, 0.5)
        guard Self.value(window, kAXMinimizedAttribute) as? Bool != true,
              Self.value(window, "AXFullScreen") as? Bool != true,
              let now = Self.frame(window), screen.contains(CGPoint(x: now.midX, y: now.midY)) else { return }
        let index = moved.firstIndex { CFEqual($0.window, window) }
        // After a size change, start again from where the window was at first.
        let source = index.map { moved[$0].original } ?? now
        let isStandard = Self.value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
        guard let target = TabletGeometry.fit(source, in: area, resizable: isStandard && Self.isResizable(window)), target != now else { return }
        Self.setFrame(target, of: window)
        // Apps may round the size (Terminal keeps whole rows), so remember what it really became.
        let tiled = Self.frame(window) ?? target
        if let index { moved[index].tiled = tiled } else { moved.append(Moved(window: window, original: now, tiled: tiled)) }
    }

    func restore() { queue.async { self.restoreNow() } }
    /// For quitting: returns once the windows are back.
    func restoreAndWait() { queue.sync { restoreNow() } }

    private func restoreNow() {
        for item in moved {
            // Moved or resized by the user since: it is where they want it.
            guard let now = Self.frame(item.window), Self.isClose(now, item.tiled) else { continue }
            Self.setFrame(item.original, of: item.window)
        }
        moved = []
    }

    private static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 && abs(a.height - b.height) < 3
    }

    // MARK: Accessibility helpers

    private static func visiblePIDs(on screen: CGRect) -> Set<pid_t> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let own = ProcessInfo.processInfo.processIdentifier
        return Set(list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.intersects(screen) else { return nil }
            return pid
        })
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func isResizable(_ window: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func frame(_ window: AXUIElement) -> CGRect? {
        guard let position = value(window, kAXPositionAttribute), let size = value(window, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }

    private static func setFrame(_ frame: CGRect, of window: AXUIElement) {
        var origin = frame.origin, size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let dimensions = AXValueCreate(.cgSize, &size) else { return }
        // Size, move, size: macOS clips a size that doesn't fit at the old position.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
    }
}
