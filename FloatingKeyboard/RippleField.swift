// RippleField.swift
// The physics behind the tap ripple. Pure maths: no timers, no views.

import CoreGraphics
import Foundation

/// Every constant that shapes the feel of the ripple, in one place.
struct RippleTuning: Equatable {
    var speed: CGFloat = 600          // pt/s the wavefront travels
    var decay: CGFloat = 0.18         // s, how fast it loses energy
    var widthInKeys: CGFloat = 0.6    // thickness of the wave
    var radiusInKeys: CGFloat = 2     // nothing beyond this moves
    var lift: CGFloat = 3             // pt, largest vertical movement
    var scale: CGFloat = 0.05         // largest scale change
    var duration: TimeInterval = 0.42

    static let tap = RippleTuning()
    /// The theme button's keyboard-wide wave: same physics, longer reach.
    static let wide = RippleTuning(speed: 1500, decay: 0.55, widthInKeys: 1.1, radiusInKeys: 40,
                                   lift: 5, scale: 0.07, duration: 1.1)
}

struct RippleOffset: Equatable {
    var lift: CGFloat = 0     // negative = up
    var scale: CGFloat = 1
    static let rest = RippleOffset()
}

struct Ripple {
    let origin: CGPoint
    let start: TimeInterval
    let keySize: CGFloat
    let tuning: RippleTuning

    var radius: CGFloat { tuning.radiusInKeys * keySize }

    /// Height of the wave at `point`, roughly -1...1. Zero outside the radius and lifetime.
    func height(at point: CGPoint, now: TimeInterval) -> CGFloat {
        let t = CGFloat(now - start)
        guard t >= 0, t < tuning.duration else { return 0 }
        let distance = hypot(point.x - origin.x, point.y - origin.y)
        // The tapped key itself has its own press animation.
        guard distance > keySize * 0.3, distance < radius else { return 0 }
        let width = tuning.widthInKeys * keySize
        let behind = distance - tuning.speed * t
        let envelope = exp(-(behind * behind) / (2 * width * width))
        // Reach zero smoothly at the edge and at the end, so nothing snaps.
        let edge = 1 - pow(distance / radius, 2)
        let tail = 1 - pow(t / tuning.duration, 3)
        return cos(.pi / 2 * behind / width) * exp(-t / tuning.decay) * envelope * edge * tail
    }
}

struct RippleField {
    static let maxRipples = 6
    private(set) var ripples: [Ripple] = []

    var isEmpty: Bool { ripples.isEmpty }

    mutating func add(_ ripple: Ripple) {
        ripples.append(ripple)
        if ripples.count > Self.maxRipples { ripples.removeFirst() }
    }

    mutating func removeFinished(now: TimeInterval) {
        ripples.removeAll { now - $0.start >= $0.tuning.duration }
    }

    mutating func removeAll() { ripples.removeAll() }

    func offset(at point: CGPoint, now: TimeInterval) -> RippleOffset {
        var lift: CGFloat = 0, scale: CGFloat = 0, maxLift: CGFloat = 0, maxScale: CGFloat = 0
        for ripple in ripples {
            let h = ripple.height(at: point, now: now)
            lift += h * ripple.tuning.lift
            scale += h * ripple.tuning.scale
            maxLift = max(maxLift, ripple.tuning.lift)
            maxScale = max(maxScale, ripple.tuning.scale)
        }
        if abs(lift) < 0.02 && abs(scale) < 0.0005 { return .rest }
        // Overlapping taps add up, but never beyond one full-strength ripple.
        return RippleOffset(lift: -min(max(lift, -maxLift), maxLift),
                            scale: 1 + min(max(scale, -maxScale), maxScale))
    }
}
