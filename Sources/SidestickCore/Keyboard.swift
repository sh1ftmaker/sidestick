import Foundation

/// What a key on the on-screen keyboard does.
public enum Cap: Hashable, Sendable {
    case char(String), space, key(Key), shift, caps, symbols, modifier(Modifiers), suggestion(Int)
}

public struct Cell: Hashable, Sendable {
    public let cap: Cap, col: Int, span: Int
    public var columns: Range<Int> { col..<(col + span) }
}

public struct Spot: Equatable, Sendable {
    public var row: Int, col: Int
    public init(_ row: Int, _ col: Int) { self.row = row; self.col = col }
}

/// A Mac QWERTY keyboard in straight columns, so up and down always go where you expect.
/// Row 0 holds suggested words, rows 1 to 4 the characters, row 5 the space bar.
public enum Board {
    public static let columns = 12, rows = 6
    /// Columns 0 to 5 belong to the left stick, 6 to 11 to the right.
    public static let middle = 6

    private static let plain = ["1234567890", "qwertyuiop-", "asdfghjkl'", "zxcvbnm,./?"]
    private static let shifted = ["!@#$%^&*()", "QWERTYUIOP_", "ASDFGHJKL\"", "ZXCVBNM<>?!"]
    private static let symbols = ["1234567890", "[]{}()<>|\\_", "@#$%^&*+=\"", "~`;:!€£…–•°"]

    public static func row(_ i: Int, symbols page: Bool = false, shift: Bool = false, suggestions: Int = 0) -> [Cell] {
        func line(_ caps: [Cap]) -> [Cell] { caps.enumerated().map { Cell(cap: $1, col: $0, span: 1) } }
        func text(_ i: Int) -> [Cap] { (page ? symbols : shift ? shifted : plain)[i].map { .char(String($0)) } }
        switch i {
        case 0: return (0..<min(suggestions, 3)).map { Cell(cap: .suggestion($0), col: $0 * 4, span: 4) }
        case 1: return line([.key(.escape)] + text(0) + [.key(.delete)])
        case 2: return line([.key(.tab)] + text(1))
        case 3: return line([.caps] + text(2) + [.key(.enter)])
        case 4: return line([.shift] + text(3))
        default:
            return line([.symbols, .modifier(.control), .modifier(.option), .modifier(.command)]) + [Cell(cap: .space, col: 4, span: 4)]
                + [Key.left, .up, .down, .right].enumerated().map { Cell(cap: .key($1), col: 8 + $0, span: 1) }
        }
    }
}

/// The highlight and the shift, symbol and modifier keys.
public struct Keyboard: Sendable {
    public enum Hand: Int, Sendable { case left, right }
    public enum Shift: Sendable { case off, once, locked }
    static let home = [Spot(3, 3), Spot(3, 8)]          // D and K, where the middle fingers rest

    public internal(set) var symbols = false
    public internal(set) var shift = Shift.off
    public internal(set) var latch: Modifiers = []
    var shiftHeld = false, shiftUsed = false, shiftTapped = -10.0

    /// The stick that moved last has the highlight. The other keeps its place on its own half.
    public private(set) var hand = Hand.left
    public private(set) var focus = home[0]
    private var rest = home
    var suggestions = 0 { didSet { if focus.row == 0, !Board.row(0, suggestions: suggestions).contains(where: { $0.columns.contains(focus.col) }) { focus = Self.home[hand.rawValue] } } }

    public init() {}
    public var isShifted: Bool { shiftHeld || shift != .off }
    /// Where the other stick will continue.
    public var waiting: Spot { rest[1 - hand.rawValue] }
    public func cells(_ row: Int) -> [Cell] { Board.row(row, symbols: symbols, shift: isShifted, suggestions: suggestions) }
    public var cell: Cell { cells(focus.row).first { $0.columns.contains(focus.col) } ?? Board.row(3)[3] }

    /// Gives the highlight to a stick, on its own half.
    mutating func take(_ h: Hand) -> Bool {
        guard h != hand else { return false }
        hand = h
        focus = rest[h.rawValue]
        return true
    }

    /// One key in a direction. Sideways goes round the end of the row, like on a console.
    mutating func move(_ dx: Int, _ dy: Int) {
        if dx != 0 {
            let row = cells(focus.row), i = row.firstIndex { $0.columns.contains(focus.col) } ?? 0
            focus.col = row[(i + dx + row.count) % row.count].col
        } else {
            let row = focus.row + dy
            guard row >= 0, row < Board.rows, cells(row).contains(where: { $0.columns.contains(focus.col) }) else { return }
            focus.row = row
        }
        let own = hand == .left ? focus.col < Board.middle : focus.col >= Board.middle
        if own, focus.row > 0 { rest[hand.rawValue] = focus }
    }

    /// Shift works like on a phone: hold it, tap it for one letter, or tap twice to lock.
    mutating func pressShift() { shiftHeld = true; shiftUsed = false }
    mutating func releaseShift(at now: Double) {
        guard shiftHeld else { return }
        shiftHeld = false
        if !shiftUsed { tapShift(at: now) }
    }
    mutating func tapShift(at now: Double) {
        if shift == .off { shift = .once } else if shift == .once, now - shiftTapped < 0.4 { shift = .locked } else { shift = .off }
        shiftTapped = now
    }
    mutating func typed() {
        shiftUsed = true
        if shift == .once { shift = .off }
        latch = []
    }
}

/// Turns a stick into single steps: one per flick, then a steady run while held.
struct Stepper: Sendable {
    private var direction: Vec?, next = 0.0
    static let delay = 0.27, every = 0.085

    mutating func update(_ v: Vec, at now: Double) -> (dx: Int, dy: Int, again: Bool)? {
        guard v.length > (direction == nil ? 0.55 : 0.38) else { direction = nil; return nil }
        // Straight lines only. A thumb that drifts a little off course keeps its direction.
        let favour = direction.map { $0.x != 0 ? 1.45 : 1 / 1.45 } ?? 1
        let sideways = abs(v.x) * favour >= abs(v.y)
        let d = sideways ? Vec(v.x > 0 ? 1 : -1, 0) : Vec(0, v.y > 0 ? -1 : 1)
        let again = d == direction
        if !again { next = now + Self.delay } else if now >= next { next = now + Self.every } else { return nil }
        direction = d
        return (Int(d.x), Int(d.y), again)
    }
}
