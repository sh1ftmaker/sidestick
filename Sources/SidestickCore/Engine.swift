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
    /// Set by the app while the pointer is over something clickable.
    public var overTarget = false
    public var suggestions: [String] = [] { didSet { if suggestions != oldValue { suggestionIndex = 0 } } }

    public private(set) var mode = Mode.pointer
    public private(set) var isPaused = false
    public private(set) var isSpeaking = false
    public private(set) var layer = Layer.lower
    public private(set) var latch: Modifiers = []
    public private(set) var word = ""
    public private(set) var suggestionIndex = 0
    public private(set) var page = 0
    public private(set) var stick = Vec()
    public var petal: Int? { petals.value }
    public var slot: Int? { slots.value }

    /// Who a held button belongs to. A press always ends the way it began, even if the mode changed meanwhile.
    private enum Owner {
        case mouse(MouseButton)
        case key(Key, Modifiers, next: Double)
        case volume(Command, next: Double)
        case tap(Command?)
        case text(since: Double)         // triangle: a tap is the keyboard, a hold is speech
        case speaking
        case wheel, switcher, spent
    }
    private var owners: [PadButton: Owner] = [:]
    private var mouseHolds: [MouseButton: Int] = [:]
    private var previous: Set<PadButton> = []
    private var last: Double?
    private var chordSince: Double?, chordDone = false, chordTouched = false
    private var petals = SectorPicker(grace: 0.12), slots = SectorPicker(grace: 0.15)
    private var leftMotion = StickMotion(), rightMotion = StickMotion(), touch = TouchMotion()
    private var autoSpaced = false
    private var flickNext = 0.0
    /// After a mode change a stick counts again only once it has been back to the centre.
    private var armedFor = Mode.pointer, leftArmed = true, rightArmed = true

    public static let speakHold = 0.3
    static let repeatDelay = 0.38, repeatEvery = 0.05, volumeEvery = 0.09
    static let latches: [Modifiers] = [[], .command, .option, .control, [.command, .shift]]
    public static let pauseHold = 0.6

    public init() {}

    /// True while there is something to do even if the controller sends nothing new.
    public var needsTicks: Bool { !owners.isEmpty || !previous.isEmpty || chordSince != nil || petals.value != nil || slots.value != nil }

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

        layer = buttons.contains(.l2) ? (buttons.contains(.r2) ? .more : .upper) : (buttons.contains(.r2) ? .symbols : .lower)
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
        latch = []; forgetWord()
        petals.reset(); slots.reset(); leftMotion.reset(); rightMotion.reset(); touch.reset()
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
        let position: Int? = [.square: 0, .triangle: 1, .circle: 2, .cross: 3][b]
        if let position, let petal = petals.value { character(layer.petals[petal][position], &out); return }
        switch b {
        case .triangle: owners[b] = .text(since: now)
        case .cross: acceptSuggestion(&out)
        case .square: forgetWord(); key(.tab, b, now, &out)
        case .circle: forgetWord(); key(.escape, b, now, &out)
        case .l1:
            if latch.isEmpty, !word.isEmpty { word.removeLast() }
            autoSpaced = false
            key(.delete, b, now, &out)
        case .r1: character(" ", &out)
        case .options: forgetWord(); key(.enter, b, now, &out)
        case .up: forgetWord(); key(.up, b, now, &out)
        case .down: forgetWord(); key(.down, b, now, &out)
        case .left: forgetWord(); key(.left, b, now, &out)
        case .right: forgetWord(); key(.right, b, now, &out)
        case .pad: forgetWord(); hold(pad.touch2 == nil ? .left : .right, b, &out)
        default: break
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
                if mode == .keyboard { nextSuggestion(&out) } else if mode == .pointer { out += [.mouse(.middle, true), .mouse(.middle, false)] }
            } else if let command { run(command, &out) } else if mode == .keyboard {
                let i = Self.latches.firstIndex(of: latch) ?? 0
                latch = Self.latches[(i + 1) % Self.latches.count]
                out.append(.feel(.tick))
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
            if mode == .pointer { openKeyboard() } else if mode == .keyboard { closeKeyboard() } else { return }
            out.append(.feel(.bump))
        case .speaking:
            guard isSpeaking else { return }
            isSpeaking = false
            out.append(.speak(cancelled ? .cancel : .finish))
        case .volume, .spent: break
        }
    }

    private mutating func hold(_ m: MouseButton, _ b: PadButton, _ out: inout [Event]) {
        let n = mouseHolds[m] ?? 0
        mouseHolds[m] = n + 1
        owners[b] = .mouse(m)
        if n == 0 { out.append(.mouse(m, true)) }
    }

    private mutating func key(_ k: Key, _ b: PadButton, _ now: Double, _ out: inout [Event]) {
        let mods = latch
        latch = []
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
                latch = []; forgetWord()
                out.append(.speak(.start))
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
        slots.reset(); petals.reset(); leftMotion.reset()
        latch = []; forgetWord()
        mode = .keyboard
    }

    public mutating func closeKeyboard() {
        guard mode == .keyboard else { return }
        mode = .pointer
        petals.reset(); latch = []; forgetWord()
    }

    public mutating func forgetWord() { word = ""; suggestions = []; autoSpaced = false }

    private mutating func character(_ c: String, _ out: inout [Event]) {
        if !latch.isEmpty {
            out.append(.type(c, latch))
            latch = []; forgetWord()
            return
        }
        // "word " + "," becomes "word," when the space came from a suggestion.
        if autoSpaced, ".,?!;:".contains(c) { out.append(.erase(1)) }
        autoSpaced = false
        out.append(.type(c, []))
        if c.allSatisfy(\.isLetter) || (!word.isEmpty && "'’-".contains(c)) { word += c } else { word = ""; suggestions = [] }
    }

    private mutating func nextSuggestion(_ out: inout [Event]) {
        guard suggestions.count > 1 else { return }
        suggestionIndex = (suggestionIndex + 1) % suggestions.count
        out.append(.feel(.tick))
    }

    private mutating func acceptSuggestion(_ out: inout [Event]) {
        guard !word.isEmpty, suggestions.indices.contains(suggestionIndex) else { return }
        let s = suggestions[suggestionIndex]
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
            stick = pad.left
            let before = petals.value
            petals.update(pad.left, at: now)
            if let p = petals.value, p != before { out.append(.feel(.tick)) }
        case .wheel:
            stick = pad.left.length > pad.right.length ? pad.left : pad.right
            let before = slots.value
            slots.update(stick, at: now)
            if let s = slots.value, s != before { out.append(.feel(.tick)) }
        case .switcher:
            let x = abs(pad.left.x) > abs(pad.right.x) ? pad.left.x : pad.right.x
            if abs(x) < 0.4 { flickNext = min(flickNext, now) } else if abs(x) > 0.6, now >= flickNext {
                out.append(.switcher(x > 0 ? .next : .previous))
                flickNext = now + 0.24
            }
        case .pointer: stick = Vec()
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
        let (s, _) = rightMotion.velocity(pad.right, at: now)
        scroll = Vec(-s.x, s.y) * (config.scrollSpeed * fine * dt)

        let t = touch.update(pad.touch1, pad.touch2, pressed: buttons.contains(.pad), dt: dt, at: now)
        travel = travel + Vec(t.move.x, -t.move.y) * (fine * config.pointerSpeed / 1500)
        scroll = scroll + Vec(t.scroll.x, -t.scroll.y) * (config.naturalScroll ? 1 : -1)

        if travel != Vec() { out.append(.move(travel)) }
        if scroll != Vec() { out.append(.scroll(scroll)) }
    }
}
