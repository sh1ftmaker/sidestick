import AppKit
import Carbon.HIToolbox
import SidestickCore

/// Posts mouse and keyboard events to macOS. Needs the Accessibility permission.
final class Injector {
    let keyMap = KeyMap()
    /// Replaceable so the event stream can be checked without touching the real screen.
    var post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }

    private let source: CGEventSource? = {
        let s = CGEventSource(stateID: .hidSystemState)
        s?.localEventsSuppressionInterval = 0       // never block the real mouse and keyboard
        return s
    }()
    private var remainder = Vec(), scrollRemainder = Vec()
    private var down: Set<MouseButton> = []
    private var clickCount: Int64 = 1, lastClick = 0.0, lastClickAt = CGPoint.zero

    var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    // MARK: Mouse

    func move(_ d: Vec) {
        let from = pointer
        let want = Vec(d.x + remainder.x, d.y + remainder.y)
        let whole = Vec(want.x.rounded(.towardZero), want.y.rounded(.towardZero))
        remainder = want - whole
        guard whole != Vec() else { return }
        moveTo(Self.clamp(CGPoint(x: from.x + whole.x, y: from.y + whole.y), from: from), delta: whole)
    }

    func moveTo(_ p: CGPoint, delta: Vec = Vec()) {
        let (type, button): (CGEventType, CGMouseButton) =
            down.contains(.left) ? (.leftMouseDragged, .left) : down.contains(.right) ? (.rightMouseDragged, .right)
            : down.contains(.middle) ? (.otherMouseDragged, .center) : (.mouseMoved, .left)
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        // The true push, even at a screen edge: the Dock and hot corners look at it.
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y))
        if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: clickCount) }
        post(e)
    }

    /// Keeps the pointer on a screen, sliding along edges instead of sticking.
    static func clamp(_ p: CGPoint, from: CGPoint, screens: [CGRect] = displays()) -> CGPoint {
        if screens.isEmpty || screens.contains(where: { $0.contains(p) }) { return p }
        let options = screens.map { r in CGPoint(x: min(max(p.x, r.minX), r.maxX - 1), y: min(max(p.y, r.minY), r.maxY - 1)) }
        return options.min { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) }!
    }

    static func displays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).map(CGDisplayBounds)
    }

    func mouse(_ b: MouseButton, _ isDown: Bool, at now: Double) {
        let p = pointer
        if isDown {
            down.insert(b)
            let again = b == .left && now - lastClick < NSEvent.doubleClickInterval && hypot(p.x - lastClickAt.x, p.y - lastClickAt.y) < 6
            clickCount = again ? clickCount + 1 : 1
            lastClick = now; lastClickAt = p
        } else { down.remove(b) }
        let (type, button): (CGEventType, CGMouseButton) = switch b {
        case .left: (isDown ? .leftMouseDown : .leftMouseUp, .left)
        case .right: (isDown ? .rightMouseDown : .rightMouseUp, .right)
        case .middle: (isDown ? .otherMouseDown : .otherMouseUp, .center)
        }
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: clickCount)
        post(e)
    }

    func scroll(_ d: Vec) {
        let want = d + scrollRemainder
        let whole = Vec(want.x.rounded(.towardZero), want.y.rounded(.towardZero))
        scrollRemainder = want - whole
        guard whole != Vec(), let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                              wheel1: Int32(whole.y), wheel2: Int32(whole.x), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        post(e)
    }

    // MARK: Keyboard

    func key(_ k: Key, _ mods: Modifiers, _ phase: KeyPhase) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: k.code, keyDown: phase != .up) else { return }
        e.flags = mods.flags.union(k.extraFlags)
        if phase == .again { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        post(e)
    }

    func type(_ text: String, _ mods: Modifiers = []) {
        for c in text {
            let s = String(c)
            // For a shortcut, the plain key matters: Command-Shift-Z is the Z key, not a capital Z.
            let stroke = keyMap.stroke(for: mods.isEmpty ? s : s.lowercased()) ?? (s == " " ? (CGKeyCode(kVK_Space), []) : nil)
            for isDown in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: stroke?.code ?? 0, keyDown: isDown) else { continue }
                e.flags = (stroke?.flags ?? []).union(mods.flags)
                if stroke == nil {
                    guard mods.isEmpty else { continue }
                    let utf16 = Array(s.utf16)
                    e.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                }
                post(e)
            }
        }
    }

    func erase(_ n: Int) { for _ in 0..<n { key(.delete, [], .down); key(.delete, [], .up) } }

    // MARK: App switcher (the real Command-Tab)

    func switcher(_ s: SwitcherStep) {
        switch s {
        case .open: command(true); tab([])
        case .next: tab([])
        case .previous: tab(.shift)
        case .choose: command(false)
        case .cancel:
            key(.escape, .command, .down); key(.escape, .command, .up)
            command(false)
        }
    }
    private func tab(_ extra: Modifiers) { key(.tab, extra.union(.command), .down); key(.tab, extra.union(.command), .up) }
    private func command(_ isDown: Bool) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: isDown) else { return }
        e.flags = isDown ? .maskCommand : []
        post(e)
    }

    // MARK: Media keys

    func media(_ code: Int32) {
        for isDown in [true, false] {
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: isDown ? 0xA00 : 0xB00), timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 8, data1: Int(code) << 16 | (isDown ? 0xA : 0xB) << 8, data2: -1)
            if let c = e?.cgEvent { post(c) }
        }
    }
}
