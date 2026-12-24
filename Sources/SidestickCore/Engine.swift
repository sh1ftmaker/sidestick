import Foundation

public enum KeyPhase: Sendable { case down, again, up }
public enum SwitcherStep: Sendable { case open, next, previous, choose, cancel }
public enum SpeakStep: Sendable { case start, finish, cancel }
public enum Feel: Sendable { case tick, bump, on, off }

/// Everything the engine can ask the Mac to do.
public enum Event: Equatable, Sendable {
    case move(Vec)                       // points, y down
    case scroll(Vec)                     // pixels, positive y shows what is above
    case mouse(MouseButton, Bool)
    case key(Key, Modifiers, KeyPhase)
    case type(String, Modifiers)
    case erase(Int)
    case run(Command)
    case switcher(SwitcherStep)
    case speak(SpeakStep)
    case feel(Feel)
    case paused(Bool)
}

public struct EngineConfig: Equatable, Sendable {
    public var pointerSpeed = 1500.0     // points per second at the rim
    public var scrollSpeed = 2400.0      // pixels per second at the rim
    public var steadyOverButtons = true
    public var naturalScroll = true
    public var canSpeak = true
    public init() {}
}

/// Turns controller readings into events. Pure logic: no clock, no macOS calls.
public struct Engine: Sendable {
    public enum Mode: Equatable, Sendable { case pointer, keyboard, wheel, switcher }

    public var config = EngineConfig()
    /// Set by the app while spoken words are being written down, so circle can still throw them away.
    public var isWriting = false
    /// Set by the app while the pointer is over something clickable.
    public var overTarget = false
    public var suggestions: [String] = [] { didSet { board.suggestions = suggestions.count } }

    public private(set) var mode = Mode.pointer
    public private(set) var isPaused = false
    public private(set) var isSpeaking = false
    public private(set) var board = Keyboard()
    public private(set) var word = ""
    public private(set) var page = 0
    public var slot: Int? { slots.value }

    /// Who a held button belongs to. A press always ends the way it began, even if the mode changed meanwhile.
    private enum Owner {
        case mouse(MouseButton)
        case key(Key, Modifiers, next: Double)
        case volume(Command, next: Double)
        case tap(Command?)
        case text(since: Double)         // triangle: a tap is the keyboard, or a space in it; a hold is speech
        case step(Int, Int, next: Double)
        case shift
        case speaking
        case wheel, switcher, spent
    }
    private var owners: [PadButton: Owner] = [:]
    private var mouseHolds: [MouseButton: Int] = [:]
    private var previous: Set<PadButton> = []
    private var last: Double?
    private var chordSince: Double?, chordDone = false, chordTouched = false
    private var steps = [Stepper(), Stepper()], touched = [false, false], slots = SectorPicker(grace: 0.15)
    private var leftMotion = StickMotion(), rightMotion = StickMotion(), touch = TouchMotion()
    private var autoSpaced = false
    private var flickNext = 0.0
    /// After a mode change a stick counts again only once it has been back to the centre.
    private var armedFor = Mode.pointer, leftArmed = true, rightArmed = true

    public static let speakHold = 0.3
    static let repeatDelay = 0.38, repeatEvery = 0.05, volumeEvery = 0.09
    public static let pauseHold = 0.6

    public init() {}

    /// True while there is something to do even if the controller sends nothing new.
    public var needsTicks: Bool { !owners.isEmpty || !previous.isEmpty || chordSince != nil || slots.value != nil }

    // MARK: Step

    public mutating func step(_ reading: PadState, at now: Double) -> [Event] {
        var out: [Event] = []
        var pad = reading
        let dt = min(max(now - (last ?? now), 0), 0.05)
        last = now
        let buttons = digital(pad)
        defer { previous = buttons }

        pauseChord(buttons, now, &out)
        for b in PadButton.allCases where previous.contains(b) && !buttons.contains(b) { release(b, &out) }
        if isPaused { return out }

        arm(&pad, reading)
        choose(pad, now, &out)
        for b in PadButton.allCases where buttons.contains(b) && !previous.contains(b) { press(b, pad, now, &out) }
        repeats(now, &out)
        arm(&pad, reading)
        move(pad, buttons, dt, now, &out)
        return out
    }

    /// Triggers count as buttons past half way, and let go a little later than they press.
    private func digital(_ pad: PadState) -> Set<PadButton> {
        var b = pad.buttons
        b.remove(.l2); b.remove(.r2)
        if pad.l2 > (previous.contains(.l2) ? 0.3 : 0.5) { b.insert(.l2) }
        if pad.r2 > (previous.contains(.r2) ? 0.3 : 0.5) { b.insert(.r2) }
        return b
    }

    private mutating func arm(_ pad: inout PadState, _ reading: PadState) {
        if armedFor != mode { armedFor = mode; leftArmed = false; rightArmed = false }
        if reading.left.length < 0.25 { leftArmed = true }
        if reading.right.length < 0.25 { rightArmed = true }
        pad.left = leftArmed ? reading.left : Vec()
        pad.right = rightArmed ? reading.right : Vec()
    }

    // MARK: Pause

    private mutating func pauseChord(_ buttons: Set<PadButton>, _ now: Double, _ out: inout [Event]) {
        if buttons.contains(.l3), buttons.contains(.r3) {
            chordTouched = true
            let since = chordSince ?? now
            chordSince = since
            if !chordDone, now - since >= Self.pauseHold {
                chordDone = true
                out += setPaused(!isPaused)
            }
        } else {
            chordSince = nil; chordDone = false
            if !buttons.contains(.l3), !buttons.contains(.r3), !previous.contains(.l3), !previous.contains(.r3) { chordTouched = false }
        }
    }

    public mutating func setPaused(_ on: Bool) -> [Event] {
        guard on != isPaused else { return [] }
        let out = reset()
        isPaused = on
        return out + [.paused(on), .feel(on ? .off : .on)]
    }

    /// Lets go of everything. Call when the controller disappears so nothing stays pressed.
    public mutating func reset() -> [Event] {
        var out: [Event] = []
        for b in PadButton.allCases {
            if case .switcher? = owners[b] { out.append(.switcher(.cancel)); owners[b] = nil } else { release(b, &out, cancelled: true) }
        }
        // Buttons still physically down must be let go before they count again.
        mode = .pointer
        board = Keyboard(); forgetWord()
        slots.reset(); leftMotion.reset(); rightMotion.reset(); touch.reset()
        return out
    }

    // MARK: Buttons

    private mutating func press(_ b: PadButton, _ pad: PadState, _ now: Double, _ out: inout [Event]) {
        if isSpeaking {
            // Nothing else may move the text cursor meanwhile. Circle throws the words away.
            if b == .circle { isSpeaking = false; out += [.speak(.cancel), .feel(.off)] }
            owners[b] = .spent
            return
        }
        if isWriting, b == .circle { out += [.speak(.cancel), .feel(.off)]; owners[b] = .spent; return }
        if mode == .keyboard, b != .triangle, case .text? = owners[.triangle] {
            // A quick typist presses the next key before letting go of space.
            owners[.triangle] = .spent
            character(" ", &out)
        }
        // The same everywhere.
        switch b {
        case .l3: owners[b] = .tap(mode == .pointer ? .centerPointer : nil); return
        case .r3: owners[b] = .tap(nil); return
        case .create: run(.missionControl, &out); owners[b] = .spent; return
        default: break
        }
        switch mode {
        case .pointer: pressPointer(b, pad, now, &out)
        case .keyboard: pressKeyboard(b, pad, now, &out)
        case .wheel: pressWheel(b, now, &out)
        case .switcher: pressSwitcher(b, &out)
        }
        if owners[b] == nil { owners[b] = .spent }
    }

    private mutating func pressPointer(_ b: PadButton, _ pad: PadState, _ now: Double, _ out: inout [Event]) {
        switch b {
        case .cross, .r2: hold(.left, b, &out)
        case .square: hold(.right, b, &out)
        case .pad: hold(pad.touch2 == nil ? .left : .right, b, &out)
        case .triangle: owners[b] = .text(since: now)
        case .circle: key(.escape, b, now, &out)
        case .options: key(.enter, b, now, &out)
        case .up: key(.up, b, now, &out)
        case .down: key(.down, b, now, &out)
        case .left: key(.left, b, now, &out)
        case .right: key(.right, b, now, &out)
        case .l1: mode = .switcher; owners[b] = .switcher; flickNext = now; out.append(.switcher(.open))
        case .r1: mode = .wheel; page = 0; slots.reset(); owners[b] = .wheel; out.append(.feel(.bump))
        default: break
        }
    }

    private mutating func pressKeyboard(_ b: PadButton, _ pad: PadState, _ now: Double, _ out: inout [Event]) {
        switch b {
        case .cross, .r2: use(board.cell.cap, b, now, &out)
        case .square: use(.key(.delete), b, now, &out)
        case .triangle: owners[b] = .text(since: now)
        case .circle: closeKeyboard(); out.append(.feel(.off))
        case .options: use(.key(.enter), b, now, &out)
        case .l1: use(.key(.left), b, now, &out)
        case .r1: use(.key(.right), b, now, &out)
        case .l2: board.pressShift(); owners[b] = .shift
        case .up: step(0, -1, b, now, &out)
        case .down: step(0, 1, b, now, &out)
        case .left: step(-1, 0, b, now, &out)
        case .right: step(1, 0, b, now, &out)
        case .pad: forgetWord(); hold(pad.touch2 == nil ? .left : .right, b, &out)
        default: break
        }
    }

    private mutating func step(_ dx: Int, _ dy: Int, _ b: PadButton, _ now: Double, _ out: inout [Event]) {
        board.move(dx, dy)
        owners[b] = .step(dx, dy, next: now + Stepper.delay)
        out.append(.feel(.tick))
    }

    /// Presses a key of the on-screen keyboard.
    private mutating func use(_ cap: Cap, _ b: PadButton, _ now: Double, _ out: inout [Event]) {
        switch cap {
        case .char(let c): character(c, &out)
        case .space: character(" ", &out)
        case .shift: board.tapShift(at: now)
        case .caps: board.shift = board.shift == .locked ? .off : .locked
        case .symbols: board.symbols.toggle()
        case .modifier(let m): board.latch.formSymmetricDifference(m)
        case .suggestion(let i): acceptSuggestion(i, &out)
        case .key(let k):
            if k == .delete, board.latch.isEmpty { if !word.isEmpty { word.removeLast() }; autoSpaced = false } else { forgetWord() }
            // Holding shift with an arrow selects text, as on any keyboard.
            if board.shiftHeld, k != .delete { board.latch.insert(.shift); board.shiftUsed = true }
            key(k, b, now, &out)
        }
    }

    private mutating func pressWheel(_ b: PadButton, _ now: Double, _ out: inout [Event]) {
        switch b {
        case .cross:
            // Fires and leaves the wheel open, so Undo can be pressed five times in a row.
            guard let s = slots.value else { return }
            let c = Wheel.pages[page].commands[s]
            if c.takesOver { closeWheel() }
            run(c, &out)
        case .circle: closeWheel(); out.append(.feel(.off))
        case .left, .right:
            page = (page + (b == .right ? 1 : Wheel.pages.count - 1)) % Wheel.pages.count
            out.append(.feel(.tick))
        case .up, .down:
            let c: Command = b == .up ? .volumeUp : .volumeDown
            out.append(.run(c)); owners[b] = .volume(c, next: now + Self.repeatDelay)
        default: break
        }
    }

    private mutating func pressSwitcher(_ b: PadButton, _ out: inout [Event]) {
        switch b {
        case .r1, .right, .down: out.append(.switcher(.next))
        case .left, .up: out.append(.switcher(.previous))
        case .cross, .r2: mode = .pointer; out.append(.switcher(.choose)); owners[.l1] = .spent
        case .circle: mode = .pointer; out.append(.switcher(.cancel)); owners[.l1] = .spent
        default: break
        }
    }

    private mutating func release(_ b: PadButton, _ out: inout [Event], cancelled: Bool = false) {
        guard let owner = owners.removeValue(forKey: b) else { return }
        switch owner {
        case .mouse(let m):
            let n = (mouseHolds[m] ?? 1) - 1
            mouseHolds[m] = n
            if n == 0 { out.append(.mouse(m, false)) }
        case .key(let k, let mods, _): out.append(.key(k, mods, .up))
        case .tap(let command):
            guard !cancelled, !chordTouched else { return }
            if b == .r3 {
                if mode == .keyboard { acceptSuggestion(0, &out) } else if mode == .pointer { out += [.mouse(.middle, true), .mouse(.middle, false)] }
            } else if let command { run(command, &out) } else if mode == .keyboard {
                board.symbols.toggle()
                out.append(.feel(.bump))
            }
        case .wheel:
            guard mode == .wheel else { return }
            let s = slots.value
            closeWheel()
            if !cancelled, let s { run(Wheel.pages[page].commands[s], &out) }
        case .switcher:
            mode = .pointer
            out.append(.switcher(cancelled ? .cancel : .choose))
        case .text:
            guard !cancelled else { return }
            if mode == .pointer { openKeyboard(); out.append(.feel(.bump)) } else if mode == .keyboard { character(" ", &out) }
        case .shift: board.releaseShift(at: last ?? 0)
        case .speaking:
            guard isSpeaking else { return }
            isSpeaking = false
            out.append(.speak(cancelled ? .cancel : .finish))
        case .volume, .step, .spent: break
        }
    }

    private mutating func hold(_ m: MouseButton, _ b: PadButton, _ out: inout [Event]) {
        let n = mouseHolds[m] ?? 0
        mouseHolds[m] = n + 1
        owners[b] = .mouse(m)
        if n == 0 { out.append(.mouse(m, true)) }
    }

    private mutating func key(_ k: Key, _ b: PadButton, _ now: Double, _ out: inout [Event]) {
        let mods = mode == .keyboard ? board.latch : []
        if mode == .keyboard { board.latch = [] }
        out.append(.key(k, mods, .down))
        let repeating = k != .escape && k != .enter && k != .tab
        owners[b] = .key(k, mods, next: repeating ? now + Self.repeatDelay : .infinity)
    }

    private mutating func repeats(_ now: Double, _ out: inout [Event]) {
        for b in PadButton.allCases {
            switch owners[b] {
            case .key(let k, let mods, let next)? where now >= next:
                out.append(.key(k, mods, .again))
                if k == .delete, !word.isEmpty { word.removeLast() }
                owners[b] = .key(k, mods, next: now + Self.repeatEvery)
            case .text(let since)? where config.canSpeak && now - since >= Self.speakHold && (mode == .pointer || mode == .keyboard):
                owners[b] = .speaking
                isSpeaking = true
                board.latch = []; forgetWord()
                out.append(.speak(.start))
            case .step(let dx, let dy, let next)? where now >= next && mode == .keyboard:
                board.move(dx, dy)
                out.append(.feel(.tick)); owners[b] = .step(dx, dy, next: now + Stepper.every)
            case .volume(let c, let next)? where now >= next:
                out.append(.run(c)); owners[b] = .volume(c, next: now + Self.volumeEvery)
            default: break
            }
        }
    }

    private mutating func run(_ c: Command, _ out: inout [Event]) {
        out += [.run(c), .feel(.bump)]
        if c.wantsKeyboard { openKeyboard() }
    }

    private mutating func closeWheel() { mode = .pointer; slots.reset() }

    // MARK: Typing

    /// Opens the keyboard unless something else is in progress.
    public mutating func openKeyboard() {
        guard !isPaused, mode != .switcher else { return }
        slots.reset(); leftMotion.reset()
        board = Keyboard(); forgetWord()
        mode = .keyboard
    }

    public mutating func closeKeyboard() {
        guard mode == .keyboard else { return }
        mode = .pointer
        forgetWord()
    }

    public mutating func forgetWord() { word = ""; suggestions = []; autoSpaced = false }

    private mutating func character(_ c: String, _ out: inout [Event]) {
        // Shift for one letter waits through a space: it is meant for the next letter.
        defer { if c == " ", board.latch.isEmpty { board.shiftUsed = true } else { board.typed() } }
        if !board.latch.isEmpty {
            out.append(.type(c, board.isShifted ? board.latch.union(.shift) : board.latch))
            forgetWord()
            return
        }
        // "word " + "," becomes "word," when the space came from a suggestion.
        if autoSpaced, ".,?!;:".contains(c) { out.append(.erase(1)) }
        autoSpaced = false
        out.append(.type(c, []))
        if c.allSatisfy(\.isLetter) || (!word.isEmpty && "'’-".contains(c)) { word += c } else { word = ""; suggestions = [] }
    }

    private mutating func acceptSuggestion(_ i: Int, _ out: inout [Event]) {
        guard !word.isEmpty, suggestions.indices.contains(i) else { return }
        let s = suggestions[i]
        if s.hasPrefix(word) {
            out.append(.type(String(s.dropFirst(word.count)) + " ", []))
        } else {
            out += [.erase(word.count), .type(s + " ", [])]
        }
        forgetWord()
        autoSpaced = true
        out.append(.feel(.bump))
    }

    // MARK: Sticks and touchpad

    private mutating func choose(_ pad: PadState, _ now: Double, _ out: inout [Event]) {
        switch mode {
        case .keyboard:
            guard !isSpeaking else { return }
            for (i, v) in [pad.left, pad.right].enumerated() {
                // A light touch brings the highlight over to that stick; a real push moves it.
                let hand = Keyboard.Hand(rawValue: i)!
                var moved = false
                if v.length < 0.2 { touched[i] = false } else if v.length > 0.3, !touched[i] { touched[i] = true; moved = board.take(hand) }
                // A stick that is merely still held must not pull the highlight back.
                if let s = steps[i].update(v, at: now), !s.again || board.hand == hand {
                    _ = board.take(hand)
                    board.move(s.dx, s.dy); moved = true
                }
                if moved { out.append(.feel(.tick)) }
            }
        case .wheel:
            let stick = pad.left.length > pad.right.length ? pad.left : pad.right
            let before = slots.value
            slots.update(stick, at: now)
            if let s = slots.value, s != before { out.append(.feel(.tick)) }
        case .switcher:
            let x = abs(pad.left.x) > abs(pad.right.x) ? pad.left.x : pad.right.x
            if abs(x) < 0.4 { flickNext = min(flickNext, now) } else if abs(x) > 0.6, now >= flickNext {
                out.append(.switcher(x > 0 ? .next : .previous))
                flickNext = now + 0.24
            }
        case .pointer: break
        }
    }

    private mutating func move(_ pad: PadState, _ buttons: Set<PadButton>, _ dt: Double, _ now: Double, _ out: inout [Event]) {
        guard mode == .pointer || mode == .keyboard else { touch.reset(); return }
        let fine = mode == .pointer ? 1 - 0.8 * min(max((pad.l2 - 0.05) / 0.85, 0), 1) : 1
        var travel = Vec(), scroll = Vec()

        if mode == .pointer {
            let (v, amount) = leftMotion.velocity(pad.left, at: now)
            var k = config.pointerSpeed * fine * dt
            // Slow down over buttons and links, but never on a fast pass across the screen.
            if config.steadyOverButtons, overTarget, fine > 0.9 { k *= 0.45 + 0.55 * min(max((amount - 0.55) / 0.35, 0), 1) }
            travel = Vec(v.x, -v.y) * k
        }
        // In the keyboard the right stick chooses keys, so scrolling is left to the touchpad.
        if mode == .pointer {
            let (s, _) = rightMotion.velocity(pad.right, at: now)
            scroll = Vec(-s.x, s.y) * (config.scrollSpeed * fine * dt)
        }

        let t = touch.update(pad.touch1, pad.touch2, pressed: buttons.contains(.pad), dt: dt, at: now)
        travel = travel + Vec(t.move.x, -t.move.y) * (fine * config.pointerSpeed / 1500)
        scroll = scroll + Vec(t.scroll.x, -t.scroll.y) * (config.naturalScroll ? 1 : -1)

        if travel != Vec() { out.append(.move(travel)) }
        if scroll != Vec() { out.append(.scroll(scroll)) }
    }
}
