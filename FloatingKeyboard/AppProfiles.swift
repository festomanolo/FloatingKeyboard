// AppProfiles.swift
// Per-app behaviour: which layout, which extra row, and whether the keyboard pops up.
// Stored in ~/Library/Application Support/FloatingKeyboard/profiles.json.

import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import os.log

// MARK: – Model

/// A key in the row above the keyboard. Exactly one of `text`, `keyCode` or `modifier` is set.
struct ExtraKey: Codable, Equatable, Identifiable, Hashable {
    var label: String
    var text: String?
    var keyCode: UInt16?
    var modifiers: [String] = []
    var modifier: String?

    /// Labels are unique within a row (the editor enforces it).
    var id: String { label }

    static func typing(_ text: String) -> ExtraKey { ExtraKey(label: text, text: text) }
    static func key(_ label: String, _ code: UInt16, _ modifiers: ModifierKey...) -> ExtraKey {
        ExtraKey(label: label, keyCode: code, modifiers: modifiers.map(\.rawValue))
    }
    static func sticky(_ label: String, _ modifier: ModifierKey) -> ExtraKey {
        ExtraKey(label: label, modifier: modifier.rawValue)
    }

    var spec: KeySpec {
        let action: KeySpec.Action
        if let modifier = modifier.flatMap(ModifierKey.init(rawValue:)) {
            action = .modifier(modifier, modifier.keyCode)
        } else if let keyCode {
            let held = Set(modifiers.compactMap(ModifierKey.init(rawValue:)))
            action = held.isEmpty ? .fixed(keyCode) : .shortcut(keyCode, held)
        } else {
            action = .text(text ?? label)
        }
        return KeySpec(id: "extra-\(label)", label: label, flex: label.count > 5 ? 1.5 : 1, action: action)
    }
}

extension ModifierKey {
    var keyCode: CGKeyCode {
        switch self {
        case .shift: return 56
        case .control: return 59
        case .option: return 58
        case .command: return 55
        }
    }
}

struct AppProfile: Codable, Equatable, Identifiable {
    var bundleID: String
    /// nil = keep whatever layout the user is on.
    var baseLayout: KeyboardLayout?
    var extraRow: [ExtraKey] = []
    var autoShow = true
    /// nil = on. Commands and passwords are not prose, so terminals switch it off.
    var keyResizing: Bool?

    var id: String { bundleID }

    @MainActor var displayName: String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

// MARK: – Built-in rows

enum BuiltInProfiles {
    static let terminalRow: [ExtraKey] = [
        .key("Esc", 53), .key("Tab", 48), .sticky("Ctrl", .control),
        .key("↑", 126), .key("↓", 125), .key("←", 123), .key("→", 124),
        .typing("|"), .typing("~"), .typing("/"), .typing("-"),
    ]
    static let codeRow: [ExtraKey] =
        ["{", "}", "[", "]", "(", ")", "<", ">", ";", ":", "\"", "=", "+", "_"].map { .typing($0) }
    static let figmaRow: [ExtraKey] = [
        .key("Move", 9), .key("Frame", 3), .key("Rect", 15), .key("Text", 17), .key("Pen", 35),
        .key("Duplicate", 2, .command), .key("Group", 5, .command), .key("Auto layout", 0, .shift),
    ]

    static let all: [AppProfile] =
        ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable"]
            .map { AppProfile(bundleID: $0, extraRow: terminalRow, keyResizing: false) }
        + ["com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed"]
            .map { AppProfile(bundleID: $0, extraRow: codeRow) }
        + [AppProfile(bundleID: "com.figma.Desktop", extraRow: figmaRow)]

    /// Everything the row editor can add.
    static let palette: [ExtraKey] = {
        var seen = Set<String>()
        let more: [ExtraKey] = [
            .sticky("Opt", .option), .sticky("⌘", .command), .key("Home", 115), .key("End", 119),
            .key("PgUp", 116), .key("PgDn", 121), .key("Undo", 6, .command), .key("Redo", 6, .command, .shift),
            .key("Copy", 8, .command), .key("Paste", 9, .command), .key("Save", 1, .command), .key("Find", 3, .command),
        ] + ["\\", "&", "$", "#", "@", "*", "!", "?", "'", "`"].map { .typing($0) }
        return (terminalRow + codeRow + figmaRow + more).filter { seen.insert($0.label).inserted }
    }()
}

// MARK: – Store

@Observable
@MainActor
final class ProfileStore {
    private(set) var profiles: [String: AppProfile]
    @ObservationIgnored private let url: URL
    private static let logger = Logger(subsystem: "manolo.FloatingKeyboard", category: "Profiles")

    nonisolated static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "FloatingKeyboard/profiles.json")
    }

    init(url: URL = ProfileStore.defaultURL) {
        self.url = url
        var loaded = BuiltInProfiles.all
        if let data = try? Data(contentsOf: url) {
            do {
                loaded = try JSONDecoder().decode([AppProfile].self, from: data)
            } catch {
                // Keep the unreadable file for the user instead of overwriting it on the next save.
                Self.logger.error("profiles.json is unreadable: \(error.localizedDescription)")
                let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: url, to: backup)
            }
        }
        profiles = Dictionary(loaded.map { ($0.bundleID, $0) }, uniquingKeysWith: { _, last in last })
    }

    subscript(bundleID: String) -> AppProfile? { profiles[bundleID] }

    var excludedBundleIDs: Set<String> { Set(profiles.values.filter { !$0.autoShow }.map(\.bundleID)) }

    func update(_ profile: AppProfile) {
        profiles[profile.bundleID] = profile
        save()
    }

    func remove(_ bundleID: String) {
        profiles[bundleID] = nil
        save()
    }

    func setAutoShow(_ autoShow: Bool, for bundleID: String) {
        var profile = profiles[bundleID] ?? AppProfile(bundleID: bundleID)
        profile.autoShow = autoShow
        update(profile)
    }

    /// Returns true once the old list is safely on disk in the new format.
    func migrate(excludedApps: [String]) -> Bool {
        for id in excludedApps {
            var profile = profiles[id] ?? AppProfile(bundleID: id)
            profile.autoShow = false
            profiles[id] = profile
        }
        return save()
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(profiles.values.sorted { $0.bundleID < $1.bundleID }).write(to: url, options: .atomic)
            return true
        } catch {
            Self.logger.error("Could not save profiles: \(error.localizedDescription)")
            return false
        }
    }
}

// MARK: – Editor

struct ProfileListView: View {
    let viewModel: KeyboardViewModel
    @State private var expanded: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("APPS").font(.caption).foregroundStyle(viewModel.theme.adaptiveSecondaryForeground)
            ForEach(viewModel.profiles.profiles.values.sorted { $0.displayName < $1.displayName }) { profile in
                DisclosureGroup(isExpanded: Binding(
                    get: { expanded == profile.id },
                    set: { expanded = $0 ? profile.id : nil }
                )) {
                    ProfileEditor(store: viewModel.profiles, profile: profile)
                } label: {
                    Text(profile.displayName).font(.caption).lineLimit(1)
                }
            }
            Button("+ Add App...", action: addApp)
                .font(.caption)
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if viewModel.profiles[id] == nil { viewModel.profiles.update(AppProfile(bundleID: id)) }
        expanded = id
    }
}

private struct ProfileEditor: View {
    let store: ProfileStore
    let profile: AppProfile

    private func change(_ edit: (inout AppProfile) -> Void) {
        var copy = profile
        edit(&copy)
        store.update(copy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show automatically", isOn: Binding(get: { profile.autoShow }, set: { on in change { $0.autoShow = on } }))
            Picker("Layout", selection: Binding(get: { profile.baseLayout }, set: { layout in change { $0.baseLayout = layout } })) {
                Text("Don't change").tag(KeyboardLayout?.none)
                ForEach(KeyboardLayout.allCases) { Text($0.rawValue).tag(KeyboardLayout?.some($0)) }
            }

            Toggle("Key resizing", isOn: Binding(get: { profile.keyResizing != false }, set: { on in change { $0.keyResizing = on } }))

            if !profile.extraRow.isEmpty {
                Text("Extra row (drag to reorder, tap to remove)").foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                    ForEach(profile.extraRow) { key in
                        Button { change { $0.extraRow.removeAll { $0.id == key.id } } } label: {
                            Text(key.label).lineLimit(1).minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .draggable(key.id)
                        .dropDestination(for: String.self) { ids, _ in move(ids.first, onto: key.id) }
                    }
                }
            }

            HStack {
                Menu("Add key") {
                    ForEach(BuiltInProfiles.palette.filter { !profile.extraRow.contains($0) }) { key in
                        Button(key.label) { change { $0.extraRow.append(key) } }
                    }
                }
                .fixedSize()
                Spacer()
                Button("Remove app", role: .destructive) { store.remove(profile.bundleID) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
            }
        }
        .font(.caption)
        .padding(.vertical, 6)
    }

    private func move(_ id: String?, onto target: String) -> Bool {
        guard let from = profile.extraRow.firstIndex(where: { $0.id == id }),
              let to = profile.extraRow.firstIndex(where: { $0.id == target }), from != to else { return false }
        change { $0.extraRow.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to) }
        return true
    }
}
