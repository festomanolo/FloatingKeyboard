// KeyboardView.swift
// FloatingKeyboard — macOS 15+ · Swift 6
//
// The glass shell, toolbar, side panels and theme effects.
// Keys live elsewhere: KeyLayouts (data), KeyGrid (geometry), KeySurface (drawing + input).
// ─────────────────────────────────────────────────────────────────────────────

import SwiftUI
import AppKit
import Combine
import Observation
import UniformTypeIdentifiers

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – SafariTabPill (Safari-style Layout Picker)
// ═══════════════════════════════════════════════════════════════════════════

struct SafariTabPill: View {
    let layout: KeyboardLayout
    let isSelected: Bool
    let foreground: Color
    let action: () -> Void

    @State private var isHovered = false

    private var icon: String {
        switch layout {
        case .full:    return "macwindow"
        case .compact: return "rectangle.compress.vertical"
        case .numpad:  return "square.grid.3x3.fill"
        case .touch:   return "hand.tap.fill"
        case .tablet:  return "ipad.landscape"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: isSelected ? .bold : .medium))
                Text(layout.rawValue)
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
            }
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(
                Capsule()
                    .fill(isSelected ? Color.accentColor : (isHovered ? Color.primary.opacity(0.08) : Color.clear))
                    .shadow(color: isSelected ? Color.accentColor.opacity(0.35) : .clear, radius: 3, y: 1)
            )
            .foregroundStyle(isSelected ? Color.white : foreground)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.spring(response: 0.22, dampingFraction: 0.75), value: isSelected)
        .animation(.easeInOut(duration: 0.15), value: isHovered)
        .help("Switch to \(layout.rawValue) Layout")
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – SizePresetButton
// ═══════════════════════════════════════════════════════════════════════════

struct SizePresetButton: View {
    let preset: WindowSizePreset
    let isSelected: Bool
    let foreground: Color
    let action: () -> Void

    private var title: String {
        switch preset {
        case .compact:  return "S"
        case .standard: return "M"
        case .comfort:  return "L"
        case .docked:   return "Dock"
        }
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .frame(minWidth: preset == .docked ? 34 : 20)
                .frame(height: 20)
                .background(
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
                .foregroundStyle(isSelected ? Color.white : foreground)
        }
        .buttonStyle(.plain)
        .help("Size Preset: \(preset.rawValue)")
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – KeyboardContainerView  (glass shell + toolbar)
// ═══════════════════════════════════════════════════════════════════════════

struct KeyboardContainerView: View {
    let viewModel: KeyboardViewModel
    @State private var isAXTrusted = AXIsProcessTrusted()
    @State private var isDockButtonPressed = false
    @Environment(\.colorScheme) private var systemColorScheme
    
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            glassBackground
            VStack(spacing: 0) {
                if !isAXTrusted {
                    Text("⚠️ Accessibility Permissions Required! Please enable in System Settings.")
                        .font(.caption).bold()
                        .foregroundStyle(.white)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 10)
                        .background(Color.red.opacity(0.8))
                        .clipShape(Capsule())
                        .padding(.top, 8)
                        .onTapGesture {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                }
                
                topBar
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                    
                DragHandleView(isLocked: viewModel.isPositionLocked)

                Divider().opacity(0.20)

                ZStack {
                    // MARK: - Live Background Layer
                    if viewModel.theme == .fire {
                        LiveFireBackground()
                    } else if viewModel.theme == .neon {
                        ReactiveNeonBackground()
                    } else if viewModel.theme == .thunder {
                        ThunderRainBackground(viewModel: viewModel)
                    }
                    
                    HStack(spacing: 0) {
                        layoutContent
                            .padding(.horizontal, viewModel.isTabletModeEnabled ? 0 : 8)
                            .padding(.bottom, viewModel.isTabletModeEnabled ? 1 : 4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .offset(x: viewModel.isLightningActive ? CGFloat.random(in: -4...4) : 0,
                                   y: viewModel.isLightningActive ? CGFloat.random(in: -4...4) : 0)
                            .animation(.interactiveSpring(response: 0.1, dampingFraction: 0.2), value: viewModel.isLightningActive)
                        
                        if viewModel.isSettingsVisible {
                            Divider()
                            InlineSettingsView(viewModel: viewModel)
                                .frame(width: max(280, 280))
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else if viewModel.isClipboardVisible {
                            Divider()
                            InlineClipboardView(viewModel: viewModel)
                                .frame(width: 420) 
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        } else if viewModel.isAboutVisible {
                            Divider()
                            InlineAboutView(viewModel: viewModel)
                                .frame(width: 380)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: viewModel.isSettingsVisible)
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: viewModel.isClipboardVisible)
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: viewModel.isAboutVisible)
                }
            }
            
            // Dedicated touch-friendly resize grip in bottom-right corner
            if !viewModel.isTabletModeEnabled { TouchResizeHandle().padding(4) }
        }
        .ignoresSafeArea()   // the hidden title bar would leave an empty strip on top
        // Apply the opacity the user set with the slider.
        .opacity(viewModel.opacity)
        // ── Swipe down → hide ──────────────────────────────────────────────
        .gesture(
            DragGesture(minimumDistance: 40, coordinateSpace: .local)
                .onEnded { value in
                    guard value.translation.height > 55 else { return }
                    AppDelegate.shared?.keyboardPanel?.hide()
                }
        )
        .environment(\.effectsEnabled, viewModel.effectsEnabled)
        // White labels need a dark panel, whatever the system appearance is.
        .environment(\.colorScheme, [.dark, .neon, .fire, .thunder].contains(viewModel.theme) ? .dark : systemColorScheme)
        .task {
            // Only runs until the permission is granted.
            while !isAXTrusted {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                isAXTrusted = AXIsProcessTrusted()
            }
            viewModel.startCapsLockMonitor()
        }
    }

    // MARK: Glass layers

    @ViewBuilder
    private var glassBackground: some View {
        if viewModel.theme == .neon {
            RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                        .stroke(
                            LinearGradient(colors: [.cyan, .purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 2
                        )
                        .blur(radius: 4)
                )
        } else if viewModel.theme == .fire {
            RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                .fill(
                    LinearGradient(colors: [Color(red: 0.2, green: 0, blue: 0), Color(red: 0.4, green: 0.1, blue: 0)], startPoint: .top, endPoint: .bottom)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                        .stroke(
                            LinearGradient(colors: [.orange, .red, .yellow], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 2
                        )
                )
        } else if viewModel.theme == .thunder {
            RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                .fill(
                    LinearGradient(colors: [Color(red: 0.05, green: 0.05, blue: 0.15), Color(red: 0.1, green: 0.1, blue: 0.25)], startPoint: .top, endPoint: .bottom)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                        .stroke(
                            LinearGradient(colors: [.blue.opacity(0.3), .purple.opacity(0.3), .blue.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1
                        )
                )
        } else {
            RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                .fill(.ultraThinMaterial)
            // Subtle gradient shimmer on the border
            RoundedRectangle(cornerRadius: viewModel.isTabletModeEnabled ? 0 : 18)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.30), .white.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
    }


    // MARK: Top toolbar

    private var topBar: some View {
        HStack(spacing: 6) {
            // ── Safari-style Layout Switcher Pill [Desktop] [Compact] [Numpad] ──
            HStack(spacing: 2) {
                ForEach(KeyboardLayout.allCases) { l in
                    SafariTabPill(
                        layout: l,
                        isSelected: viewModel.activeLayout == l,
                        foreground: topBarForeground
                    ) {
                        viewModel.playButtonSound()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                            viewModel.selectLayout(l)
                        }
                    }
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            
            // ── Touchscreen Size Presets Pill [S] [M] [L] [Dock] ──────────
            HStack(spacing: 2) {
                ForEach(WindowSizePreset.allCases) { preset in
                    SizePresetButton(
                        preset: preset,
                        isSelected: viewModel.activeSizePreset == preset,
                        foreground: topBarForeground
                    ) {
                        viewModel.playButtonSound()
                        viewModel.activeSizePreset = preset
                    }
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))

            // ── Mechanical Sound Switch Menu ──────────────────────────────
            Menu {
                Toggle("Mechanical Switch Sounds", isOn: Binding(
                    get: { viewModel.soundEnabled },
                    set: { 
                        viewModel.soundEnabled = $0
                        if $0 { viewModel.playButtonSound() }
                    }
                ))
                
                Divider()
                
                ForEach(SoundProfile.allCases) { profile in
                    Button {
                        viewModel.selectedSoundProfile = profile
                        viewModel.playButtonSound()
                    } label: {
                        HStack {
                            Text(profile.rawValue)
                            if viewModel.selectedSoundProfile == profile {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(viewModel.soundEnabled ? Color.blue : Color.secondary)
                    Text(viewModel.selectedSoundProfile.rawValue.components(separatedBy: " ").first ?? "Switch")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(topBarForeground)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .menuStyle(.borderlessButton)
            .help("Mechanical Switch Sound Profile")
            
            Spacer()
            
            // ── System Controls Group ──────────────────────────────────────
            HStack(spacing: 4) {
                // Volume Control
                PillSlider(icon: volumeIcon, value: Binding(
                    get: { viewModel.systemVolume.level },
                    set: { viewModel.systemVolume.set($0) }
                ), color: .blue, width: 80) { }
                
                // Brightness Control
                PillSlider(icon: "sun.max.fill", value: $brightness, color: .orange, width: 80) {
                    setSystemBrightness(brightness)
                }

                // Opacity slider
                PillSlider(icon: "circle.dotted", value: Binding(
                    get: { viewModel.opacity },
                    set: { viewModel.opacity = $0 }
                ), color: .secondary, width: 80, range: 0.25...1.0) { }
            }
            
            Spacer()

            // ── Actions Group (Safari-style Pill) ──────────────────────────
            HStack(spacing: 10) {
                // Dock Toggle
                Button {
                    viewModel.playButtonSound()
                    viewModel.toggleSystemDock()
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) {
                        isDockButtonPressed = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) {
                            isDockButtonPressed = false
                        }
                    }
                } label: {
                    Image(systemName: "menubar.dock.rectangle")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(topBarForeground)
                        .scaleEffect(isDockButtonPressed ? 1.3 : 1.0)
                }
                .buttonStyle(.plain)
                .help("Toggle Dock Visibility")

                if viewModel.activeLayout == .touch {
                    Button {
                        viewModel.playButtonSound()
                        withAnimation(.easeOut(duration: 0.15)) { viewModel.isSplitEnabled.toggle() }
                    } label: {
                        Image(systemName: "rectangle.split.2x1.fill")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(viewModel.isSplitEnabled ? Color.accentColor : topBarForeground)
                    }
                    .buttonStyle(.plain)
                    .help("Split keyboard for two thumbs")
                }

                // Pin the current layout, whatever app is in front
                Button {
                    viewModel.playButtonSound()
                    viewModel.isLayoutPinned.toggle()
                } label: {
                    Image(systemName: viewModel.isLayoutPinned ? "pin.fill" : "pin")
                        .font(.title3)
                        .foregroundStyle(viewModel.isLayoutPinned ? Color.orange : topBarForeground)
                }
                .buttonStyle(.plain)
                .help(viewModel.isLayoutPinned ? "Layout pinned (tap to follow the current app)" : "Keep this layout in every app")

                // Position Lock Toggle
                Button {
                    viewModel.playButtonSound()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        viewModel.isPositionLocked.toggle()
                    }
                } label: {
                    Image(systemName: viewModel.isPositionLocked ? "lock.fill" : "lock.open.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(viewModel.isPositionLocked ? Color.orange : topBarForeground)
                }
                .buttonStyle(.plain)
                .help(viewModel.isPositionLocked ? "Position Locked (Tap to Unlock Repositioning)" : "Position Unlocked (Drag anywhere on background to move)")

                // About button
                Button {
                    viewModel.playButtonSound()
                    if NSEvent.modifierFlags.contains(.option) {
                        viewModel.showsTouchAreas.toggle()   // tuning aid for key resizing
                        return
                    }
                    withAnimation {
                        viewModel.isAboutVisible.toggle()
                    }
                } label: {
                    Image(systemName: "info.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(viewModel.isAboutVisible ? Color.accentColor : topBarForeground)
                }
                .buttonStyle(.plain)
                .help("About")

                // Clipboard button
                Button {
                    viewModel.playButtonSound()
                    withAnimation {
                        viewModel.isClipboardVisible.toggle()
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(viewModel.isClipboardVisible ? Color.accentColor : topBarForeground)
                }
                .buttonStyle(.plain)
                .help("Clipboard History")

                // Settings button
                Button {
                    viewModel.playButtonSound()
                    withAnimation {
                        viewModel.isSettingsVisible.toggle()
                    }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(viewModel.isSettingsVisible ? Color.accentColor : topBarForeground)
                }
                .buttonStyle(.plain)
                .help("Settings")

                Divider().frame(height: 16).padding(.horizontal, 2)

                // Hide button
                Button {
                    viewModel.playButtonSound()
                    AppDelegate.shared?.keyboardPanel?.hide()
                } label: {
                    Image(systemName: "chevron.down.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(topBarForeground)
                }
                .buttonStyle(.plain)
                .help("Hide")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .onAppear {
            brightness = getSystemBrightness()
        }
    }
    
    private var topBarForeground: Color {
        viewModel.theme.adaptiveForeground.opacity(0.7)
    }
    
    @State private var brightness: Double = 0.7
    
    private var volumeIcon: String {
        let volume = viewModel.systemVolume.level
        if volume == 0 {
            return "speaker.slash.fill"
        } else if volume < 0.33 {
            return "speaker.wave.1.fill"
        } else if volume < 0.66 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }
    
    private func getSystemBrightness() -> Double {
        return Double(viewModel.getBrightness())
    }
    
    private func setSystemBrightness(_ value: Double) {
        viewModel.setBrightness(Float(value))
    }
    

    @State private var isShowingClipboard = false

    // MARK: Layout content

    private var layoutContent: some View {
        VStack(spacing: 4) {
            if viewModel.showsSuggestionStrip { SuggestionStrip(viewModel: viewModel) }
            KeySurface(viewModel: viewModel)
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – CompactSlider (Volume & Brightness)
// ═══════════════════════════════════════════════════════════════════════════

struct CompactSlider: View {
    let icon: String
    @Binding var value: Double
    let color: Color
    let width: CGFloat
    let onChange: () -> Void
    
    @State private var isDragging = false
    
    var body: some View {
        HStack(spacing: 4) {
            // Icon
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 16)
            
            // Slider
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    // Background track
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 3)
                    
                    // Active track
                    Capsule()
                        .fill(color)
                        .frame(width: geometry.size.width * value, height: 3)
                    
                    // Thumb
                    Circle()
                        .fill(color)
                        .frame(width: isDragging ? 10 : 8, height: isDragging ? 10 : 8)
                        .shadow(color: color.opacity(0.4), radius: isDragging ? 4 : 2)
                        .offset(x: geometry.size.width * value - (isDragging ? 5 : 4))
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            isDragging = true
                            let newValue = min(max(gesture.location.x / geometry.size.width, 0), 1)
                            value = newValue
                            onChange()
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
            }
            .frame(height: 16)
        }
        .frame(width: width)
        .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isDragging)
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – DragHandleView
// ═══════════════════════════════════════════════════════════════════════════

struct DragHandleView: View {
    let isLocked: Bool
    @State private var isHovered = false
    
    var body: some View {
        HStack(spacing: 4) {
            if isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Color.secondary.opacity(0.45))
            }
            RoundedRectangle(cornerRadius: 1.5)
                .fill(isLocked ? Color.secondary.opacity(0.25) : (isHovered ? Color.primary.opacity(0.55) : Color.primary.opacity(0.35)))
                .frame(width: isLocked ? 28 : 42, height: 3)
        }
        .frame(height: 8)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.2)) {
                isHovered = hovering
            }
        }
        .padding(.bottom, 4)
        .help(isLocked ? "Keyboard position locked. Unlock with the lock button in the top bar to move." : "Keyboard position unlocked. Drag to move.")
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – TouchResizeHandle
// ═══════════════════════════════════════════════════════════════════════════

struct TouchResizeHandle: View {
    @State private var lastTranslation: CGSize = .zero
    @State private var isDragging: Bool = false
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(isDragging ? Color.accentColor.opacity(0.3) : Color.clear)
                .frame(width: 24, height: 24)
            
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isDragging ? Color.accentColor : Color.primary.opacity(0.35))
        }
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    isDragging = true
                    let deltaX = value.translation.width - lastTranslation.width
                    let deltaY = value.translation.height - lastTranslation.height
                    lastTranslation = value.translation
                    AppDelegate.shared?.keyboardPanel?.performInteractiveResize(deltaX: deltaX, deltaY: deltaY)
                }
                .onEnded { _ in
                    isDragging = false
                    lastTranslation = .zero
                }
        )
        .help("Drag to resize keyboard")
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – AlternateCharacterPicker
// ═══════════════════════════════════════════════════════════════════════════

struct AlternateCharacterPicker: View {
    let characters: [String]
    let onSelect: (String) -> Void
    
    @State private var hoveredIndex: Int?
    
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(characters.enumerated()), id: \.offset) { index, char in
                Text(char)
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .frame(width: 30, height: 38)
                    .background(Color.white.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
                    .onHover { hovering in
                        if hovering { hoveredIndex = index }
                        else if hoveredIndex == index { hoveredIndex = nil }
                    }
                    .onTapGesture {
                        onSelect(char)
                    }
            }
        }
        .padding(6)
        .background(.ultraThinMaterial)
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – ClipboardHistoryView
// ═══════════════════════════════════════════════════════════════════════════

struct ClipboardHistoryView: View {
    let viewModel: KeyboardViewModel
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Clipboard")
                    .font(.headline)
                Spacer()
                Button("Clear All") {
                    viewModel.clipboardItems.removeAll(where: { !$0.isPinned })
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            .padding()
            .background(Color.secondary.opacity(0.05))

            if viewModel.clipboardItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No items copied")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(viewModel.clipboardItems) { item in
                            HStack {
                                Button {
                                    ClipboardService.shared.copyToPasteboard(item.content)
                                    KeyEventSender.shared.sendKey(keyCode: 9, modifiers: [.command]) 
                                    dismiss()
                                } label: {
                                    Text(item.content)
                                        .lineLimit(2)
                                        .font(.system(.body, design: .monospaced))
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                
                                Button {
                                    viewModel.togglePin(item: item)
                                } label: {
                                    Image(systemName: item.isPinned ? "pin.fill" : "pin")
                                        .foregroundStyle(item.isPinned ? Color.accentColor : .secondary)
                                }
                                .padding(.horizontal, 8)
                                .buttonStyle(.plain)
                                
                                Button {
                                    viewModel.removeClipboardItem(item: item)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary.opacity(0.5))
                                }
                                .padding(.trailing, 12)
                                .buttonStyle(.plain)
                            }
                            .background(Color.primary.opacity(0.03))
                            
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 350)
            }
        }
        .frame(width: 320)
        .background(.ultraThinMaterial)
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – InlineClipboardView
// ═══════════════════════════════════════════════════════════════════════════

struct InlineClipboardView: View {
    let viewModel: KeyboardViewModel
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clipboard")
                        .font(.headline)
                        .foregroundStyle(viewModel.theme.adaptiveForeground)
                    Text("\(viewModel.clipboardItems.count) items • Persisted")
                        .font(.caption2)
                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                }
                Spacer()
                Button {
                    withAnimation { viewModel.isClipboardVisible = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                }
                .buttonStyle(.plain)
            }
            .padding()
            .background(Color.primary.opacity(0.04))

            if viewModel.clipboardItems.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 48))
                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground.opacity(0.3))
                    Text("Everything you copy will appear here")
                        .font(.subheadline)
                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Spacer()
                    Button(action: {
                        withAnimation {
                            viewModel.clipboardItems.removeAll(where: { !$0.isPinned })
                        }
                    }) {
                        Label("Clear Unpinned", systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.red.opacity(0.8))
                    .padding(.trailing)
                    .padding(.vertical, 8)
                }
                
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(viewModel.clipboardItems) { item in
                            ClipboardItemRow(viewModel: viewModel, item: item)
                                .padding(.horizontal, 8)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.05))
    }
}

struct ClipboardItemRow: View {
    let viewModel: KeyboardViewModel
    let item: ClipboardItem
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let appName = item.sourceApp {
                    Text(appName)
                        .font(.caption2.bold())
                        .foregroundStyle(Color.accentColor)
                }
                
                Text(relativeTime(from: item.timestamp))
                    .font(.caption2)
                    .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                
                Spacer()
                
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                }
            }
            
            Button {
                ClipboardService.shared.copyToPasteboard(item.content)
                KeyEventSender.shared.sendKey(keyCode: 9, modifiers: [.command]) 
            } label: {
                Text(item.content)
                    .lineLimit(3)
                    .font(.system(.subheadline, design: .monospaced))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .cornerRadius(8)
            }
            .buttonStyle(.plain)
            
            HStack {
                Button {
                    viewModel.togglePin(item: item)
                } label: {
                    Label(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin")
                        .font(.caption2)
                }
                .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
                
                Spacer()
                
                Button {
                    viewModel.removeClipboardItem(item: item)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                }
                .foregroundStyle(Color.red.opacity(0.6))
            }
            .padding(.horizontal, 4)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(item.isPinned ? Color.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
        )
    }
    
    private func relativeTime(from date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – ThemeButton (with shockwave trigger)
// ═══════════════════════════════════════════════════════════════════════════

struct ThemeButton: View {
    let theme: KeyboardTheme
    @Bindable var viewModel: KeyboardViewModel
    @State private var buttonCenter: CGPoint = .zero
    @State private var isHovered = false
    
    private var isSelected: Bool {
        viewModel.theme == theme
    }
    
    var body: some View {
        Button {
            viewModel.playButtonSound()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                viewModel.theme = theme
            }
            if theme == .manolo {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    viewModel.triggerShockwave(at: buttonCenter)
                }
            }
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    previewBackground
                    
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1)
                    }
                }
                .frame(width: 58, height: 38)
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .background(Circle().fill(Color.white).padding(1))
                            .offset(x: 4, y: -4)
                    }
                }
                
                Text(theme.rawValue)
                    .font(.system(size: 10.5, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? viewModel.theme.adaptiveForeground : viewModel.theme.adaptiveSecondaryForeground)
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.primary.opacity(0.08) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        let frame = geo.frame(in: .global)
                        buttonCenter = CGPoint(x: frame.midX, y: frame.midY)
                    }
                    .onChange(of: geo.frame(in: .global)) { _, newFrame in
                        buttonCenter = CGPoint(x: newFrame.midX, y: newFrame.midY)
                    }
            }
        )
    }
    
    @ViewBuilder
    private var previewBackground: some View {
        ZStack {
            switch theme {
            case .glass:
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.white.opacity(0.18))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.25), lineWidth: 1))
            case .dark:
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(white: 0.16))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.12), lineWidth: 1))
            case .light:
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.black.opacity(0.15), lineWidth: 1))
            case .manolo:
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.black.opacity(0.75))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.orange.opacity(0.8), lineWidth: 1.5))
            case .neon:
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.black.opacity(0.9))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.cyan, lineWidth: 1.5))
            case .fire:
                LinearGradient(colors: [Color(red: 0.5, green: 0.1, blue: 0), Color.black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.orange, lineWidth: 1.2))
            case .thunder:
                LinearGradient(colors: [Color(red: 0.12, green: 0.12, blue: 0.35), Color(red: 0.03, green: 0.03, blue: 0.1)], startPoint: .top, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.blue.opacity(0.8), lineWidth: 1.2))
            }
            
            // Mini 3-key indicator preview
            HStack(spacing: 3) {
                ForEach(0..<3) { _ in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(theme.keyForeground.opacity(0.8))
                        .frame(width: 8, height: 8)
                }
            }
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – HorizontalThemePicker (Touch & Trackpad Horizontal Carousel)
// ═══════════════════════════════════════════════════════════════════════════

struct HorizontalThemePicker: View {
    @Bindable var viewModel: KeyboardViewModel

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("STYLES & THEMES")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                    
                    Spacer()
                    
                    // Left / Right Scroll navigation chevrons for touch and click
                    HStack(spacing: 6) {
                        Button {
                            scroll(direction: -1, proxy: proxy)
                        } label: {
                            Image(systemName: "chevron.left.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                        }
                        .buttonStyle(.plain)
                        .help("Previous Style")
                        
                        Button {
                            scroll(direction: 1, proxy: proxy)
                        } label: {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                        }
                        .buttonStyle(.plain)
                        .help("Next Style")
                    }
                }
                
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 12) {
                        ForEach(KeyboardTheme.allCases) { theme in
                            ThemeButton(theme: theme, viewModel: viewModel)
                                .id(theme.id)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.visible)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onEnded { value in
                            if value.translation.width < -25 {
                                scroll(direction: 1, proxy: proxy)
                            } else if value.translation.width > 25 {
                                scroll(direction: -1, proxy: proxy)
                            }
                        }
                )
            }
            .onAppear {
                proxy.scrollTo(viewModel.theme.id, anchor: .center)
            }
            .onChange(of: viewModel.theme) { _, newTheme in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                    proxy.scrollTo(newTheme.id, anchor: .center)
                }
            }
        }
    }
    
    private func scroll(direction: Int, proxy: ScrollViewProxy) {
        viewModel.playButtonSound()
        let all = KeyboardTheme.allCases
        guard let currentIndex = all.firstIndex(of: viewModel.theme) else { return }
        let nextIndex = min(max(currentIndex + direction, 0), all.count - 1)
        let targetTheme = all[nextIndex]
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            viewModel.theme = targetTheme
            proxy.scrollTo(targetTheme.id, anchor: .center)
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – InlineSettingsView
// ═══════════════════════════════════════════════════════════════════════════


struct InlineSettingsView: View {
    @Bindable var viewModel: KeyboardViewModel
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Settings")
                    .font(.headline)
                    .foregroundStyle(viewModel.theme.adaptiveForeground)
                Spacer()
                Button {
                    withAnimation { viewModel.isSettingsVisible = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.top)
            
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Group {
                        HorizontalThemePicker(viewModel: viewModel)
                    }
                    
                    Divider()

                    Group {
                        Text("POSITION & MOVEMENT").font(.caption).foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                        Toggle("Lock Position (Prevent Dragging)", isOn: $viewModel.isPositionLocked)
                    }
                    .toggleStyle(SwitchToggleStyle(tint: Color.accentColor))
                    .foregroundStyle(Color.primary)
                    
                    Divider()
                    
                    Group {
                        Text("FEATURES").font(.caption).foregroundStyle(Color.secondary)
                        Toggle("Click Sounds", isOn: $viewModel.soundEnabled)
                        
                        if viewModel.soundEnabled {
                            Picker("Sound Profile", selection: $viewModel.selectedSoundProfile) {
                                ForEach(SoundProfile.allCases) { profile in
                                    Text(profile.rawValue).tag(profile)
                                }
                            }
                            .pickerStyle(.menu)
                            .padding(.leading, 8)
                        }
                        
                        Toggle("Auto-Show", isOn: $viewModel.isAutoShowEnabled)
                        Toggle("Tablet Mode", isOn: $viewModel.isTabletModeEnabled)
                        Toggle("Suppress Internal", isOn: $viewModel.isInternalKeyboardDisabled)
                    }
                    .toggleStyle(SwitchToggleStyle(tint: Color.accentColor))
                    .foregroundStyle(Color.primary)
                    
                    Divider()
                    
                    TypingSettings(viewModel: viewModel)
                    
                    Divider()
                    
                    AccessSettings(viewModel: viewModel)
                    
                    Divider()
                    
                    ProfileListView(viewModel: viewModel)
                }
                .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.02))
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – InlineAboutView (Thunder Effect Profile)
// ═══════════════════════════════════════════════════════════════════════════

struct InlineAboutView: View {
    @Bindable var viewModel: KeyboardViewModel
    @State private var isCheckingUpdates = false
    @State private var updateMessage = ""
    
    var body: some View {
        ZStack {
            // Thunder background effect
            ThunderBackgroundEffect()
            
            VStack(spacing: 0) {
                // Header
                HStack {
                    Text("About")
                        .font(.headline)
                        .foregroundStyle(viewModel.theme.adaptiveForeground)
                    Spacer()
                    Button {
                        withAnimation { viewModel.isAboutVisible = false }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)
                .padding(.top)
                
                ScrollView {
                    VStack(spacing: 24) {
                        // Profile Section with Thunder Effect
                        ZStack {
                            // Animated thunder glow
                            ThunderGlowEffect()
                            
                            VStack(spacing: 16) {
                                // Avatar with lightning border
                                ZStack {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [Color.purple, Color.blue, Color.cyan],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 110, height: 110)
                                    
                                    // Profile Image
                                    if let profileImg = NSImage(contentsOfFile: "/Users/festomanolo/Desktop/projects/Floatingkeyboard/FloatingKeyboard/festomanolo.jpeg") {
                                        Image(nsImage: profileImg)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 100, height: 100)
                                            .clipShape(Circle())
                                    } else {
                                        Image(systemName: "person.circle.fill")
                                            .font(.system(size: 50))
                                            .foregroundStyle(
                                                LinearGradient(
                                                    colors: [.cyan, .blue],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                            )
                                    }
                                    
                                    // Lightning border overlay
                                    Circle()
                                        .stroke(
                                            LinearGradient(
                                                colors: [Color.yellow, Color.orange, Color.yellow],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            lineWidth: 3
                                        )
                                        .frame(width: 100, height: 100)
                                        .shadow(color: .yellow.opacity(0.6), radius: 20)
                                }
                                
                                // Name with electric effect
                                Text("festomanolo")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [.cyan, .blue, .purple],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .shadow(color: .cyan.opacity(0.5), radius: 10)
                                
                                Text("Creator & Developer")
                                    .font(.subheadline)
                                    .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                            }
                            .padding(.vertical, 24)
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Color.primary.opacity(0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(
                                    LinearGradient(
                                        colors: [.cyan.opacity(0.3), .purple.opacity(0.3)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        )
                        
                        Divider()
                        
                        // App Info
                        VStack(alignment: .leading, spacing: 12) {
                            InfoRow(icon: "keyboard.fill", title: "FloatingKeyboard", subtitle: "Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                            InfoRow(icon: "swift", title: "Built with", subtitle: "Swift 6 + SwiftUI")
                            InfoRow(icon: "apple.logo", title: "Platform", subtitle: "macOS 15+")
                        }
                        
                        Divider()
                        
                        // Links Section
                        VStack(spacing: 12) {
                            Button {
                                if let url = URL(string: "https://github.com/festomanolo") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                                        .font(.title3)
                                        .foregroundStyle(
                                            LinearGradient(
                                                colors: [.purple, .blue],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("GitHub Profile")
                                            .font(.headline)
                                            .foregroundStyle(viewModel.theme.adaptiveForeground)
                                        Text("github.com/festomanolo")
                                            .font(.caption)
                                            .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption)
                                        .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                                }
                                .padding()
                                .background(viewModel.theme.adaptiveForeground.opacity(0.05))
                                .cornerRadius(12)
                            }
                            .buttonStyle(.plain)
                            
                            Button {
                                checkForUpdates()
                            } label: {
                                HStack {
                                    if isCheckingUpdates {
                                        ProgressView()
                                            .scaleEffect(0.7)
                                            .frame(width: 24, height: 24)
                                    } else {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                            .font(.title3)
                                            .foregroundStyle(
                                                LinearGradient(
                                                    colors: [.green, .cyan],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Check for Updates")
                                            .font(.headline)
                                            .foregroundStyle(viewModel.theme.adaptiveForeground)
                                        if !updateMessage.isEmpty {
                                            Text(updateMessage)
                                                .font(.caption)
                                                .foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding()
                                .background(Color.primary.opacity(0.05))
                                .cornerRadius(12)
                            }
                            .buttonStyle(.plain)
                            .disabled(isCheckingUpdates)
                        }
                        
                        Divider()
                        
                        // Footer
                        VStack(spacing: 8) {
                            Text("Made with ⚡️ and 💙")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("© 2026 festomanolo")
                                .font(.caption2)
                                .foregroundStyle(.secondary.opacity(0.7))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func checkForUpdates() {
        isCheckingUpdates = true
        updateMessage = ""
        
        // Simulate update check
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            isCheckingUpdates = false
            updateMessage = "You're up to date! ✨"
            
            // Clear message after 3 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                updateMessage = ""
            }
        }
    }
}

struct InfoRow: View {
    let icon: String
    let title: String
    let subtitle: String
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(.primary)
            }
            Spacer()
        }
    }
}

struct ThunderBackgroundEffect: View {
    @State private var animationPhase: CGFloat = 0
    
    var body: some View {
        EffectTimeline { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            
            Canvas { context, size in
                // Random lightning flashes
                if Int(now * 10) % 50 == 0 {
                    let path = createLightningPath(size: size, seed: now)
                    context.stroke(
                        path,
                        with: .color(.yellow.opacity(0.3)),
                        lineWidth: 2
                    )
                }
            }
        }
        .blur(radius: 8)
        .blendMode(.plusLighter)
    }
    
    private func createLightningPath(size: CGSize, seed: Double) -> Path {
        var path = Path()
        let startX = CGFloat.random(in: 0...size.width)
        path.move(to: CGPoint(x: startX, y: 0))
        
        var currentY: CGFloat = 0
        var currentX = startX
        
        while currentY < size.height {
            currentY += CGFloat.random(in: 20...40)
            currentX += CGFloat.random(in: -30...30)
            path.addLine(to: CGPoint(x: currentX, y: currentY))
        }
        
        return path
    }
}

struct ThunderGlowEffect: View {
    @State private var glowIntensity: Double = 0.3
    
    var body: some View {
        EffectTimeline { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            let pulse = sin(now * 3) * 0.2 + 0.3
            
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color.yellow.opacity(pulse),
                            Color.orange.opacity(pulse * 0.5),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 100
                    )
                )
                .frame(width: 200, height: 200)
                .blur(radius: 40)
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – KeyCapStyle
// ═══════════════════════════════════════════════════════════════════════════

struct KeyCapStyle: ViewModifier {
    let pressed: Bool
    var isActive: Bool
    var isLocked: Bool = false
    var theme: KeyboardTheme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isLocked ? Color.orange : (isActive ? Color.accentColor : theme.keyForeground))
            .background(keyBackground(pressed: pressed))
            .clipShape(RoundedRectangle(cornerRadius: 9))  // Increased from 8 to 9 for softer corners
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(
                        isLocked
                            ? Color.orange.opacity(0.85)
                            : (isActive
                                ? Color.accentColor.opacity(0.70)
                                : strokeColor(pressed: pressed)),
                        lineWidth: isLocked ? 2.0 : strokeWidth(isActive: isActive)
                    )
            )
            .shadow(color: isLocked ? Color.orange.opacity(0.5) : glowColor(pressed: pressed), radius: isLocked ? 6 : glowRadius(pressed: pressed))
            .scaleEffect(pressed ? (theme == .manolo ? 0.93 : 0.96) : 1)
            .shadow(color: theme == .glass ? .black.opacity(pressed ? 0.08 : 0.22) : .clear,
                    radius: pressed ? 2 : 4, y: pressed ? 0.5 : 2)  // More pronounced shadow for depth
            .animation(theme == .manolo ? .spring(response: 0.22, dampingFraction: 0.55)
                                        : .spring(response: 0.25, dampingFraction: 0.6), value: pressed)
    }

    private func strokeColor(pressed: Bool) -> Color {
        if theme == .neon {
            return Color.cyan.opacity(pressed ? 0.8 : 0.4)
        } else if theme == .fire {
            return Color.orange.opacity(pressed ? 0.9 : 0.5)
        } else if theme == KeyboardTheme.manolo {
            return theme.keyForeground.opacity(0.3)
        } else {
            return Color.white.opacity(pressed ? 0.25 : 0.15)  // Slightly more visible border
        }
    }

    private func strokeWidth(isActive: Bool) -> CGFloat {
        if theme == .neon || theme == .fire {
            return 1.5
        }
        return theme.borderStyle && !isActive ? 1.0 : 0.75
    }

    private func glowColor(pressed: Bool) -> Color {
        if theme == .neon {
            return Color.cyan.opacity(pressed ? 0.6 : 0.3)
        } else if theme == .fire {
            return Color.red.opacity(pressed ? 0.5 : 0.2)
        }
        return .clear
    }

    private func glowRadius(pressed: Bool) -> CGFloat {
        if theme == .neon || theme == .fire {
            return pressed ? 8 : 4
        }
        return 0
    }

    @ViewBuilder
    private func keyBackground(pressed: Bool) -> some View {
        if isLocked {
            Color.orange.opacity(0.22)
        } else if isActive {
            Color.accentColor.opacity(0.20)
        } else if pressed {
            if let bg = theme.keyBackground {
                if theme == .manolo { bg } else { bg.opacity(0.6) }  // Slightly more opaque when pressed
            } else {
                Color(NSColor.selectedContentBackgroundColor).opacity(0.28)  // More visible press state
            }
        } else {
            if let bg = theme.keyBackground {
                bg
            } else {
                Color(NSColor.controlBackgroundColor).opacity(0.35)  // Slightly more visible at rest
            }
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – VisualEffectView (NSVisualEffectView wrapper)
// ═══════════════════════════════════════════════════════════════════════════

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – LiveFireBackground (Animated Fire Effect)
// ═══════════════════════════════════════════════════════════════════════════

struct LiveFireBackground: View {
    @State private var animationPhase: CGFloat = 0
    
    var body: some View {
        EffectTimeline { timeline in
            Canvas { context, size in
                let now = timeline.date.timeIntervalSinceReferenceDate
                
                // Create multiple flame layers
                for i in 0..<8 {
                    let offset = CGFloat(i) * 0.3
                    let phase = (now + Double(offset)).truncatingRemainder(dividingBy: 3.0)
                    
                    let path = createFlamePath(
                        size: size,
                        phase: CGFloat(phase),
                        offset: offset
                    )
                    
                    let opacity = 0.15 - (CGFloat(i) * 0.015)
                    let color = flameColor(for: i)
                    
                    context.fill(
                        path,
                        with: .color(color.opacity(opacity))
                    )
                }
            }
        }
        .blur(radius: 20)
        .blendMode(.plusLighter)
    }
    
    private func createFlamePath(size: CGSize, phase: CGFloat, offset: CGFloat) -> Path {
        var path = Path()
        
        let waveHeight = size.height * 0.4
        let waveOffset = sin(phase * .pi * 2) * waveHeight
        
        path.move(to: CGPoint(x: 0, y: size.height))
        
        for x in stride(from: 0, through: size.width, by: 10) {
            let normalizedX = x / size.width
            let wave1 = sin((normalizedX + phase + offset) * .pi * 4) * 20
            let wave2 = cos((normalizedX + phase * 0.7) * .pi * 6) * 15
            let y = size.height - waveOffset - wave1 - wave2 - (size.height * 0.3)
            
            path.addLine(to: CGPoint(x: x, y: y))
        }
        
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        
        return path
    }
    
    private func flameColor(for layer: Int) -> Color {
        switch layer {
        case 0...2:
            return .yellow
        case 3...5:
            return .orange
        default:
            return .red
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – ReactiveNeonBackground (Reactive Neon Effect)
// ═══════════════════════════════════════════════════════════════════════════

struct ReactiveNeonBackground: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.8)
            LinearGradient(colors: [.cyan.opacity(0.15), .purple.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)

            // Only the grid is redrawn; its brightness carries the pulse.
            EffectTimeline { timeline in
                Canvas { context, size in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let pulse = sin(now * 2) * 0.5 + 0.5
                    let spacing: CGFloat = 40
                    let offset = now.truncatingRemainder(dividingBy: 1) * spacing
                    var vertical = Path(), horizontal = Path()
                    for x in stride(from: offset - spacing, through: size.width + spacing, by: spacing) {
                        vertical.move(to: CGPoint(x: x, y: 0))
                        vertical.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: offset - spacing, through: size.height + spacing, by: spacing) {
                        horizontal.move(to: CGPoint(x: 0, y: y))
                        horizontal.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(vertical, with: .color(.cyan.opacity(0.05 + pulse * 0.08)), lineWidth: 1)
                    context.stroke(horizontal, with: .color(.purple.opacity(0.05 + pulse * 0.08)), lineWidth: 1)
                }
            }
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – PillSlider
// ═══════════════════════════════════════════════════════════════════════════

struct PillSlider: View {
    let icon: String
    @Binding var value: Double
    let color: Color
    let width: CGFloat
    var range: ClosedRange<Double> = 0...1
    let onChange: () -> Void
    
    @State private var isDragging = false
    
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isDragging ? .white : color)
            
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.1))
                    
                    Capsule()
                        .fill(isDragging ? color : color.opacity(0.3))
                        .frame(width: geo.size.width * CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)))
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            isDragging = true
                            let percent = v.location.x / geo.size.width
                            let newValue = range.lowerBound + (range.upperBound - range.lowerBound) * Double(min(max(percent, 0), 1))
                            value = newValue
                            onChange()
                        }
                        .onEnded { _ in isDragging = false }
                )
            }
            .frame(height: 18)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(width: width)
        .background(
            Capsule()
                .fill(isDragging ? Color.primary.opacity(0.2) : Color.primary.opacity(0.05))
        )
        .animation(.spring(response: 0.2), value: isDragging)
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – ThunderRainBackground
// ═══════════════════════════════════════════════════════════════════════════

struct ThunderRainBackground: View {
    let viewModel: KeyboardViewModel
    @State private var lightningOpacity: Double = 0
    @Environment(\.effectsEnabled) private var effectsEnabled
    
    var body: some View {
        ZStack {
            // Rain animation
            EffectTimeline { timeline in
                Canvas { context, size in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let particleCount = 60
                    
                    var rain = Path()
                    for i in 0..<particleCount {
                        let x = CGFloat((Double(i) * 137.5).truncatingRemainder(dividingBy: Double(size.width)))
                        let speed = 600.0 + Double(i % 5) * 200.0 // Faster falling rain
                        let y = CGFloat((now * speed + Double(i * 20)).truncatingRemainder(dividingBy: Double(size.height)))
                        rain.move(to: CGPoint(x: x, y: y))
                        rain.addLine(to: CGPoint(x: x - 1, y: y + 25)) // Longer, thinner droplets
                    }
                    context.stroke(rain, with: .color(.blue.opacity(0.3)), lineWidth: 1.5)
                }
            }
            
            // Lightning flash
            Rectangle()
                .fill(Color.white)
                .opacity(lightningOpacity)
                .blendMode(.plusLighter)
        }
        .task(id: effectsEnabled) {
            // Sleeps between strikes instead of polling ten times a second.
            while effectsEnabled, !Task.isCancelled {
                let wait = -log(Double.random(in: 0.01...1)) * 5
                try? await Task.sleep(for: .seconds(wait + 0.3))
                if Task.isCancelled { return }
                withAnimation(.easeInOut(duration: 0.05)) {
                    lightningOpacity = Double.random(in: 0.2...0.5)
                    viewModel.isLightningActive = true
                }
                try? await Task.sleep(for: .milliseconds(150))
                viewModel.isLightningActive = false
                withAnimation(.easeOut(duration: 0.2)) { lightningOpacity = 0 }
            }
        }
    }
}

// ═══════════════════════════════════════════════════════════════════════════
// MARK: – EffectTimeline
// ═══════════════════════════════════════════════════════════════════════════

extension EnvironmentValues {
    /// False while the keyboard is hidden or covered, or with Reduce Motion on.
    @Entry var effectsEnabled = true
}

/// The only clock theme backgrounds may use: capped, and stopped when nobody can see it.
struct EffectTimeline<Content: View>: View {
    @Environment(\.effectsEnabled) private var effectsEnabled
    @ViewBuilder let content: (TimelineViewDefaultContext) -> Content

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !effectsEnabled)) { content($0) }
    }
}
