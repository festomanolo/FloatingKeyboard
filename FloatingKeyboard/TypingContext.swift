// TypingContext.swift
// Knows the text just before the cursor, and what is likely to come next.
//
// Privacy: the text lives in memory only and is never logged, stored or sent. Password
// fields are never read, and turn predictions off. Only words from accepted suggestions are
// ever saved, and only if the user switched learning on.
// ─────────────────────────────────────────────────────────────────────────────

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Observation

@Observable
@MainActor
final class TypingContext {
    private(set) var suggestions: [String] = []
    /// Chance of each letter coming next; nil when predictions are off.
    private(set) var letters: LanguageEngine.Letters?

    @ObservationIgnored let engine: LanguageEngine
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private(set) var text = ""
    @ObservationIgnored private var element: AXUIElement?
    @ObservationIgnored private var isPasswordField = false
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var clickMonitor: Any?

    private static let learnedKey = "learnedWords"
    private static let maxLength = 200
    private static let maxLearnedWords = 2000

    var language: TypingLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "typingLanguage")
            engine.language = language
            refresh()
        }
    }
    var learnsWords: Bool {
        didSet { defaults.set(learnsWords, forKey: "learnsWords") }
    }

    init(defaults: UserDefaults, engine: LanguageEngine? = nil) {
        self.defaults = defaults
        let engine = engine ?? LanguageEngine()
        self.engine = engine
        language = defaults.string(forKey: "typingLanguage").flatMap(TypingLanguage.init(rawValue:)) ?? .auto
        learnsWords = defaults.bool(forKey: "learnsWords")
        engine.language = language
        for (word, count) in learnedWords { engine.learn(word, count: UInt32(clamping: count)) }
        refresh()
    }

    /// True when nothing may be read or predicted.
    private var isPrivate: Bool { isPasswordField || IsSecureEventInputEnabled() }

    // MARK: What was typed

    func typed(_ string: String) {
        text = String((text + string).suffix(Self.maxLength))
        changed()
    }

    func deletedBackward() {
        if !text.isEmpty { text.removeLast() }
        changed()
    }

    /// The cursor moved somewhere we can't follow.
    func reset() {
        text = ""
        changed()
    }

    func focusChanged(to element: AXUIElement?) {
        // Spotlight is busy searching after every letter; asking it for its text as well only slows it down.
        self.element = element.flatMap { TextFieldFinder.isInSpotlight($0) ? nil : $0 }
        isPasswordField = element.map { Self.attribute($0, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole } ?? false
        reset()
    }

    /// Clicking in the text moves the cursor. Needs Accessibility permission, like the Caps Lock monitor.
    func startClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated {
                // Taps on our own keys can arrive here too.
                if AppDelegate.shared?.keyboardPanel?.covers(NSEvent.mouseLocation) != true { self?.reset() }
            }
        }
    }

    private func changed() {
        revision += 1
        if isPrivate { text = "" }
        refresh()
        readFromApp()
    }

    private func refresh() {
        guard !isPrivate, engine.isLoaded else {
            letters = nil
            suggestions = []
            return
        }
        letters = engine.nextLetters(after: text)
        let partial = currentWord
        suggestions = engine.complete(text).map { Self.matchCase($0, to: partial) }
    }

    /// The word being typed, exactly as typed.
    var currentWord: String {
        String(text.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
    }

    static func matchCase(_ word: String, to partial: String) -> String {
        if partial.count > 1, partial == partial.uppercased(), partial != partial.lowercased() { return word.uppercased() }
        return partial + word.dropFirst(partial.count)
    }

    /// What is left to type for a suggestion. Nothing already typed is deleted or replaced.
    func remainder(of suggestion: String) -> String {
        String(suggestion.dropFirst(currentWord.count)) + " "
    }

    // MARK: Reading the app's own text

    /// The app is the authority on what is before the cursor (autocorrect, physical keyboard, undo).
    /// Asked off the main thread, just after it has had time to handle the key.
    private func readFromApp() {
        guard let element, !isPrivate else { return }
        let asked = revision
        nonisolated(unsafe) let target = element
        Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard await self?.revision == asked, let found = Self.textBeforeCursor(in: target) else { return }
            await self?.appAnswered(found, revision: asked)
        }
    }

    private func appAnswered(_ found: String, revision asked: Int) {
        // Skip answers that a newer key press has overtaken.
        guard asked == revision, !isPrivate, found != text else { return }
        text = found
        refresh()
    }

    private nonisolated static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private nonisolated static func textBeforeCursor(in element: AXUIElement) -> String? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard let raw = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &selection), selection.location > 0 else { return nil }
        let start = max(0, selection.location - 200)
        var wanted = CFRange(location: start, length: selection.location - start)

        // Ask only for the part we need; a long document is never copied if the app supports this.
        if let range = AXValueCreate(.cfRange, &wanted) {
            var value: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, range, &value) == .success,
               let string = value as? String { return string }
        }
        guard let all = attribute(element, kAXValueAttribute) as? NSString, all.length >= selection.location else { return nil }
        return all.substring(with: NSRange(location: wanted.location, length: wanted.length))
    }

    // MARK: Personal words (opt-in)

    private(set) var learnedWords: [String: Int] {
        get { defaults.dictionary(forKey: Self.learnedKey) as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: Self.learnedKey) }
    }

    func accepted(_ word: String) {
        guard learnsWords, !isPrivate else { return }
        var words = learnedWords
        words[word.lowercased(), default: 0] += 1
        if words.count > Self.maxLearnedWords, let rarest = words.min(by: { $0.value < $1.value })?.key { words[rarest] = nil }
        learnedWords = words
        engine.learn(word)
    }

    func forgetEverything() {
        defaults.removeObject(forKey: Self.learnedKey)
        engine.forgetAll()
        refresh()
    }
}
