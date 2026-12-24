// SetupWindow.swift
// The first launch: gets the app into Applications and the Accessibility switch turned on,
// then says how the keyboard is used. Doesn't appear again once the switch is on.

import AppKit
import SwiftUI

enum SetupStep: Equatable {
    /// Opened straight from the disk image. A permission given there is lost when the image is ejected.
    case moveToApplications
    case allowAccessibility
    case ready

    static func current(isOnDiskImage: Bool, isTrusted: Bool) -> SetupStep {
        if isOnDiskImage { return .moveToApplications }
        return isTrusted ? .ready : .allowAccessibility
    }

    /// Disk images are read-only, and so is the hidden place macOS runs quarantined apps from.
    static var isOnDiskImage: Bool {
        (try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }
}

@MainActor
final class SetupWindowManager: NSObject, NSWindowDelegate {
    static let shared = SetupWindowManager()
    private var window: NSWindow?

    /// `viewModel` is nil when the app can't be used from where it is.
    func show(_ step: SetupStep, viewModel: KeyboardViewModel? = nil, onAllowed: @escaping () -> Void = {}) {
        let host = NSHostingController(rootView: SetupView(step: step, viewModel: viewModel, onAllowed: onAllowed) { [weak self] in
            self?.window?.close()
        })
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.title = "Set up FloatingKeyboard"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        if SetupStep.isOnDiskImage { NSApp.terminate(nil) }
    }
}

struct SetupView: View {
    @State var step: SetupStep
    let viewModel: KeyboardViewModel?
    let onAllowed: () -> Void
    let close: () -> Void
    @State private var hasAsked = false

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            Text(title).font(.title2.bold()).padding(.bottom, 8)
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 22)
            controls
        }
        .multilineTextAlignment(.center)
        .padding(EdgeInsets(top: 40, leading: 44, bottom: 30, trailing: 44))
        .frame(width: 460)
        .task {
            guard step == .allowAccessibility else { return }
            while !AXIsProcessTrusted() {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            step = .ready
            NSApp.activate(ignoringOtherApps: true)     // back from System Settings
            onAllowed()
        }
    }

    private var title: String {
        switch step {
        case .moveToApplications: "Move it to Applications first"
        case .allowAccessibility: "One switch to turn on"
        case .ready: "Your keyboard is ready"
        }
    }

    private var message: String {
        switch step {
        case .moveToApplications:
            "You opened FloatingKeyboard from the disk image. Drag it onto the Applications folder, then open it from there."
        case .allowAccessibility:
            "macOS only lets an app type for you if you allow it. Turn on FloatingKeyboard under Privacy & Security → Accessibility. This window notices by itself."
        case .ready:
            "Click any text field and the keyboard appears. You can also open it from the keyboard icon in the menu bar."
        }
    }

    @ViewBuilder private var controls: some View {
        switch step {
        case .moveToApplications:
            Button("Quit", action: close).buttonStyle(.borderedProminent).controlSize(.large)
        case .allowAccessibility:
            Button("Open System Settings", action: ask)
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for the switch…").foregroundStyle(.secondary)
            }
            .padding(.top, 18)
            // After an update macOS can show the switch as on while it still belongs to the old version.
            Button("It's already on, but nothing happens", action: startOver)
                .buttonStyle(.link).font(.callout).padding(.top, 12)
        case .ready:
            if let viewModel { StylePicker(viewModel: viewModel).padding(.bottom, 22) }
            Button("Start typing", action: close)
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }

    /// The first time, macOS has to ask: that is what puts the app in the list.
    private func ask() {
        guard hasAsked else {
            hasAsked = true
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            return
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Forgets this app's old entry, and only this app's, so macOS asks again.
    private func startOver() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", id]
        reset.terminationHandler = { _ in
            Task { @MainActor in
                hasAsked = false
                ask()
            }
        }
        try? reset.run()
    }
}

private struct StylePicker: View {
    @Bindable var viewModel: KeyboardViewModel

    var body: some View {
        VStack(spacing: 8) {
            Picker("Keyboard style", selection: $viewModel.isTabletModeEnabled) {
                Text("Floating").tag(false)
                Text("Tablet").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.large)
            Text(viewModel.isTabletModeEnabled
                 ? "Large keys across the bottom of the screen, with your windows fitted above."
                 : "A panel you can move anywhere.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
