// AccessibilityObserver.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// Watches for text-field/text-area focus using the macOS Accessibility API and
// automatically shows or hides the floating keyboard panel.
//
// Strategy (four complementary mechanisms):
//   1. NSWorkspace / NSNotificationCenter notifications  → instant response to
//      app-switch and window-focus changes.
//   2. An AXObserver on the frontmost app's process, rebuilt on every app switch
//                                                        → field-to-field navigation.
//   3. A slow 2 s fallback check, for apps that don't send AX notifications.
//
//   4. A look at what was tapped, on every tap      → brings a hidden keyboard back even if
//      the field already had the focus, and covers apps that report focus late or never.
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
        startTapMonitor()
        checkFocus()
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
                self?.isShownByTap = false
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

    /// Spotlight takes the keyboard focus without becoming the frontmost app, so it is watched all the time.
    private var spotlightObserver: AXObserver?

    private func observeSpotlight() {
        guard spotlightObserver == nil, AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Spotlight").first?.processIdentifier else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, axObserverCallback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid), selfPtr = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification, kAXUIElementDestroyedNotification] {
            AXObserverAddNotification(observer, element, name as CFString, selfPtr)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        spotlightObserver = observer
    }

    /// Spotlight reports the focus before its window is on screen, and closes without a word.
    /// While it has the focus, look again now and then so the keyboard's level follows.
    private var spotlightTask: Task<Void, Never>?
    private func followSpotlight() {
        guard spotlightTask == nil, let focused = lastFocusedElement else { return }
        guard TextFieldFinder.isInSpotlight(focused) else { return }
        spotlightTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.spotlightTask = nil
            self?.checkFocus()
        }
    }

    // MARK: – Mission Control

    private var dockObserver: AXObserver?
    private var dockPID: pid_t = 0
    private var isMissionControlOpen = false

    /// The Dock runs Mission Control and App Exposé, and announces when they open and close.
    private func observeMissionControl() {
        guard AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier,
              pid != dockPID else { return }
        // A new Dock (it restarts now and then) has no Mission Control open.
        if let dockObserver { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(dockObserver), .commonModes) }
        dockObserver = nil
        if isMissionControlOpen { missionControl(isOpen: false) }

        var created: AXObserver?
        guard AXObserverCreate(pid, missionControlCallback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid), selfPtr = Unmanaged.passUnretained(self).toOpaque()
        for name in ["AXExposeShowAllWindows", "AXExposeShowFrontWindows", missionControlClosed] {
            AXObserverAddNotification(observer, element, name as CFString, selfPtr)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        dockObserver = observer
        dockPID = pid
    }

    func missionControl(isOpen: Bool) {
        guard isOpen != isMissionControlOpen else { return }
        isMissionControlOpen = isOpen
        if isOpen {
            tapTask?.cancel()
            panel?.setAside()
        } else {
            panel?.bringBack()
            lastFocusedElement = nil    // another window may have been picked: decide afresh
            checkFocus()
        }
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
        observeMissionControl()
        guard !isMissionControlOpen else { return }     // nothing to type into
        observeFrontmostApp()
        observeSpotlight()
        followSpotlight()
        openUpFrontmostApp()
        guard AXIsProcessTrusted() else {
            return
        }
        defer { panel?.adjustLevelForIME() }   // last: it must not hold up the keyboard
        
        let systemWide = AXUIElementCreateSystemWide()

        var rawValue: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &rawValue
        )

        guard err == .success, let raw = rawValue else {
            if isShownByTap { return }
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

        transitionIfNeeded(inTextField: TextFieldFinder.isTextField(element), element: element)
    }

    // MARK: – Taps

    private var tapMonitor: Any?
    private var tapTask: Task<Void, Never>?
    /// The keyboard is up because of a tap, in an app that doesn't say what has the focus.
    private var isShownByTap = false

    private func startTapMonitor() {
        tapMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.tapped() }
        }
    }

    private func tapped() {
        // The hide button must not count as a tap on whatever lies behind it.
        guard !isMissionControlOpen, panel?.covers(NSEvent.mouseLocation) != true else { return }
        tapTask?.cancel()
        isShownByTap = false
        guard panel?.viewModel.isAutoShowEnabled == true, AXIsProcessTrusted(), let point = CGEvent(source: nil)?.location else { return }
        tapTask = Task { [weak self] in
            // Usually answered at once; the later tries are for pages and windows still opening.
            for delay in [0, 80, 200, 400, 600] {
                try? await Task.sleep(for: .milliseconds(delay))
                if Task.isCancelled { return }
                let isText = await Task.detached(priority: .userInitiated) { TextFieldFinder.isTextField(at: point) }.value
                if Task.isCancelled { return }
                if isText {
                    self?.isShownByTap = true
                    self?.transitionIfNeeded(inTextField: true, element: nil, tapped: true)
                    return
                }
                self?.checkFocus()   // tapped away: hide without waiting for the app to report it
            }
        }
    }

    // MARK: – Browsers

    private var openedBrowsers: Set<pid_t> = []
    private var askedApps: Set<pid_t> = []

    /// Asks a browser or Electron app, once, to report its text fields.
    private func openUpFrontmostApp() {
        guard panel?.viewModel.isAutoShowEnabled == true, AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication, let bundleID = app.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              askedApps.insert(app.processIdentifier).inserted else { return }
        let pid = app.processIdentifier
        Task { [weak self] in
            let opened = await Task.detached { TextFieldFinder.openUp(pid: pid, bundleID: bundleID) }.value
            guard opened else { return }
            self?.openedBrowsers.insert(pid)
            // It takes the browser a moment to describe the page.
            for delay in [500, 1000] {
                try? await Task.sleep(for: .milliseconds(delay))
                self?.checkFocus()
            }
        }
    }

    /// Leaves the browsers as they were.
    func prepareToQuit() { openedBrowsers.forEach(TextFieldFinder.closeAgain) }

    // MARK: – State transition

    private func transitionIfNeeded(inTextField: Bool, element: AXUIElement?, tapped: Bool = false) {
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
            } else if stateChanged || tapped {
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

private nonisolated let missionControlClosed = "AXExposeExit"

private let missionControlCallback: AXObserverCallback = { _, _, notification, refcon in
    guard let refcon else { return }
    let isOpen = notification as String != missionControlClosed
    let observer = Unmanaged<AccessibilityObserver>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated { observer.missionControl(isOpen: isOpen) }    // delivered on the main run loop
}

private let axObserverCallback: AXObserverCallback = { observer, element, notification, refcon in
    guard let refcon = refcon else { return }
    let observerSelf = Unmanaged<AccessibilityObserver>.fromOpaque(refcon).takeUnretainedValue()
    Task { @MainActor in
        observerSelf.checkFocus()
    }
}
