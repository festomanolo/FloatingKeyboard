// SoundEngine.swift
// One AVAudioEngine with a small pool of player nodes. Every sound is decoded
// once into a PCM buffer, so playing a key only schedules a buffer.

import AVFoundation
import os.log

@MainActor
final class MechanicalSoundEngine {
    static let shared = MechanicalSoundEngine()

    private static let logger = Logger(subsystem: "manolo.FloatingKeyboard", category: "SoundEngine")
    private static let poolSize = 8
    /// The audio hardware is released after this much silence, so an idle keyboard costs nothing.
    private static let idleDelay: TimeInterval = 8

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var nextPlayer = 0
    private var idleWork: DispatchWorkItem?

    private static let filenames = [
        "thock_0.mp3", "thock_1.mp3", "thock_2.mp3", "thock_3.mp3", "thock_4.mp3", "thock_space.mp3",
        "clicky_0.mp3", "clicky_1.mp3", "clicky_2.mp3", "clicky_3.mp3", "clicky_4.mp3",
        "tactile_0.mp3", "tactile_1.mp3", "tactile_2.mp3", "tactile_3.mp3", "tactile_4.mp3",
        "tactile_enter.mp3", "tactile_backspace.mp3",
        "futuristic.wav",
    ]

    private init() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2) else { return }
        for name in Self.filenames {
            if let buffer = Self.decode(name, to: format) { buffers[name] = buffer }
        }
        for _ in 0..<Self.poolSize {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            players.append(node)
        }
        Self.logger.info("Decoded \(self.buffers.count) of \(Self.filenames.count) sounds")
    }

    var loadedSoundCount: Int { buffers.count }
    static var expectedSoundCount: Int { filenames.count }

    private static func decode(_ filename: String, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext)
                ?? Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Sounds"),
              let file = try? AVAudioFile(forReading: url),
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil
        else {
            logger.error("Could not load sound \(filename)")
            return nil
        }
        if file.processingFormat == format { return source }

        let ratio = format.sampleRate / file.processingFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        // The converter calls this block synchronously, on this thread.
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = source
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if let buffer = pending {
                pending = nil
                status.pointee = .haveData
                return buffer
            }
            status.pointee = .endOfStream
            return nil
        }
        return error == nil ? output : nil
    }

    static func soundName(keyCode: CGKeyCode, profile: SoundProfile) -> String {
        let variant = Int.random(in: 0...4)
        switch profile {
        case .thocky:
            return keyCode == 49 ? "thock_space.mp3" : "thock_\(variant).mp3"
        case .clicky:
            return keyCode == 49 ? "clicky_0.mp3" : "clicky_\(variant).mp3"
        case .tactile:
            switch keyCode {
            case 49:     return "tactile_0.mp3"
            case 36, 76: return "tactile_enter.mp3"
            case 51:     return "tactile_backspace.mp3"
            default:     return "tactile_\(variant).mp3"
            }
        case .futuristic:
            return "futuristic.wav"
        }
    }

    func playKeystroke(keyCode: CGKeyCode, profile: SoundProfile, userVolume: Double = 0.85) {
        guard let buffer = buffers[Self.soundName(keyCode: keyCode, profile: profile)] else { return }
        if !engine.isRunning {
            // Also covers an output-device change, which stops the engine by itself.
            do { try engine.start() } catch {
                Self.logger.error("Audio engine did not start: \(error.localizedDescription)")
                return
            }
        }
        let player = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        player.volume = Float(max(0.15, min(1.0, userVolume)))
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        player.play()
        scheduleIdleStop()
    }

    private func scheduleIdleStop() {
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.players.forEach { $0.stop() }
            self.engine.stop()
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleDelay, execute: work)
    }
}
