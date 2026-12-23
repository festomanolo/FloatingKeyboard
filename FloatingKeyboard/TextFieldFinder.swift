// TextFieldFinder.swift
// Answers "is this a place to type?" for any app, and gets browsers to tell us at all.
// Reads roles and flags only, never the text.

import AppKit
import ApplicationServices

nonisolated enum TextFieldFinder {
    private static let textRoles: Set<String> = [
        kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField",
    ]

    static func isTextField(_ element: AXUIElement) -> Bool {
        if value(element, kAXEnabledAttribute) as? Bool == false { return false }
        if let role = value(element, kAXRoleAttribute) as? String, textRoles.contains(role) { return true }
        // Rich editors on web pages can be any kind of element.
        if value(element, "AXEditableAncestor") != nil || value(element, "AXHighestEditableAncestor") != nil { return true }
        // Custom text views in native apps.
        return isSettable(element, kAXSelectedTextRangeAttribute) && isSettable(element, kAXValueAttribute)
    }

    /// Whether a tap at `point` (top-left origin) landed in a text field. Asks other apps, so keep it off the main thread.
    static func isTextField(at point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        var found: AXUIElement?
        AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
        if let found {
            // A menu lying over a document is not the document.
            if let role = value(found, kAXRoleAttribute) as? String, role.hasPrefix("AXMenu") { return false }
            // The tap may hit the text or icon inside the field.
            var element: AXUIElement? = found
            for _ in 0..<3 {
                guard let current = element else { break }
                if isTextField(current) { return true }
                element = self.element(current, kAXParentAttribute)
            }
        }
        guard let focused = element(system, kAXFocusedUIElementAttribute), isTextField(focused),
              let frame = frame(focused) else { return false }
        return frame.insetBy(dx: -4, dy: -4).contains(point)
    }

    static func isInSpotlight(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success
            && NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.Spotlight"
    }

    // MARK: Browsers

    /// These keep the contents of web pages to themselves until this switch is on.
    /// (Safari doesn't need it; Electron apps have a switch of their own.)
    private static let browsers = [
        "com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi", "company.thebrowser.", "ai.perplexity.comet", "com.openai.atlas", "org.mozilla.",
    ]
    private static let browserSwitch = "AXEnhancedUserInterface"

    static func isBrowser(_ bundleID: String) -> Bool { browsers.contains { bundleID.hasPrefix($0) } }

    /// Returns true if this turned the browser's switch on, so it can be turned off again.
    static func openUp(pid: pid_t, bundleID: String) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard isBrowser(bundleID) else {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)   // Electron; others ignore it
            return false
        }
        guard value(app, browserSwitch) as? Bool != true else { return false }
        AXUIElementSetAttributeValue(app, browserSwitch as CFString, kCFBooleanTrue)   // Chrome obeys but reports an error
        return true
    }

    static func closeAgain(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        AXUIElementSetAttributeValue(app, browserSwitch as CFString, kCFBooleanFalse)
    }

    // MARK: Helpers

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let raw = value(element, name), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private static func isSettable(_ element: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let raw = value(element, "AXFrame"), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        return AXValueGetValue(raw as! AXValue, .cgRect, &frame) ? frame : nil
    }
}
