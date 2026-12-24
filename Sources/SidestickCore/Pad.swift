import Foundation

public struct Vec: Equatable, Sendable {
    public var x: Double, y: Double
    public init(_ x: Double = 0, _ y: Double = 0) { self.x = x; self.y = y }
    public var length: Double { (x * x + y * y).squareRoot() }
    public static func + (a: Vec, b: Vec) -> Vec { Vec(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec, b: Vec) -> Vec { Vec(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec, k: Double) -> Vec { Vec(a.x * k, a.y * k) }
}

public enum PadButton: UInt8, CaseIterable, Sendable {
    // Shoulders come first so a layer or wheel is already open when another button lands in the same frame.
    case l1, r1, l2, r2, cross, circle, square, triangle, up, down, left, right, l3, r3, options, create, pad
}

/// One reading of the controller. Sticks and touches run -1...1 with y pointing up.
public struct PadState: Equatable, Sendable {
    public var left = Vec(), right = Vec()
    public var l2 = 0.0, r2 = 0.0
    public var buttons: Set<PadButton> = []
    public var touch1: Vec?, touch2: Vec?
    public init() {}
}

/// Remembers buttons pressed between two frames, so a very quick tap is never lost.
public struct TapLatch: Sendable {
    private var held: Set<PadButton> = []
    public init() {}
    /// While paused only the resume buttons matter. Anything else belongs to the game and must not fire later.
    public mutating func note(_ now: Set<PadButton>, paused: Bool) { if paused { held = [] } else { held.formUnion(now) } }
    public mutating func take(_ now: Set<PadButton>) -> Set<PadButton> { defer { held = [] }; return held.union(now) }
    public mutating func clear() { held = [] }
    public var isEmpty: Bool { held.isEmpty }
}

/// Picks one of eight directions, clockwise from the top. Resists flicker on the borders and
/// remembers the direction briefly after the stick springs back, so a slightly early release still counts.
public struct SectorPicker: Sendable {
    public private(set) var value: Int?
    private var lastOut = -1.0
    let enter = 0.55, exit = 0.35, grace: Double
    public init(grace: Double) { self.grace = grace }

    public mutating func update(_ v: Vec, at now: Double) {
        let m = v.length
        guard m >= (value == nil ? enter : exit) else {
            if value != nil, now - lastOut > grace { value = nil }
            return
        }
        lastOut = now
        var turn = atan2(v.x, v.y) / (.pi / 4)
        if turn < 0 { turn += 8 }
        if let current = value {
            var off = abs(turn - Double(current))
            off = min(off, 8 - off)
            if off < 0.62 { return }
        }
        // A stick on its way back to the centre must not wander into a neighbour.
        if value != nil, m < enter { return }
        value = Int(turn.rounded()) % 8
    }
    public mutating func reset() { value = nil; lastOut = -1 }
}

/// Turns stick deflection into speed: slow and exact near the centre, quick at the rim.
public struct StickMotion: Sendable {
    static let deadZone = 0.10
    private var rimSince: Double?
    public init() {}

    public static func shape(_ v: Vec) -> (direction: Vec, amount: Double) {
        let m = v.length
        guard m > deadZone else { return (Vec(), 0) }
        return (v * (1 / m), min((m - deadZone) / (0.97 - deadZone), 1))
    }

    /// Speed as a multiple of top speed. Holding the rim for a moment builds up to 1.6x for long trips.
    public mutating func velocity(_ v: Vec, at now: Double) -> (v: Vec, amount: Double) {
        let (dir, a) = Self.shape(v)
        guard a > 0 else { rimSince = nil; return (Vec(), 0) }
        var speed = 0.16 * a + 0.84 * a * a * a
        if a > 0.96 {
            let since = rimSince ?? now
            rimSince = since
            speed *= 1 + 0.6 * min(max((now - since - 0.3) / 0.4, 0), 1)
        } else { rimSince = nil }
        return (dir * speed, a)
    }
    public mutating func reset() { rimSince = nil }
}

/// Makes the touchpad behave like a small trackpad: one finger moves, two fingers scroll.
public struct TouchMotion: Sendable {
    private var last1: Vec?, last2: Vec?
    private var settleUntil = 0.0, pressedAt = -1.0, wasPressed = false
    public init() {}

    // The pad reports 1920 x 1080 steps; keep x and y equal in real distance.
    private static func steps(_ v: Vec) -> Vec { Vec(v.x * 960, v.y * 540) }

    public mutating func update(_ t1: Vec?, _ t2: Vec?, pressed: Bool, dt: Double, at now: Double) -> (move: Vec, scroll: Vec) {
        defer { last1 = t1; last2 = t2; wasPressed = pressed }
        if pressed && !wasPressed { pressedAt = now }
        // A finger landing or lifting shifts the reading, so wait a moment after each change.
        if (t1 == nil) != (last1 == nil) || (t2 == nil) != (last2 == nil) { settleUntil = now + 0.03; return (Vec(), Vec()) }
        guard now >= settleUntil, dt > 0, let a = t1, let b = last1 else { return (Vec(), Vec()) }
        // Clicking the pad rolls the thumb. Hold still for a moment so the click lands where it was aimed.
        if pressed && now - pressedAt < 0.12 { return (Vec(), Vec()) }
        var d = Self.steps(a - b)
        let two = t2 != nil && last2 != nil
        if two { d = (d + Self.steps(t2! - last2!)) * 0.5 }
        guard d.length < 420 else { return (Vec(), Vec()) }
        let speed = d.length / dt
        let gain = 0.45 + 1.5 * min(speed / 2200, 1)
        return two ? (Vec(), d * (gain * 1.1)) : (d * gain, Vec())
    }
    public mutating func reset() { last1 = nil; last2 = nil; wasPressed = false }
}
