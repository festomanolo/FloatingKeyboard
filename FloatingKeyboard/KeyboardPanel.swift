// KeyboardPanel.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// NSPanel subclass that:
//   • Floats above every other window  (.floating level)
//   • Never steals keyboard focus      (.nonactivatingPanel)
//   • Has a blurred glass background   (SwiftUI .ultraThinMaterial)
//   • Is freely resizable              (.resizable style mask)
//   • Remembers its last position      (setFrameAutosaveName)
// ─────────────────────────────────────────────────────────────────────────────

import AppKit
import SwiftUI

final class KeyboardPanel: NSPanel {

    // The observable state shared between this panel and all SwiftUI key views.
    let viewModel = KeyboardViewModel()

    // MARK: – Init

    init() {
        super.init(
            contentRect: KeyboardPanel.defaultFrame(),
            styleMask: [
                .nonactivatingPanel,     // ← the critical bit: no focus steal
                .titled,
                .resizable,
                .closable,
                .fullSizeContentView,
            ],
            backing: .buffered,
            defer: false
        )
        configure()
        installSwiftUI()
        
        NotificationCenter.default.addObserver(self, selector: #selector(screenConfigurationChanged(_:)), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(presetChangedNotification(_:)), name: NSNotification.Name("WindowSizePresetChanged"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(positionLockChangedNotification(_:)), name: NSNotification.Name("KeyboardPositionLockChanged"), object: nil)
        
        NotificationCenter.default.addObserver(self, selector: #selector(resized(_:)), name: NSWindow.didResizeNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)), name: NSWindow.didChangeOcclusionStateNotification, object: self)
        
        DispatchQueue.main.async { [weak self] in
            self?.validatePosition()
            self?.updateSensibleSizeLimits()
        }
    }

    // MARK: – Configuration

    private func configure() {
        // Float above all application windows (but stay below the menu bar).
        level = .floating
        isFloatingPanel    = true
        worksWhenModal     = true

        // Transparent chrome for the glass look.
        titlebarAppearsTransparent  = true
        titleVisibility             = .hidden
        isMovableByWindowBackground = !viewModel.isPositionLocked
        isOpaque                    = false
        backgroundColor             = .clear
        hasShadow                   = true

        // Slide in/out like a standard utility window.
        animationBehavior = .utilityWindow

        // Appear on every Space; NEVER allow full-screen; don't show in Mission Control.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

        // Disable and hide standard window buttons for unified touchscreen aesthetic
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.closeButton)?.isEnabled = false
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isEnabled = false
        standardWindowButton(.zoomButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isEnabled = false

        // Persist the last position between launches.
        setFrameAutosaveName("FloatingKeyboard_Frame")

        // Enforce strictly sensible size limits
        updateSensibleSizeLimits()
    }

    // MARK: – Disable Fullscreen & Zoom Override

    override func zoom(_ sender: Any?) {
        // Explicitly disabled: on-screen touch keyboard must never full-screen
    }

    override func toggleFullScreen(_ sender: Any?) {
        // Explicitly disabled
    }

    // MARK: – Screen & Size Management

    var currentScreen: NSScreen {
        return self.screen ?? NSScreen.main ?? (NSScreen.screens.first ?? NSScreen())
    }

    func updateSensibleSizeLimits() {
        guard !viewModel.isTabletModeEnabled else { return }   // sized by showForTabletMode
        let sf = currentScreen.visibleFrame
        // Keyboard height clamped to max 42% of screen height so typed content is ALWAYS visible
        let maxAllowedHeight = min(420, sf.height * 0.42)
        minSize = NSSize(width: 760, height: 260)
        maxSize = NSSize(width: sf.width, height: maxAllowedHeight)

        if frame.height > maxAllowedHeight {
            var f = frame
            f.size.height = maxAllowedHeight
            setFrame(f, display: true, animate: true)
        }
    }

    @objc private func presetChangedNotification(_ notification: Notification) {
        if let preset = notification.object as? WindowSizePreset {
            if viewModel.isTabletModeEnabled { showForTabletMode() } else { applySizePreset(preset) }
        }
    }

    @objc private func resized(_ notification: Notification) { updateTapCatcher() }

    /// Hidden or fully covered: stop every theme animation.
    @objc private func occlusionChanged(_ notification: Notification) {
        let visible = occlusionState.contains(.visible)
        guard viewModel.isPanelVisible != visible else { return }
        viewModel.isPanelVisible = visible
        updateTapCatcher()
        if !visible {
            viewModel.surface.pressCancelled()
            viewModel.surface.stopRipples()
        }
    }

    @objc private func positionLockChangedNotification(_ notification: Notification) {
        if let locked = notification.object as? Bool {
            self.isMovableByWindowBackground = !locked
            updateTapCatcher()
        }
    }

    // MARK: – Window Position Locking Overrides
    
    override func mouseDragged(with event: NSEvent) {
        if viewModel.isPositionLocked {
            return
        }
        super.mouseDragged(with: event)
    }

    override func performDrag(with event: NSEvent) {
        if viewModel.isPositionLocked {
            return
        }
        super.performDrag(with: event)
    }

    /// Smoothly applies touchscreen-optimized sizing presets
    func applySizePreset(_ preset: WindowSizePreset) {
        let sf = currentScreen.visibleFrame
        var targetRect: NSRect
        
        switch preset {
        case .compact:
            let w: CGFloat = min(960, sf.width - 20)
            let h: CGFloat = 295
            let y = max(sf.minY + 12, min(frame.minY, sf.maxY - h - 12))
            targetRect = NSRect(x: sf.midX - w / 2, y: y, width: w, height: h)
            
        case .standard:
            let w: CGFloat = min(1120, sf.width - 20)
            let h: CGFloat = 335
            let y = max(sf.minY + 12, min(frame.minY, sf.maxY - h - 12))
            targetRect = NSRect(x: sf.midX - w / 2, y: y, width: w, height: h)
            
        case .comfort:
            let w: CGFloat = min(1300, sf.width - 20)
            let h: CGFloat = min(375, sf.height * 0.42)
            let y = max(sf.minY + 12, min(frame.minY, sf.maxY - h - 12))
            targetRect = NSRect(x: sf.midX - w / 2, y: y, width: w, height: h)
            
        case .docked:
            let w: CGFloat = sf.width
            let h: CGFloat = min(345, sf.height * 0.40)
            targetRect = NSRect(x: sf.minX, y: sf.minY, width: w, height: h)
        }
        
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrame(targetRect, display: true)
        }
    }

    /// Interactive touchscreen corner resize with sensible constraints
    func performInteractiveResize(deltaX: CGFloat, deltaY: CGFloat) {
        let sf = currentScreen.visibleFrame
        let maxAllowedHeight = min(420, sf.height * 0.42)
        
        var newWidth = frame.width + deltaX
        var newHeight = frame.height + deltaY
        
        newWidth = min(max(newWidth, 720), sf.width)
        newHeight = min(max(newHeight, 230), maxAllowedHeight)
        
        var newFrame = frame
        newFrame.size.width = newWidth
        newFrame.size.height = newHeight
        
        if newFrame.maxY > sf.maxY {
            newFrame.origin.y = sf.maxY - newHeight
        }
        if newFrame.minY < sf.minY {
            newFrame.origin.y = sf.minY
        }
        
        setFrame(newFrame, display: true)
    }

    // MARK: – SwiftUI root view

    private func installSwiftUI() {
        let root = KeyboardContainerView(viewModel: viewModel)
        let host = NSHostingView(rootView: root)
        // This panel sizes itself. A hosting view that is the window's own content view takes over
        // the window's size and limits (it shrank the keyboard to a strip), so it gets a plain parent.
        host.sizingOptions = []
        let container = NSView(frame: contentView?.bounds ?? .zero)
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
    }

    // MARK: – Show / Hide with animation

    /// Counts shows, so a hide that is still sliding out can tell it has been overtaken.
    private var showCount = 0
    private var isHiding = false
    private var restingFrame = NSRect.zero

    /// Whether the keyboard is at this point of the screen, or was until it started sliding away.
    func covers(_ point: NSPoint) -> Bool {
        isVisible && (isHiding ? restingFrame : frame).contains(point)
    }

    func show(animated: Bool = true) {
        guard !isVisible || isHiding else { return }
        showCount += 1
        isSetAside = false
        // Overtaking a hide: go back to where it was, not to wherever the slide had got to.
        let targetFrame = isHiding && !viewModel.isTabletModeEnabled ? restingFrame : self.frame
        isHiding = false
        
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let hiddenY = screen.frame.minY - targetFrame.height
        let hiddenFrame = NSRect(x: targetFrame.origin.x, y: hiddenY, width: targetFrame.width, height: targetFrame.height)
        
        if animated {
            self.setFrame(hiddenFrame, display: true)
            alphaValue = 0
            orderFront(nil)
            updateTapCatcher()
            
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().setFrame(targetFrame, display: true)
                self.animator().alphaValue = 1
            }
        } else {
            orderFront(nil)
            updateTapCatcher()
        }
    }

    func hide(animated: Bool = true) {
        if isSetAside {         // already off the screen: just don't come back
            isSetAside = false
            tiler.restore()
            return
        }
        guard isVisible, !isHiding else { return }
        tiler.restore()
        
        if animated {
            isHiding = true
            updateTapCatcher()
            let shown = showCount
            restingFrame = frame
            let screen = NSScreen.main ?? NSScreen.screens[0]
            let hiddenY = screen.frame.minY - frame.height
            let hiddenFrame = NSRect(x: frame.origin.x, y: hiddenY, width: frame.width, height: frame.height)
            
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.animator().setFrame(hiddenFrame, display: true)
                self.animator().alphaValue = 0
            }, completionHandler: {
                guard self.showCount == shown else { return }   // shown again meanwhile
                self.isHiding = false
                self.orderOut(nil)
                self.updateTapCatcher()
                self.alphaValue = 1
                self.setFrame(self.restingFrame, display: false)     // so it comes back where it was
            })
        } else {
            orderOut(nil)
            updateTapCatcher()
        }
    }

    // MARK: – Mission Control

    /// Off the screen for the moment, but not dismissed: the windows above stay where they are.
    private(set) var isSetAside = false

    func setAside() {
        guard isVisible, !isHiding else { return }
        isSetAside = true
        viewModel.surface.pressCancelled()
        orderOut(nil)
        updateTapCatcher()
    }

    func bringBack() {
        guard isSetAside else { return }
        isSetAside = false
        alphaValue = 1
        orderFront(nil)
        updateTapCatcher()
    }

    // MARK: – Taps

    private let tapCatcher = PanelTapCatcher()

    /// Tells the catcher which taps are ours. When the keyboard can be dragged around by its
    /// background or edges, only the keys are; macOS has to see the rest to move the window.
    func updateTapCatcher() {
        var region: CGRect?
        if isVisible, !isHiding {
            let whole = CGRect(origin: .zero, size: frame.size)
            if viewModel.isTabletModeEnabled {
                region = whole
            } else if viewModel.isPositionLocked {
                region = whole.insetBy(dx: 6, dy: 6)
            } else if let keys = viewModel.surface.inputView, keys.window === self {
                let rect = keys.convert(keys.bounds, to: nil)
                region = CGRect(x: rect.minX, y: frame.height - rect.maxY, width: rect.width, height: rect.height)
            }
        }
        tapCatcher.update(windowNumber: windowNumber, region: region)
    }

    // MARK: – Prevent focus hijack

    override var canBecomeKey:  Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: – Default position (bottom-center of main screen)

    private static func defaultFrame() -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let sf     = screen.visibleFrame
        let w: CGFloat = min(1120, sf.width - 20)
        let h: CGFloat = 335
        return NSRect(
            x: sf.midX - w / 2,
            y: sf.minY + 16,
            width: w, height: h
        )
    }

    // MARK: – Multi-monitor position validation

    @objc private func screenConfigurationChanged(_ notification: Notification) {
        if viewModel.isTabletModeEnabled, isVisible { showForTabletMode() } else { validatePosition() }
    }

    private func validatePosition() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        
        let isValid = screens.contains { screen in
            screen.frame.intersects(self.frame)
        }
        
        if !isValid {
            resetToDefaultPosition()
        }
    }

    private func resetToDefaultPosition() {
        self.setFrame(KeyboardPanel.defaultFrame(), display: true, animate: true)
    }

    // MARK: – IME Compatibility

    func adjustLevelForIME() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return }
        
        var imeWindowFrame: NSRect?
        let imeVisible = windowList.contains { window in
            guard let owner = window[kCGWindowOwnerName as String] as? String else { return false }
            let isIME = owner.contains("InputMethod") || owner.contains("TCIM") || owner.contains("SCIM") || owner.contains("KIM")
            if isIME, let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: boundsDict) {
                if rect.height > 10 && rect.width > 20 {
                    let screenHeight = NSScreen.screens.first?.frame.height ?? 1080
                    let flippedY = screenHeight - rect.origin.y - rect.height
                    imeWindowFrame = NSRect(x: rect.origin.x, y: flippedY, width: rect.width, height: rect.height)
                    return true
                }
            }
            return false
        }
        
        // Spotlight's results hang down over the keys, so go just above it while it is open.
        let spotlightLevel = windowList.first { window in
            guard window[kCGWindowOwnerName as String] as? String == "Spotlight", let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.width > 200
        }?[kCGWindowLayer as String] as? Int
        let targetLevel = imeVisible ? NSWindow.Level(NSWindow.Level.floating.rawValue - 1)
            : spotlightLevel.map { NSWindow.Level($0 + 1) } ?? .floating
        if self.level != targetLevel {
            self.level = targetLevel
        }
        
        if let imeFrame = imeWindowFrame, self.frame.intersects(imeFrame) {
            var newFrame = self.frame
            newFrame.origin.y = imeFrame.minY - self.frame.height - 10
            if newFrame.origin.y > 0 {
                self.setFrame(newFrame, display: true, animate: true)
            }
        }
    }

    // MARK: – Tablet Mode

    private let tiler = WindowTiler()
    private var floatingFrame: NSRect?
    private static let dockStateKey = "dockAutoHideBeforeTabletMode"

    /// Shows the keyboard the way the current mode wants it.
    func present() {
        if viewModel.isTabletModeEnabled { showForTabletMode() } else { show() }
    }

    /// Full width, nearly half the screen, with the windows fitted above it.
    func showForTabletMode() {
        let screen = isVisible ? currentScreen : (NSScreen.main ?? currentScreen)
        let full = screen.frame
        let height = (full.height * TabletGeometry.heightShare(viewModel.activeSizePreset)).rounded()
        let target = NSRect(x: full.minX, y: full.minY, width: full.width, height: height)

        // Accessibility measures from the top left of the primary screen.
        let top = NSScreen.screens.first?.frame.maxY ?? full.maxY
        let screenRect = CGRect(x: full.minX, y: top - full.maxY, width: full.width, height: full.height)
        let menuBar = full.maxY - screen.visibleFrame.maxY
        // First, so the windows move while the keyboard slides in, not after it.
        tiler.tile(into: CGRect(x: full.minX, y: screenRect.minY + menuBar, width: full.width, height: full.height - menuBar - height),
                   screen: screenRect)

        if floatingFrame == nil { floatingFrame = frame }
        minSize = NSSize(width: 760, height: 260)
        maxSize = full.size
        if frame != target { setFrame(target, display: true) }
        show()
    }

    func tabletModeChanged() {
        defer { updateTapCatcher() }
        if viewModel.isTabletModeEnabled {
            hideDock()
        } else {
            tiler.restore()
            restoreDock()
            updateSensibleSizeLimits()
            if let floatingFrame { setFrame(floatingFrame, display: true) }
            floatingFrame = nil
        }
    }

    /// The Dock would sit on top of the keyboard. Its own setting is saved on disk, so it
    /// comes back even if the app is closed while Tablet Mode is on.
    func hideDock() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.dockStateKey) == nil {
            guard let state = viewModel.runAppleScript("tell application \"System Events\" to get (autohide of dock preferences) as text") else { return }
            defaults.set(state == "true", forKey: Self.dockStateKey)
        }
        viewModel.setSystemDockAutoHide(true)
    }

    private func restoreDock() {
        guard let wasHidden = UserDefaults.standard.object(forKey: Self.dockStateKey) as? Bool else { return }
        viewModel.setSystemDockAutoHide(wasHidden)
        UserDefaults.standard.removeObject(forKey: Self.dockStateKey)
    }

    func prepareToQuit() {
        tiler.restoreAndWait()
        restoreDock()
        if let floatingFrame { setFrame(floatingFrame, display: false) }
    }
}
