// LanguageEngine.swift
// Swift face of the Rust engine (fk-engine). Everything stays in memory on this Mac.

import CFKEngine
import CoreGraphics
import Foundation
import os.log

enum TypingLanguage: String, CaseIterable, Identifiable {
    case auto = "Auto", english = "English", kiswahili = "Kiswahili"
    var id: String { rawValue }
    fileprivate var code: UInt8 {
        switch self {
        case .auto: return 0
        case .english: return 1
        case .kiswahili: return 2
        }
    }
}

enum KeyResizing: String, CaseIterable, Identifiable {
    case off = "Off", light = "Light", normal = "Normal", strong = "Strong"
    var id: String { rawValue }
    var strength: Float {
        switch self {
        case .off: return 0
        case .light: return 0.5
        case .normal: return 1
        case .strong: return 1.6
        }
    }
}

final class LanguageEngine {
    /// a–z, then "anything else".
    typealias Letters = [Float]

    private let engine: OpaquePointer
    private(set) var isLoaded = false
    var language = TypingLanguage.auto { didSet { fk_set_language(engine, language.code) } }

    init(bundle: Bundle = .main) {
        engine = fk_engine_new()
        for (name, language) in [("en", TypingLanguage.english), ("sw", .kiswahili)] {
            guard let url = bundle.url(forResource: name, withExtension: "fkm")
                    ?? bundle.url(forResource: name, withExtension: "fkm", subdirectory: "Models"),
                  let data = try? Data(contentsOf: url) else { continue }
            let loaded = data.withUnsafeBytes {
                fk_engine_load(engine, language.code, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
            if loaded { isLoaded = true } else {
                Logger(subsystem: "manolo.FloatingKeyboard", category: "Language").error("Model \(name) did not load")
            }
        }
    }

    deinit { fk_engine_free(engine) }

    func nextLetters(after text: String) -> Letters? {
        var text = text
        var out = Letters(repeating: 0, count: 27)
        return text.withUTF8 { fk_next_letters(engine, $0.baseAddress, $0.count, &out) } ? out : nil
    }

    func complete(_ text: String, limit: Int = 3) -> [String] {
        var text = text
        var out = [UInt8](repeating: 0, count: 256)
        let count = text.withUTF8 { fk_complete(engine, $0.baseAddress, $0.count, limit, &out, 256) }
        return String(decoding: out[..<count], as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func learn(_ word: String, count: UInt32 = 1) {
        var word = word
        word.withUTF8 { fk_learn(engine, $0.baseAddress, $0.count, count) }
    }

    func forgetAll() { fk_forget_all(engine) }

    /// The key a touch meant, given what is likely to come next.
    static func resolve(_ point: CGPoint, keys: [FKKey], touched: Int, letters: Letters, strength: Float) -> Int {
        fk_resolve_key(Float(point.x), Float(point.y), keys, keys.count, touched, letters, strength)
    }
}

extension FKKey {
    init(_ key: PlacedKey) {
        let letter = key.spec.isLetter ? key.spec.primary.lowercased().utf8.first.map { $0 &- 97 } : nil
        self.init(x: Float(key.rect.midX), y: Float(key.rect.midY), width: Float(key.rect.width),
                  height: Float(key.rect.height), letter: letter.flatMap { $0 < 26 ? $0 : nil } ?? 255)
    }
}
