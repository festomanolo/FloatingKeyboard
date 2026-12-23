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
        var target: CGRect
        var tiled: CGRect
        /// Not where we put it any more: the user moved it. (Slow apps report the old frame for a while, so either will do.)
        func isWhereWePutIt(_ now: CGRect) -> Bool { WindowTiler.isClose(now, tiled) || WindowTiler.isClose(now, target) }
    }

    private let queue = DispatchQueue(label: "manolo.FloatingKeyboard.tiler", qos: .userInteractive)
    private var moved: [pid_t: [Moved]] = [:]      // only touched on `queue`

    /// Fits every on-screen window that reaches below `area` into it.
    /// Cheap when there is nothing to do, so it can be called for every text field.
    func tile(into area: CGRect, screen: CGRect) {
        queue.async { [self] in
            update(Self.coveredApps(on: screen).filter { pid, frames in
                // Skip apps whose windows all fit, or are where we last put them (some refuse to shrink fully).
                let known = moved[pid] ?? []
                return frames.contains { frame in
                    frame.maxY > area.maxY + 1 && !known.contains { $0.isWhereWePutIt(frame) }
                } || known.contains { $0.tiled.maxY < area.maxY - 1 && $0.original.maxY > area.maxY + 1 }
            }.map(\.key)) { Self.tile(pid: $0, known: $1, into: area, screen: screen) }
        }
    }

    func restore() { queue.async { self.restoreNow() } }
    /// For quitting: returns once the windows are back.
    func restoreAndWait() { queue.sync { restoreNow() } }

    private func restoreNow() {
        update(Array(moved.keys)) { _, windows in
            for item in windows {
                // Moved or resized by the user since: it is where they want it.
                guard let now = Self.frame(item.window), item.isWhereWePutIt(now) else { continue }
                Self.move(item.window, from: now, to: item.original)
            }
            return []
        }
    }

    /// Runs `work` for all the apps at the same time and stores what it returns.
    private func update(_ pids: [pid_t], _ work: @Sendable (pid_t, [Moved]) -> [Moved]) {
        let before = pids.map { moved[$0] ?? [] }
        var after = before
        after.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let results = buffer      // each iteration writes its own slot
            DispatchQueue.concurrentPerform(iterations: pids.count) { results[$0] = work(pids[$0], before[$0]) }
        }
        for (pid, windows) in zip(pids, after) { moved[pid] = windows.isEmpty ? nil : windows }
    }

    private static func tile(pid: pid_t, known: [Moved], into area: CGRect, screen: CGRect) -> [Moved] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return known }
        var known = known
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.5)
            // One round trip for everything we need to know.
            var raw: CFArray?
            let names = [kAXPositionAttribute, kAXSizeAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen"]
            guard AXUIElementCopyMultipleAttributeValues(window, names as CFArray, [], &raw) == .success,
                  let values = raw as? [CFTypeRef], values.count == names.count,
                  let now = rect(values[0], values[1]), screen.contains(CGPoint(x: now.midX, y: now.midY)),
                  values[3] as? Bool != true, values[4] as? Bool != true else { continue }
            let index = known.firstIndex { CFEqual($0.window, window) }
            // After a size change, start again from where the window was at first.
            let source = index.map { known[$0].original } ?? now
            guard source.maxY > area.maxY + 1 else { continue }
            let canResize = values[2] as? String == kAXStandardWindowSubrole && isResizable(window)
            guard let target = TabletGeometry.fit(source, in: area, resizable: canResize), !isClose(target, now) else { continue }
            // Apps may round the size (Terminal keeps whole rows), so remember what it really became.
            let tiled = move(window, from: now, to: target)
            if let index {
                known[index].target = target
                known[index].tiled = tiled
            } else {
                known.append(Moved(window: window, original: now, target: target, tiled: tiled))
            }
        }
        return known
    }

    private static func isClose(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.width - b.width) < 3 && abs(a.height - b.height) < 3
    }

    // MARK: Accessibility helpers

    /// The apps with normal windows on this screen, and where those windows are.
    /// Asks the window server, not the apps, so it takes about a millisecond.
    private static func coveredApps(on screen: CGRect) -> [pid_t: [CGRect]] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let own = ProcessInfo.processInfo.processIdentifier
        #if DEBUG
        // Test runs leave the developer's windows alone: FK_TILE_ONLY="123,456" (process IDs, may be empty).
        let only = ProcessInfo.processInfo.environment["FK_TILE_ONLY"].map { $0.split(separator: ",").compactMap { pid_t($0) } }
        #else
        let only: [pid_t]? = nil
        #endif
        var apps: [pid_t: [CGRect]] = [:]
        for info in list {
            guard info[kCGWindowLayer as String] as? Int == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != own, only?.contains(pid) != false,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.intersects(screen) else { continue }
            apps[pid, default: []].append(rect)
        }
        return apps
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
        guard let position = value(window, kAXPositionAttribute), let size = value(window, kAXSizeAttribute) else { return nil }
        return rect(position, size)
    }

    private static func rect(_ position: CFTypeRef, _ size: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }

    /// Returns where the window ended up. Every call makes the app lay itself out again,
    /// so only what differs is sent, and a second attempt is made only if the first fell short.
    @discardableResult
    private static func move(_ window: AXUIElement, from now: CGRect, to target: CGRect) -> CGRect {
        var origin = target.origin, size = target.size
        guard let position = AXValueCreate(.cgPoint, &origin), let dimensions = AXValueCreate(.cgSize, &size) else { return now }
        let moves = now.origin != target.origin
        // Shrink before moving down and move up before growing, so macOS never has to clip the window.
        let sizeFirst = target.minY > now.minY
        func send(_ name: String, _ value: AXValue) { AXUIElementSetAttributeValue(window, name as CFString, value) }
        if sizeFirst, now.size != target.size { send(kAXSizeAttribute, dimensions) }
        if moves { send(kAXPositionAttribute, position) }
        if !sizeFirst, now.size != target.size { send(kAXSizeAttribute, dimensions) }
        guard let reached = frame(window) else { return target }
        if isClose(reached, target) { return reached }
        send(kAXPositionAttribute, position)
        send(kAXSizeAttribute, dimensions)
        return frame(window) ?? reached
    }
}
