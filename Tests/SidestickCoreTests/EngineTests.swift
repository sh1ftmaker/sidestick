import Testing
@testable import SidestickCore

/// Plays controller input through the engine at 60 frames a second.
struct Rig {
    var engine = Engine(), pad = PadState(), t = 100.0
    var log: [Event] = []

    @discardableResult mutating func run(_ seconds: Double = 1.0 / 60) -> [Event] {
        var out: [Event] = []
        for _ in 0..<max(1, Int((seconds * 60).rounded())) { t += 1.0 / 60; out += engine.step(pad, at: t) }
        log += out
        return out
    }
    @discardableResult mutating func down(_ b: PadButton) -> [Event] { pad.buttons.insert(b); return run() }
    @discardableResult mutating func up(_ b: PadButton) -> [Event] { pad.buttons.remove(b); return run() }
    @discardableResult mutating func tap(_ b: PadButton) -> [Event] { down(b) + up(b) }
    /// Types with the flower keyboard, the way a thumb would.
    mutating func write(_ petal: Int, _ b: PadButton) {
        let a = Double(petal) * .pi / 4
        pad.left = Vec(sin(a), cos(a)); run(0.05)
        tap(b)
        pad.left = Vec(); run(0.2)
    }
    var typed: String {
        log.reduce(into: "") { s, e in
            switch e {
            case .type(let c, let m) where m.isEmpty: s += c
            case .erase(let n): s.removeLast(n)
            case .key(.delete, _, .down), .key(.delete, _, .again): if !s.isEmpty { s.removeLast() }
            default: break
            }
        }
    }
}
import Foundation

func distance(_ events: [Event]) -> Vec { events.reduce(Vec()) { if case .move(let d) = $1 { $0 + d } else { $0 } } }
func scrolled(_ events: [Event]) -> Vec { events.reduce(Vec()) { if case .scroll(let d) = $1 { $0 + d } else { $0 } } }
func without(_ events: [Event]) -> [Event] { events.filter { if case .feel = $0 { false } else { true } } }

@Suite struct Pointer {
    @Test func restingStickDoesNothing() {
        var r = Rig(); r.pad.left = Vec(0.06, -0.05); r.pad.right = Vec(-0.07, 0.03)
        #expect(r.run(2).isEmpty)
    }
    @Test func upIsUpAndRimIsFast() {
        var r = Rig(); r.run(); r.pad.left = Vec(0, 1)
        let d = distance(r.run(0.25))
        #expect(d.y < -330 && d.y > -420 && abs(d.x) < 0.001)
    }
    @Test func gentlePushIsSlow() {
        var r = Rig(); r.run(); r.pad.left = Vec(0.3, 0)
        let d = distance(r.run(1))
        #expect(d.x > 30 && d.x < 130)
    }
    @Test func l2MakesItPrecise() {
        var a = Rig(), b = Rig(); a.run(); b.run()
        a.pad.left = Vec(1, 0); b.pad.left = Vec(1, 0); b.pad.l2 = 1
        #expect(abs(distance(b.run(0.25)).x / distance(a.run(0.25)).x - 0.2) < 0.01)
    }
    @Test func slowsOverButtonsOnlyWhenAiming() {
        func go(_ m: Double, _ over: Bool) -> Double { var r = Rig(); r.run(); r.engine.overTarget = over; r.pad.left = Vec(m, 0); return distance(r.run(0.25)).x }
        #expect(abs(go(0.4, true) / go(0.4, false) - 0.45) < 0.01)
        #expect(abs(go(1, true) - go(1, false)) < 0.001)
    }
    @Test func rightStickUpShowsWhatIsAbove() {
        var r = Rig(); r.run(); r.pad.right = Vec(0, 1)
        #expect(scrolled(r.run(0.2)).y > 200)
    }
    @Test func crossClicksAndHoldsForDragging() {
        var r = Rig()
        #expect(r.down(.cross) == [.mouse(.left, true)])
        #expect(r.run(1).isEmpty)
        #expect(r.up(.cross) == [.mouse(.left, false)])
    }
    @Test func twoClickButtonsShareOneClick() {
        var r = Rig()
        #expect(r.down(.cross) == [.mouse(.left, true)])
        r.pad.r2 = 1; #expect(r.run().isEmpty)
        #expect(r.up(.cross).isEmpty)
        r.pad.r2 = 0; #expect(r.run() == [.mouse(.left, false)])
    }
    @Test func triggerDoesNotFlicker() {
        var r = Rig(); r.pad.r2 = 0.55
        #expect(r.run() == [.mouse(.left, true)])
        r.pad.r2 = 0.42; #expect(r.run().isEmpty)
        r.pad.r2 = 0.2; #expect(r.run() == [.mouse(.left, false)])
    }
    @Test func arrowsRepeatWhileHeld() {
        var r = Rig()
        #expect(r.down(.down) == [.key(.down, [], .down)])
        let again = r.run(1).filter { $0 == .key(.down, [], .again) }.count
        #expect(again >= 10 && again <= 14)
        #expect(r.up(.down) == [.key(.down, [], .up)])
    }
    @Test func sticksClickOnRelease() {
        var r = Rig()
        #expect(without(r.tap(.r3)) == [.mouse(.middle, true), .mouse(.middle, false)])
        #expect(without(r.tap(.l3)) == [.run(.centerPointer)])
    }
}

@Suite struct Touchpad {
    @Test func oneFingerMoves() {
        var r = Rig(); r.run(); r.pad.touch1 = Vec(-0.2, 0); r.run(0.1)
        var d = Vec()
        for i in 1...12 { r.pad.touch1 = Vec(-0.2 + Double(i) * 0.02, 0); d = d + distance(r.run()) }
        #expect(d.x > 100 && d.x < 400 && d.y == 0)
    }
    @Test func landingAndLiftingDoNotJump() {
        var r = Rig(); r.run(); r.pad.touch1 = Vec(0.9, 0.9); var e = r.run()
        r.pad.touch1 = nil; e += r.run(0.1); r.pad.touch1 = Vec(-0.9, -0.9); e += r.run(0.1)
        #expect(e.isEmpty)
    }
    @Test func twoFingersScrollNaturally() {
        var r = Rig(); r.run(); r.pad.touch1 = Vec(-0.2, 0.01); r.pad.touch2 = Vec(0.2, 0.01); r.run(0.1)
        r.pad.touch1!.y = 0.1; r.pad.touch2!.y = 0.1
        let e = r.run()
        #expect(scrolled(e).y < 0 && distance(e) == Vec())
    }
    @Test func pressClicksAndTwoFingerPressIsRightClick() {
        var r = Rig(); r.pad.touch1 = Vec(0.1, 0.1); r.run(0.1)
        #expect(r.tap(.pad) == [.mouse(.left, true), .mouse(.left, false)])
        r.pad.touch2 = Vec(0.4, 0.1); r.run(0.1)
        #expect(r.tap(.pad) == [.mouse(.right, true), .mouse(.right, false)])
    }
    @Test func pointerHoldsStillThroughAClick() {
        var r = Rig(); r.pad.touch1 = Vec(0.1, 0.1); r.run(0.1)
        r.pad.buttons.insert(.pad); r.pad.touch1 = Vec(0.13, 0.05)
        #expect(r.run() == [.mouse(.left, true)])
    }
}

@Suite struct Typing {
    @Test func everyCharacterIsOnTheRightPetal() {
        var r = Rig(); r.tap(.triangle); r.run(0.1)
        // h i on the flower: petal 1 is e f g h, petal 2 is i j k l; square triangle circle cross.
        r.write(1, .cross); r.write(2, .square)
        #expect(r.typed == "hi")
        r.pad.l2 = 1; r.write(0, .square); r.pad.l2 = 0
        r.pad.r2 = 1; r.write(0, .square); r.pad.r2 = 0
        r.tap(.r1)
        #expect(r.typed == "hiA1 ")
    }
    @Test func theAlphabetAndDigitsAreAllThere() {
        for layer in Layer.allCases { #expect(layer.petals.count == 8 && layer.petals.allSatisfy { $0.count == 4 }) }
        let all = Layer.allCases.flatMap { $0.petals.flatMap { $0 } }.joined()
        for v in 33...126 { let c = Character(UnicodeScalar(v)!); #expect(all.contains(c), "missing \(c)") }
    }
    @Test func earlyReleaseStillTypes() {
        var r = Rig(); r.tap(.triangle); r.pad.left = Vec(0, 1); r.run(0.05); r.pad.left = Vec(); r.run(0.05)
        r.tap(.square)
        #expect(r.typed == "a" && r.engine.mode == .keyboard)
    }
    @Test func acceptingASuggestionFinishesTheWord() {
        var r = Rig(); r.tap(.triangle); r.write(1, .cross); r.write(1, .square)      // "he"
        #expect(r.engine.word == "he")
        r.engine.suggestions = ["hello", "help"]
        r.tap(.r3); #expect(r.engine.suggestionIndex == 1)
        r.tap(.cross)
        #expect(r.typed == "help " && r.engine.word == "")
        r.write(6, .circle)                                                           // ","
        #expect(r.typed == "help,")
    }
    @Test func correctionReplacesTheWord() {
        var r = Rig(); r.tap(.triangle); r.write(1, .cross); r.write(4, .circle)      // "hs"
        r.engine.suggestions = ["His"]; r.tap(.cross)
        #expect(r.typed == "His ")
    }
    @Test func latchedCommandMakesAShortcut() {
        var r = Rig(); r.tap(.triangle); r.tap(.l3); r.log = []
        r.write(0, .circle)
        #expect(without(r.log) == [.type("c", .command)] && r.engine.latch == [])
    }
    @Test func backspaceRepeats() {
        var r = Rig(); r.tap(.triangle); r.log = []; r.down(.l1); r.run(1); r.up(.l1)
        #expect(r.log.filter { $0 == .key(.delete, [], .again) }.count > 8 && r.log.last == .key(.delete, [], .up))
    }
    @Test func pointerStickDoesNotMoveThePointer() {
        var r = Rig(); r.tap(.triangle); r.pad.left = Vec(1, 0)
        #expect(distance(r.run(0.5)) == Vec())
    }
    @Test func triangleClosesOnlyWhenNoPetalIsChosen() {
        var r = Rig(); r.tap(.triangle); r.write(0, .triangle)
        #expect(r.typed == "b" && r.engine.mode == .keyboard)
        r.tap(.triangle); #expect(r.engine.mode == .pointer)
    }
}

@Suite struct Speaking {
    @Test func holdingTriangleSpeaksAndTappingTypes() {
        var r = Rig(); r.down(.triangle)
        #expect(r.run(0.2).isEmpty)
        #expect(r.run(0.2) == [.speak(.start)] && r.engine.isSpeaking)
        #expect(r.run(2).isEmpty)
        #expect(r.up(.triangle) == [.speak(.finish)] && r.engine.mode == .pointer)
        r.tap(.triangle); #expect(r.engine.mode == .keyboard)
    }
    @Test func speakingKeepsTheKeyboardOpen() {
        var r = Rig(); r.tap(.triangle); r.down(.triangle); #expect(r.run(0.4) == [.speak(.start)])
        #expect(r.up(.triangle) == [.speak(.finish)] && r.engine.mode == .keyboard)
    }
    @Test func circleCancelsAndNothingElseGetsThrough() {
        var r = Rig(); r.down(.triangle); r.run(0.4)
        #expect((r.tap(.cross) + r.tap(.options) + r.tap(.r1) + r.tap(.l1)).isEmpty)
        #expect(without(r.tap(.circle)) == [.speak(.cancel)])
        #expect(r.up(.triangle).isEmpty && !r.engine.isSpeaking)
    }
    @Test func pausingStopsListening() {
        var r = Rig(); r.down(.triangle); r.run(0.4)
        #expect(r.engine.setPaused(true).contains(.speak(.cancel)) && !r.engine.isSpeaking)
    }
    @Test func withoutSpeechAHoldIsJustAPress() {
        var r = Rig(); r.engine.config.canSpeak = false; r.down(.triangle)
        #expect(r.run(1).isEmpty); r.up(.triangle); #expect(r.engine.mode == .keyboard)
    }
    @Test func pressesInAGameNeverFireLater() {
        var t = TapLatch(); t.note([.cross], paused: false); #expect(t.take([]) == [.cross]); #expect(t.take([]) == [])
        t.note([.square, .cross, .triangle], paused: true); #expect(t.take([]) == [])
        t.note([.cross], paused: false); t.note([], paused: true); #expect(t.isEmpty)
    }
}

@Suite struct Wheels {
    @Test func releaseRunsTheChosenCommand() {
        var r = Rig(); r.down(.r1); r.pad.right = Vec(0, 1); r.run(0.1)
        #expect(r.engine.slot == 0)
        #expect(without(r.up(.r1)) == [.run(.copy)] && r.engine.mode == .pointer)
    }
    @Test func centreCancels() {
        var r = Rig(); r.down(.r1); r.pad.right = Vec(0, 1); r.run(0.1); r.pad.right = Vec(); r.run(0.3)
        #expect(without(r.up(.r1)).isEmpty)
    }
    @Test func crossRepeatsWithoutClosing() {
        var r = Rig(); r.down(.r1); r.pad.left = Vec(-1, 0); r.run(0.1); r.log = []
        r.tap(.cross); r.tap(.cross)
        #expect(without(r.log) == [.run(.undo), .run(.undo)] && r.engine.mode == .wheel)
        r.tap(.circle); r.log = []; r.up(.r1)
        #expect(without(r.log).isEmpty)
    }
    @Test func stickMustRecentreAfterAModeChange() {
        var r = Rig(); r.down(.r1); r.pad.left = Vec(0, 1); r.run(0.1); r.up(.r1)
        #expect(distance(r.run(0.5)) == Vec())
        r.pad.left = Vec(); r.run(); r.pad.left = Vec(0, 1); #expect(distance(r.run(0.1)).y < 0)
        // Opening the wheel while moving must not choose anything either.
        r.down(.r1); r.run(0.3); #expect(r.engine.slot == nil)
    }
    @Test func pagesAndVolume() {
        var r = Rig(); r.down(.r1); r.tap(.left); #expect(Wheel.pages[r.engine.page].name == "System")
        r.tap(.right); r.tap(.right); #expect(Wheel.pages[r.engine.page].name == "Browse")
        #expect(r.tap(.up) == [.run(.volumeUp)])
    }
    @Test func spotlightBringsTheKeyboard() {
        var r = Rig(); r.down(.r1); r.tap(.left); r.pad.right = Vec(0.8, 0.8); r.run(0.1)
        #expect(without(r.up(.r1)) == [.run(.spotlight)] && r.engine.mode == .keyboard)
    }
    @Test func everyPageHasEightCommands() { for p in Wheel.pages { #expect(p.commands.count == 8) } }
}

@Suite struct Safety {
    @Test func switcherHoldsAndChooses() {
        var r = Rig()
        #expect(r.down(.l1) == [.switcher(.open)])
        #expect(r.tap(.r1) == [.switcher(.next)])
        r.pad.left = Vec(1, 0); #expect(r.run(0.6).filter { $0 == .switcher(.next) }.count == 3)
        r.pad.left = Vec(); #expect(r.up(.l1) == [.switcher(.choose)])
        #expect(r.engine.mode == .pointer)
    }
    @Test func switcherCancelDoesNotChooseLater() {
        var r = Rig(); r.down(.l1); #expect(r.tap(.circle) == [.switcher(.cancel)]); #expect(r.up(.l1).isEmpty)
    }
    @Test func pauseChord() {
        var r = Rig(); r.down(.l3); r.down(.r3); #expect(r.run(0.4).isEmpty)
        #expect(r.run(0.4).contains(.paused(true)))
        #expect(r.up(.l3).isEmpty && r.up(.r3).isEmpty)
        #expect(r.tap(.cross).isEmpty)
        r.down(.l3); r.down(.r3); #expect(r.run(0.8).contains(.paused(false)))
        #expect(without(r.up(.l3) + r.up(.r3)).isEmpty)
        #expect(r.tap(.cross).count == 2)
    }
    @Test func pausingLetsGoOfEverything() {
        var r = Rig(); r.down(.cross); r.down(.left)
        let e = r.engine.setPaused(true)
        #expect(e.contains(.mouse(.left, false)) && e.contains(.key(.left, [], .up)))
        #expect(r.up(.cross).isEmpty)
    }
    @Test func losingTheControllerCancelsTheSwitcher() {
        var r = Rig(); r.down(.l1); #expect(r.engine.reset() == [.switcher(.cancel)])
        #expect(r.engine.mode == .pointer)
    }
    @Test func randomMashingNeverLeavesAnythingHeld() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<150 {
            var r = Rig(), balance: [String: Int] = [:]
            for _ in 0..<200 {
                let b = PadButton.allCases.randomElement(using: &g)!
                if r.pad.buttons.contains(b) { r.pad.buttons.remove(b) } else { r.pad.buttons.insert(b) }
                r.pad.left = Vec(.random(in: -1...1, using: &g), .random(in: -1...1, using: &g))
                r.pad.r2 = .random(in: 0...1, using: &g); r.pad.l2 = .random(in: 0...1, using: &g)
                r.run(.random(in: 0.01...0.1, using: &g))
            }
            r.pad = PadState(); r.run(0.2); r.log += r.engine.reset()
            var command = 0
            for e in r.log {
                switch e {
                case .mouse(let m, let d): balance["\(m)", default: 0] += d ? 1 : -1
                case .key(let k, _, .down): balance[k.rawValue, default: 0] += 1
                case .key(let k, _, .up): balance[k.rawValue, default: 0] -= 1
                case .switcher(.open): command += 1
                case .switcher(.choose), .switcher(.cancel): command -= 1
                case .speak(.start): balance["speech", default: 0] += 1
                case .speak: balance["speech", default: 0] -= 1
                default: break
                }
            }
            #expect(command == 0 && balance.values.allSatisfy { $0 == 0 }, "\(balance) \(command)")
        }
    }
}
