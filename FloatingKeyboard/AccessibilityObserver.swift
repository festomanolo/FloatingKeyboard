// AccessibilityObserver.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// Watches for text-field/text-area focus using the macOS Accessibility API and
// automatically shows or hides the floating keyboard panel.
//
// Strategy (three complementary mechanisms):
//   1. NSWorkspace / NSNotificationCenter notifications  → instant response to
//      app-switch and window-focus changes.
//   2. An AXObserver on the frontmost app's process, rebuilt on every app switch
//                                                        → field-to-field navigation.
//   3. A slow 2 s fallback check, for apps that don't send AX notifications.
//
// The observer tracks the previous focus state so it only triggers show/hide
// on actual transitions (not on every timer tick).
//
// ─────────────────────────────────────────────────────────────────────────────
// Accessibility permission setup:
//   • Add NSAccessibilityUsageDescription to Info.plist.
//   • Disable the App Sandbox (or add com.apple.security.accessibility).
//   • The first launch will show the system prompt; subsequent launches check
//     AXIsProcessTrusted() silently.
// ─────────────────────────────────────────────────────────────────────────────

import AppKit
import ApplicationServices
import Foundation
import os.log

@MainActor
final class AccessibilityObserver {

    // Reference to the panel so we can call show() / hide().
    weak var panel: KeyboardPanel?

    private var timer    : Timer?
    private var observers: [NSObjectProtocol] = []
    private var hideWorkItem: DispatchWorkItem?

    /// Remembers the last focus state to avoid redundant show/hide calls.
    private var lastWasTextField = false

    /// AX roles that should trigger the keyboard.
    private static let textRoles: Set<String> = [
        kAXTextFieldRole   as String,
        kAXTextAreaRole    as String,
        kAXComboBoxRole    as String,
        "AXSearchField",
        "AXTextField",      // fallback string form
        "AXTextArea",
    ]

    // MARK: – Init / Deinit

    init(panel: KeyboardPanel) {
        self.panel = panel
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        timer?.invalidate()
    }

    private var axObserver: AXObserver?
    private var observedPID: pid_t = 0

    // MARK: – Start

    func startObserving() {
        registerNotifications()
        startPollingTimer()
        panel?.viewModel.frontmostAppChanged(to: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        // An app that has stopped responding must not freeze the keyboard with it.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        observeFrontmostApp()
    }

    // MARK: – Notifications

    private func registerNotifications() {
        let ws  = NSWorkspace.shared.notificationCenter
        let nc  = NotificationCenter.default

        // App switch
        let a = ws.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.panel?.viewModel.frontmostAppChanged(to: app?.bundleIdentifier)
                self?.observeFrontmostApp()
                self?.checkFocus()
            }
        }

        // Window focus
        let b = nc.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkFocus() }
        }
        
        // Tablet Mode Toggled
        let c = nc.addObserver(
            forName: NSNotification.Name("TabletModeToggled"),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in 
                guard let self = self, let isTablet = self.panel?.viewModel.isTabletModeEnabled else { return }
                if isTablet && !self.lastWasTextField {
                    // Hide immediately when tablet mode turns on, if not in a text field
                    self.hideWorkItem?.cancel()
                    self.panel?.tabletModeChanged()
                    self.panel?.hide()
                } else {
                    self.panel?.tabletModeChanged()
                    self.lastFocusedElement = nil   // apply the new mode to the field already in focus
                    self.checkFocus()
                }
            }
        }

        observers = [a, b, c]
    }

    // MARK: – Polling timer

    private func startPollingTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.checkFocus() }
        }
        timer?.tolerance = 0.5
    }

    // MARK: – AXObserver setup

    /// Watches focus changes inside the frontmost app. Does nothing if it is already watched.
    private func observeFrontmostApp() {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier
        guard pid != observedPID, pid != ProcessInfo.processInfo.processIdentifier else { return }
        stopAXObserver()

        var created: AXObserver?
        guard AXObserverCreate(pid, axObserverCallback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let focused = AXObserverAddNotification(observer, element, kAXFocusedUIElementChangedNotification as CFString, selfPtr)
        AXObserverAddNotification(observer, element, kAXFocusedWindowChangedNotification as CFString, selfPtr)
        // Still launching, or no AX support: leave observedPID unset so the fallback check retries.
        guard focused == .success else { return }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObserver = observer
        observedPID = pid
    }

    private func stopAXObserver() {
        if let axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .commonModes)
        }
        axObserver = nil
        observedPID = 0
    }

    // MARK: – Focus check

    private var lastFocusedElement: AXUIElement?

    /// Query the system-wide focused UI element and show/hide the keyboard
    /// only when the focus state actually changes.
    func checkFocus() {
        observeFrontmostApp()
        guard AXIsProcessTrusted() else {
            return
        }
        
        panel?.adjustLevelForIME()
        
        let systemWide = AXUIElementCreateSystemWide()

        var rawValue: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &rawValue
        )

        guard err == .success, let raw = rawValue else {
            if lastFocusedElement != nil { panel?.viewModel.typing.focusChanged(to: nil) }
            lastFocusedElement = nil
            transitionIfNeeded(inTextField: false, element: nil)
            return
        }

        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            lastFocusedElement = nil
            transitionIfNeeded(inTextField: false, element: nil)
            return
        }

        // swiftlint:disable:next force_cast
        let element = raw as! AXUIElement
        
        if let last = lastFocusedElement, CFEqual(last, element) {
            return // Deduplicate the exact same element
        }
        lastFocusedElement = element
        panel?.viewModel.typing.focusChanged(to: element)

        // Read the role attribute.
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(
            element,
            kAXRoleAttribute as CFString,
            &roleRef
        )
        let role = (roleRef as? String) ?? ""

        transitionIfNeeded(inTextField: Self.textRoles.contains(role), element: element)
    }

    // MARK: – State transition

    private func transitionIfNeeded(inTextField: Bool, element: AXUIElement?) {
        var shouldShow = inTextField
        let viewModel = panel?.viewModel
        
        if shouldShow {
            if viewModel?.isAutoShowEnabled == false {
                shouldShow = false
            }
            if let frontmostId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
               viewModel?.excludedApps.contains(frontmostId) == true {
                shouldShow = false
            }
        }

        // If we are moving between different text fields, we still want to 
        // trigger the 'show' logic because Tablet Mode needs to know about the new target window. 
        // However, if we are moving from a text field to a non-text field (or vice versa), 
        // we definitely want to trigger it.
        
        let stateChanged = shouldShow != lastWasTextField
        lastWasTextField = shouldShow

        if shouldShow {
            hideWorkItem?.cancel()   // straight from one text field to another: don't blink
            let tabletEnabled = viewModel?.isTabletModeEnabled == true
            if tabletEnabled {
                panel?.showForTabletMode()
            } else if stateChanged {
                panel?.show()
            }
        } else if stateChanged {
            hideWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.panel?.hide()
            }
            hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
        }
    }
}

private let axObserverCallback: AXObserverCallback = { observer, element, notification, refcon in
    guard let refcon = refcon else { return }
    let observerSelf = Unmanaged<AccessibilityObserver>.fromOpaque(refcon).takeUnretainedValue()
    Task { @MainActor in
        observerSelf.checkFocus()
    }
}
