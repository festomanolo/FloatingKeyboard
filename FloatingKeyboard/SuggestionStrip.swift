// SuggestionStrip.swift
// Three candidates above the keys, and the settings for typing help and access input.

import SwiftUI

struct SuggestionStrip: View {
    static let height: CGFloat = 32
    let viewModel: KeyboardViewModel

    var body: some View {
        let words = viewModel.visibleSuggestions
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                // Empty slots stay in place, so a word never moves as others come and go.
                if index < words.count { SuggestionButton(word: words[index], viewModel: viewModel) } else { Color.clear }
            }
        }
        .frame(height: Self.height)
    }
}

private struct SuggestionButton: View {
    let word: String
    let viewModel: KeyboardViewModel
    @State private var isHovered = false

    var body: some View {
        let isScanned = viewModel.access.scanner.highlighted.contains(.suggestion(word))
        Button { viewModel.acceptSuggestion(word) } label: {
            Text(word)
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .lineLimit(1)
                .foregroundStyle(viewModel.theme.adaptiveForeground)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(isHovered ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 9))
                .overlay { if isScanned { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: 3) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .task(id: isHovered) {
            guard isHovered, viewModel.access.mode == .dwell else { return }
            try? await Task.sleep(for: .seconds(viewModel.access.dwellTime))
            if !Task.isCancelled { viewModel.acceptSuggestion(word) }
        }
        .accessibilityHint("Completes the word")
    }
}

struct TypingSettings: View {
    @Bindable var viewModel: KeyboardViewModel
    @State private var learnedCount = 0

    var body: some View {
        @Bindable var typing = viewModel.typing
        VStack(alignment: .leading, spacing: 10) {
            Text("TYPING").font(.caption).foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
            Picker("Language", selection: $typing.language) {
                ForEach(TypingLanguage.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("Key resizing (Touch)", selection: $viewModel.keyResizing) {
                ForEach(KeyResizing.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Suggestions", isOn: $viewModel.suggestionsEnabled)
            if viewModel.suggestionsEnabled {
                Toggle("Also on Desktop and Compact", isOn: $viewModel.suggestionsOnAllLayouts)
                Toggle("Learn words I pick", isOn: $typing.learnsWords)
                Button("Forget everything (\(learnedCount))") {
                    typing.forgetEverything()
                    learnedCount = 0
                }
                .font(.caption)
                .disabled(learnedCount == 0)
            }
        }
        .toggleStyle(.switch)
        .onAppear { learnedCount = typing.learnedWords.count }
    }
}

struct AccessSettings: View {
    let viewModel: KeyboardViewModel

    var body: some View {
        @Bindable var access = viewModel.access
        VStack(alignment: .leading, spacing: 10) {
            Text("HANDS-FREE INPUT").font(.caption).foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
            Picker("Mode", selection: $access.mode) {
                ForEach(AccessInput.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            switch access.mode {
            case .off: EmptyView()
            case .dwell:
                Slider(value: $access.dwellTime, in: 0.3...1.5) { Text("Hold \(access.dwellTime, format: .number.precision(.fractionLength(1))) s") }
                Text("Rest the pointer on the toolbar or between keys to pause.")
                    .font(.caption2).foregroundStyle(.secondary)
            case .scanning:
                Slider(value: $access.scanInterval, in: 0.3...3) { Text("Step \(access.scanInterval, format: .number.precision(.fractionLength(1))) s") }
                HStack {
                    Text("Switch: \(access.button?.name ?? "not set")").font(.caption)
                    Spacer()
                    Button(access.isCapturing ? "Cancel" : "Set…") { access.isCapturing ? access.cancelCapture() : access.captureSwitch() }
                }
                if access.isCapturing {
                    Text("Press a key, an extra mouse button or a controller button.").font(.caption2).foregroundStyle(.secondary)
                }
                if access.needsPermission {
                    Text("Needs Accessibility permission in System Settings.").font(.caption2).foregroundStyle(.red)
                }
            }
        }
    }
}
