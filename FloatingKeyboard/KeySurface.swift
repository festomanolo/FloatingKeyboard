// KeySurface.swift
// Draws the keys and handles every press on them.
//
//   KeySurface            – lays keys out from a KeyGrid and draws them
//   KeyCapView            – one key; only draws
//   KeyInputView          – one transparent NSView that receives all mouse/touch input
//   KeySurfaceController  – decides what a press means, and runs the ripple
// ─────────────────────────────────────────────────────────────────────────────

import AppKit
import CFKEngine
import Observation
import SwiftUI

// MARK: – Per-key state

/// One per key, so changing one key redraws one key.
@Observable
@MainActor
final class KeyCell {
    var isPressed = false
    var isGlowing = false
    var isDisabled = false
    var isShowingAlternates = false
    var ripple = RippleOffset.rest
    /// 0–1 while the pointer rests on the key (dwell input).
    var isDwelling = false
}

struct RippleRing: Equatable {
    var center: CGPoint
    var radius: CGFloat
    var opacity: Double
}

// MARK: – Controller

@Observable
@MainActor
final class KeySurfaceController {
    private(set) var rings: [RippleRing] = []
    /// Key shown in the bubble above the finger (Touch layout).
    private(set) var previewKey: PlacedKey?

    @ObservationIgnored weak var viewModel: KeyboardViewModel?
    @ObservationIgnored weak var inputView: KeyInputView?
    @ObservationIgnored var grid = KeyGrid.empty { didSet { touchKeys = grid.keys.map(FKKey.init) } }
    @ObservationIgnored private var touchKeys: [FKKey] = []
    @ObservationIgnored var originInWindow = CGPoint.zero
    @ObservationIgnored private var cells: [String: KeyCell] = [:]
    @ObservationIgnored private var field = RippleField()

    // Current press
    @ObservationIgnored private var pressed: PlacedKey?
    @ObservationIgnored private var pressStart = CGPoint.zero
    @ObservationIgnored private var dragAnchor: CGFloat = 0
    /// The press already did something (cursor drag, accents), so releasing must not type.
    @ObservationIgnored private var pressConsumed = false
    @ObservationIgnored private var longPress: DispatchWorkItem?

    private static let longPressDelay = 0.5
    private static let cursorStep: CGFloat = 12
    private static let deleteWordStep: CGFloat = 36

    func cell(for id: String) -> KeyCell {
        if let cell = cells[id] { return cell }
        let cell = KeyCell()
        cells[id] = cell
        return cell
    }

    private var isTouch: Bool { viewModel?.activeLayout.isTouchFirst == true }

    // MARK: Press handling

    /// The key a touch means: the one under it, unless it landed near an edge and a
    /// neighbouring letter is much more likely.
    func intendedKey(at point: CGPoint) -> PlacedKey? {
        guard let touched = grid.key(at: point) else { return nil }
        guard let viewModel, viewModel.resizingStrength > 0, touched.spec.isLetter, let letters = viewModel.typing.letters,
              let index = grid.keys.firstIndex(where: { $0.id == touched.id }) else { return touched }
        return grid.keys[LanguageEngine.resolve(point, keys: touchKeys, touched: index, letters: letters,
                                                strength: viewModel.resizingStrength)]
    }

    func pressBegan(at point: CGPoint) {
        pressCancelled()
        endDwell()
        guard let key = intendedKey(at: point) else { return }
        let cell = cell(for: key.id)
        guard !cell.isDisabled else { return }
        pressed = key
        pressStart = point
        dragAnchor = point.x
        pressConsumed = false
        cell.isPressed = true
        if viewModel?.activeLayout == .touch, key.spec.showsPreview { previewKey = key }
        if viewModel?.theme == .manolo { startTapRipple(on: key) }

        if alternateCharacters[key.spec.primary.lowercased()] != nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.pressed?.id == key.id else { return }
                self.pressConsumed = true
                self.previewKey = nil
                cell.isShowingAlternates = true
            }
            longPress = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.longPressDelay, execute: work)
        }
    }

    func pressMoved(to point: CGPoint) {
        guard let key = pressed, let viewModel else { return }
        let dx = point.x - pressStart.x, dy = point.y - pressStart.y

        if isTouch, key.spec.isSpaceBar || key.spec.isBackspace {
            let step = key.spec.isSpaceBar ? Self.cursorStep : Self.deleteWordStep
            while abs(point.x - dragAnchor) >= step {
                let forward = point.x > dragAnchor
                dragAnchor += forward ? step : -step
                pressConsumed = true
                if key.spec.isSpaceBar {
                    viewModel.pressRaw(keyCode: forward ? 124 : 123)
                } else if !forward {
                    viewModel.pressShortcut(keyCode: 51, modifiers: [.option])
                }
            }
            if pressConsumed { return }
        }

        if dy > 55, dy > abs(dx) {          // swipe down hides the keyboard
            pressCancelled()
            AppDelegate.shared?.keyboardPanel?.hide()
            return
        }
        // Sliding clearly off the key cancels it, like any button.
        // (A resized key may have been hit from outside its drawn edge, so allow for that.)
        if !pressConsumed, !key.rect.insetBy(dx: -14 - key.rect.width * 0.18, dy: -14 - key.rect.height * 0.18).contains(point) { pressCancelled() }
    }

    func pressEnded() {
        guard let key = pressed else { return }
        let shouldType = !pressConsumed
        pressCancelled()
        if shouldType { trigger(key.spec) }
    }

    func pressCancelled() {
        longPress?.cancel()
        longPress = nil
        if let key = pressed { cell(for: key.id).isPressed = false }
        pressed = nil
        previewKey = nil
    }

    // MARK: Key actions

    func trigger(_ spec: KeySpec) {
        guard let viewModel else { return }
        let label = viewModel.label(for: spec)
        let isShortcut = !viewModel.heldModifiers.subtracting([.shift]).isEmpty
        defer { follow(spec, label: label, isShortcut: isShortcut) }
        switch spec.action {
        case .character(let code):          viewModel.pressCharacter(keyCode: code)
        case .fixed(let code):              viewModel.pressRaw(keyCode: code)
        case .modifier(let modifier, _):    viewModel.pressModifier(modifier: modifier)
        case .shift:                        viewModel.toggleModifier(.shift)
        case .capsLock:                     viewModel.toggleCapsLock()
        case .emojiPicker:                  viewModel.keySender.openEmojiPicker()
        case .displayRotation:              rotateDisplay()
        case .text(let text):               viewModel.pressText(text)
        case .shortcut(let code, let mods): viewModel.pressShortcut(keyCode: code, modifiers: mods)
        case .touchLayer(let layer):
            viewModel.playButtonSound()
            viewModel.touchLayer = layer
        case .hideKeyboard:
            viewModel.playButtonSound()
            AppDelegate.shared?.keyboardPanel?.hide()
        case .gap: break
        }
    }

    /// Keeps the typing context in step with what the key did.
    private func follow(_ spec: KeySpec, label: String, isShortcut: Bool) {
        guard let typing = viewModel?.typing else { return }
        switch spec.action {
        case .character, .text: isShortcut ? typing.reset() : typing.typed(label)
        case .fixed(49): isShortcut ? typing.reset() : typing.typed(" ")
        case .fixed(51): isShortcut ? typing.reset() : typing.deletedBackward()
        case .fixed, .shortcut: typing.reset()
        default: break
        }
    }

    // MARK: Dwell

    @ObservationIgnored private var dwellKey: String?
    @ObservationIgnored private var dwellWork: DispatchWorkItem?

    /// `point` is nil when the pointer is off the keys: the rest zone, where nothing fires.
    func pointerMoved(to point: CGPoint?) {
        guard let viewModel, viewModel.access.mode == .dwell, pressed == nil else { return endDwell() }
        let key = point.flatMap { grid.key(at: $0) }
        // Staying on the key after it fired does nothing: leave and come back to repeat it.
        guard key?.id != dwellKey else { return }
        endDwell()
        guard let key, !cell(for: key.id).isDisabled else { return }
        dwellKey = key.id
        cell(for: key.id).isDwelling = true
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.dwellKey == key.id else { return }
            self.cell(for: key.id).isDwelling = false
            if viewModel.theme == .manolo { self.startTapRipple(on: key) }
            self.trigger(key.spec)
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + viewModel.access.dwellTime, execute: work)
    }

    private func endDwell() {
        dwellWork?.cancel()
        dwellWork = nil
        if let dwellKey { cell(for: dwellKey).isDwelling = false }
        dwellKey = nil
    }

    private func rotateDisplay() {
        viewModel?.playButtonSound()
        guard !DisplayRotationManager.shared.toggle180Rotation() else { return }
        let alert = NSAlert()
        alert.messageText = "Display Rotation Not Supported"
        alert.informativeText = """
        Your display does not support programmatic rotation. This is common for built-in laptop \
        screens and some external monitors.

        You can try System Settings > Displays > Rotation, or a tool such as BetterDisplay.
        """
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open System Settings")
        if alert.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.displays") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Ripple

    private func startTapRipple(on key: PlacedKey) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        if viewModel?.reduceMotion == true {
            let cell = cell(for: key.id)
            cell.isGlowing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { cell.isGlowing = false }
            return
        }
        // Key height, not the pressed key's own size: the space bar ripples like any key.
        startRipple(at: key.center, keySize: max(grid.keySize, key.rect.height), tuning: .tap)
    }

    func triggerWideRipple(atWindowPoint point: CGPoint) {
        guard viewModel?.reduceMotion != true else { return }
        startRipple(at: CGPoint(x: point.x - originInWindow.x, y: point.y - originInWindow.y),
                    keySize: grid.keySize, tuning: .wide)
    }

    private func startRipple(at origin: CGPoint, keySize: CGFloat, tuning: RippleTuning) {
        field.add(Ripple(origin: origin, start: CACurrentMediaTime(), keySize: keySize, tuning: tuning))
        inputView?.startTicking()
    }

    /// Called once per display frame, only while a ripple is alive.
    func tick(now: TimeInterval) {
        field.removeFinished(now: now)
        for key in grid.keys {
            let offset = field.offset(at: key.center, now: now)
            let cell = cell(for: key.id)
            if cell.ripple != offset { cell.ripple = offset }   // still keys are never redrawn
        }
        rings = field.ripples.map { ripple in
            let progress = (now - ripple.start) / ripple.tuning.duration
            return RippleRing(center: ripple.origin,
                              radius: min(ripple.tuning.speed * CGFloat(now - ripple.start), ripple.radius),
                              opacity: 0.35 * pow(1 - progress, 2))
        }
        if field.isEmpty { inputView?.stopTicking() }
    }

    /// Leaves nothing half-displaced when the keyboard goes away mid-ripple.
    func stopRipples() {
        field.removeAll()
        tick(now: CACurrentMediaTime())
    }
}

extension KeySpec {
    /// Keys that show a bubble above the finger.
    var showsPreview: Bool {
        switch action {
        case .character, .text: return true
        default: return false
        }
    }
}

// MARK: – Surface view

struct KeySurface: View {
    let viewModel: KeyboardViewModel

    var body: some View {
        GeometryReader { geo in
            let layout = viewModel.activeLayout
            let grid = KeyGrid(.init(layout: layout, size: geo.size, touchLayer: viewModel.touchLayer,
                                     isSplit: viewModel.isSplitEnabled, extraRow: viewModel.extraRow))
            ZStack(alignment: .topLeading) {
                if viewModel.theme == .manolo { RippleRingLayer(controller: viewModel.surface) }

                if layout == .full {
                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 1, height: max(0, geo.size.height - 8))
                        .offset(x: geo.size.width - KeyGrid.numpadWidth(for: geo.size.width) - 9, y: 4)
                }

                ForEach(grid.keys) { key in
                    KeyCapView(key: key, cell: viewModel.surface.cell(for: key.id), viewModel: viewModel)
                        .position(key.center)
                        .transition(.opacity)
                }

                if viewModel.showsTouchAreas { TouchAreaOverlay(viewModel: viewModel, size: geo.size) }

                KeyInputLayer(controller: viewModel.surface, grid: grid)

                KeyPreviewBubble(controller: viewModel.surface, viewModel: viewModel)
            }
            .onChange(of: geo.frame(in: .global).origin, initial: true) { _, origin in
                viewModel.surface.originInWindow = origin
            }
        }
    }
}

private struct RippleRingLayer: View {
    let controller: KeySurfaceController

    var body: some View {
        let rings = controller.rings
        Canvas { context, _ in
            for ring in rings where ring.radius > 1 {
                let rect = CGRect(x: ring.center.x - ring.radius, y: ring.center.y - ring.radius,
                                  width: ring.radius * 2, height: ring.radius * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(.primary.opacity(ring.opacity * 0.35)), lineWidth: 7)
                context.stroke(Path(ellipseIn: rect), with: .color(.primary.opacity(ring.opacity)), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Debug view: colours every point by the key it would press right now.
private struct TouchAreaOverlay: View {
    let viewModel: KeyboardViewModel
    let size: CGSize

    var body: some View {
        let letters = viewModel.typing.letters     // redraw after every key
        Canvas { context, _ in
            guard letters != nil else { return }
            let step: CGFloat = 5
            for y in stride(from: 0, to: size.height, by: step) {
                for x in stride(from: 0, to: size.width, by: step) {
                    let middle = CGPoint(x: x + step / 2, y: y + step / 2)
                    guard let key = viewModel.surface.intendedKey(at: middle), let value = key.spec.primary.unicodeScalars.first?.value else { continue }
                    context.fill(Path(CGRect(x: x, y: y, width: step, height: step)),
                                 with: .color(Color(hue: Double(value * 37 % 100) / 100, saturation: 0.9, brightness: 0.9).opacity(0.35)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Fills up while the pointer rests on a key.
private struct DwellRing: View {
    let duration: Double
    @State private var progress = 0.0

    var body: some View {
        Circle()
            .trim(from: 0, to: progress)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(4)
            .onAppear { withAnimation(.linear(duration: duration)) { progress = 1 } }
    }
}

private struct KeyPreviewBubble: View {
    let controller: KeySurfaceController
    let viewModel: KeyboardViewModel

    var body: some View {
        if let key = controller.previewKey {
            let height = key.rect.height * 0.95
            Text(viewModel.label(for: key.spec))
                .font(.system(size: height * 0.55, weight: .medium, design: .rounded))
                .frame(width: max(key.rect.width, 44), height: height)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .position(x: key.rect.midX, y: key.rect.minY - height / 2 - 4)
                .allowsHitTesting(false)
        }
    }
}

// MARK: – One key (drawing only)

struct KeyCapView: View {
    let key: PlacedKey
    let cell: KeyCell
    let viewModel: KeyboardViewModel

    private var spec: KeySpec { key.spec }
    private var fontSize: CGFloat { min(max(key.rect.height * 0.38, 11), 34) }

    var body: some View {
        @Bindable var cell = cell
        label
            .frame(width: key.rect.width, height: key.rect.height)
            .modifier(KeyCapStyle(pressed: cell.isPressed, isActive: isActive, isLocked: isLocked, theme: viewModel.theme))
            .overlay {
                if cell.isGlowing {
                    RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.35))
                }
            }
            .overlay {
                if cell.isDwelling { DwellRing(duration: viewModel.access.dwellTime) }
                if viewModel.access.scanner.highlighted.contains(.key(key.id)) {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .opacity(cell.isDisabled ? 0.3 : 1)
            .scaleEffect(cell.ripple.scale)
            .offset(y: cell.ripple.lift)
            .popover(isPresented: $cell.isShowingAlternates) {
                if let characters = alternateCharacters[spec.primary.lowercased()] {
                    AlternateCharacterPicker(characters: characters.map { viewModel.isUpperCase && $0 != "ß" ? $0.uppercased() : $0 }) {
                        cell.isShowingAlternates = false
                        viewModel.pressText($0)
                        viewModel.typing.typed($0)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityName)
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { viewModel.surface.trigger(spec) }
    }

    private var accessibilityName: String {
        switch spec.action {
        case .shift:           return "Shift"
        case .capsLock:        return "Caps Lock"
        case .emojiPicker:     return "Emoji"
        case .displayRotation: return "Rotate display"
        case .fixed(51):       return "Delete"
        case .fixed(49):       return "Space"
        case .hideKeyboard:    return "Hide keyboard"
        case .fixed(36), .fixed(76): return "Return"
        case .fixed(123):      return "Left arrow"
        case .fixed(124):      return "Right arrow"
        case .fixed(125):      return "Down arrow"
        case .fixed(126):      return "Up arrow"
        default:               return viewModel.label(for: spec)
        }
    }

    private var foreground: Color {
        isLocked ? .orange : (isActive ? .accentColor : viewModel.theme.keyForeground)
    }

    private var label: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let symbol = spec.sfSymbol {
                    Image(systemName: symbol)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(foreground)
                } else if showsBothLabels {
                    VStack(spacing: key.rect.height * 0.02) {
                        Text(spec.secondary)
                            .font(.system(size: fontSize * 0.70, weight: .medium, design: .rounded))
                            .foregroundStyle(viewModel.theme.keyForeground.opacity(viewModel.isUpperCase ? 1 : 0.4))
                        Text(spec.primary)
                            .font(.system(size: fontSize, weight: viewModel.isUpperCase ? .regular : .semibold, design: .rounded))
                            .foregroundStyle(viewModel.theme.keyForeground.opacity(viewModel.isUpperCase ? 0.4 : 1))
                    }
                } else {
                    let text = viewModel.label(for: spec)
                    Text(text)
                        .font(.system(size: isWord(text) ? fontSize * 0.7 : fontSize, weight: text.count == 1 ? .regular : .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(foreground)
                        .shadow(color: .black.opacity(viewModel.theme.textShadow ? 0.5 : 0), radius: 2, x: 0, y: 1)
                }
            }
            if isLocked || isActive {
                Circle()
                    .fill(isLocked ? Color.orange : Color.accentColor)
                    .frame(width: 5, height: 5)
                    .padding(3)
            }
        }
    }

    /// "Shift" and friends are smaller than letters on the Tablet layout, as on Windows.
    private func isWord(_ text: String) -> Bool { text.count > 1 && viewModel.activeLayout == .tablet }

    private var showsBothLabels: Bool {
        if case .character = spec.action { return !spec.isLetter && spec.primary != spec.secondary }
        return false
    }

    private var isActive: Bool {
        switch spec.action {
        case .shift:                    return viewModel.heldModifiers.contains(.shift)
        case .capsLock:                 return viewModel.isCapsLockActive
        case .touchLayer(.letters):     return viewModel.activeLayout == .tablet   // Fn is on
        case .modifier(let modifier, _): return viewModel.heldModifiers.contains(modifier)
        default:                        return false
        }
    }

    private var isLocked: Bool {
        switch spec.action {
        case .shift:                    return viewModel.lockedModifiers.contains(.shift)
        case .capsLock:                 return viewModel.isCapsLockActive
        case .modifier(let modifier, _): return viewModel.lockedModifiers.contains(modifier)
        default:                        return false
        }
    }
}

extension KeyboardViewModel {
    func label(for spec: KeySpec) -> String {
        if case .character = spec.action { return isUpperCase ? spec.secondary : spec.primary }
        return spec.primary
    }
}

// MARK: – Input

struct KeyInputLayer: NSViewRepresentable {
    let controller: KeySurfaceController
    let grid: KeyGrid

    func makeNSView(context: Context) -> KeyInputView {
        let view = KeyInputView()
        view.controller = controller
        controller.inputView = view
        controller.grid = grid
        return view
    }

    func updateNSView(_ view: KeyInputView, context: Context) { controller.grid = grid }

    static func dismantleNSView(_ view: KeyInputView, coordinator: ()) { view.stopTicking() }
}

final class KeyInputView: NSView {
    weak var controller: KeySurfaceController?
    private var link: CADisplayLink?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    // The panel never becomes key, so the first click has to count.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Only keys take input; the gaps still drag the window when it is unlocked.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        return controller?.grid.key(at: local) == nil ? nil : self
    }

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) } else { controller?.pressBegan(at: location(event)) }
    }
    override func mouseDragged(with event: NSEvent) { controller?.pressMoved(to: location(event)) }
    override func mouseUp(with event: NSEvent) { controller?.pressEnded() }

    // MARK: Pointer (dwell)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // .activeAlways: the panel is never the key window.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { controller?.pointerMoved(to: location(event)) }
    override func mouseExited(with event: NSEvent) { controller?.pointerMoved(to: nil) }

    // MARK: Context menu

    private var menuKey: PlacedKey?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let controller, let key = controller.grid.key(at: location(event)) else { return nil }
        controller.pressCancelled()
        menuKey = key
        let menu = NSMenu()
        if case .character = key.spec.action {
            menu.addItem(withTitle: "Copy Character", action: #selector(copyCharacter), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Show Key Code", action: #selector(showKeyCode), keyEquivalent: "")
        menu.addItem(withTitle: controller.cell(for: key.id).isDisabled ? "Enable Key" : "Disable Key",
                     action: #selector(toggleDisabled), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        return menu
    }

    @objc private func copyCharacter() {
        guard let key = menuKey, let viewModel = controller?.viewModel else { return }
        ClipboardService.shared.copyToPasteboard(viewModel.label(for: key.spec))
    }

    @objc private func showKeyCode() {
        guard let key = menuKey else { return }
        let alert = NSAlert()
        alert.messageText = "Key Code Information"
        switch key.spec.action {
        case .character(let code), .fixed(let code), .modifier(_, let code), .shortcut(let code, _):
            alert.informativeText = "Key code for \(key.spec.primary.isEmpty ? "this key" : key.spec.primary) is \(code)"
        default:
            alert.informativeText = "This key has no single key code."
        }
        alert.runModal()
    }

    @objc private func toggleDisabled() {
        guard let key = menuKey, let cell = controller?.cell(for: key.id) else { return }
        cell.isDisabled.toggle()
    }

    // MARK: Display link

    func startTicking() {
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stopTicking() {
        link?.invalidate()
        link = nil
    }

    var isTicking: Bool { link != nil }

    @objc private func tick() { controller?.tick(now: CACurrentMediaTime()) }
}
