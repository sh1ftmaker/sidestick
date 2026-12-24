import AppKit
import CoreHaptics
import GameController
import SidestickCore

/// Reads the connected controller and drives its light, vibration and trigger feel.
final class Controller {
    private(set) var device: GCController?
    var onInput: () -> Void = {}
    var onChange: () -> Void = {}
    var vibrates = true
    /// Buttons pressed since the last read, so a tap shorter than one frame is never lost.
    private var tapped: Set<PadButton> = []
    private var haptics: CHHapticEngine?
    private var light: (Float, Float, Float)?

    var name: String { device.map { $0.vendorName?.replacingOccurrences(of: " Wireless Controller", with: "") ?? $0.productCategory } ?? "Controller" }
    var battery: Int? {
        guard let b = device?.battery, b.batteryState != .unknown || b.batteryLevel > 0 else { return nil }
        return Int((b.batteryLevel * 100).rounded())
    }

    func start() {
        GCController.shouldMonitorBackgroundEvents = true
        let center = NotificationCenter.default
        center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in self?.attach(n.object as? GCController) }
        center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] n in
            guard let self, let gone = n.object as? GCController, gone === device else { return }
            device = nil; haptics = nil; light = nil; tapped = []
            onChange()
            attach(GCController.controllers().first { $0 !== gone })
        }
        attach(GCController.controllers().first)
    }

    private func attach(_ c: GCController?) {
        guard let c, let pad = c.extendedGamepad, c !== device else { return }
        device?.extendedGamepad?.valueChangedHandler = nil
        device = c
        haptics = nil; light = nil
        // Create opens Mission Control here, so ask macOS not to hold it back for its own gesture.
        pad.buttonOptions?.preferredSystemGestureState = .disabled
        pad.valueChangedHandler = { [weak self] _, _ in
            guard let self else { return }
            tapped.formUnion(buttons())
            onInput()
        }
        onChange()
    }

    // MARK: Reading

    private func buttons() -> Set<PadButton> {
        guard let c = device, let p = c.extendedGamepad else { return [] }
        var b: Set<PadButton> = []
        func on(_ button: GCControllerButtonInput?, _ name: PadButton) { if button?.isPressed == true { b.insert(name) } }
        on(p.buttonA, .cross); on(p.buttonB, .circle); on(p.buttonX, .square); on(p.buttonY, .triangle)
        on(p.leftShoulder, .l1); on(p.rightShoulder, .r1)
        on(p.leftThumbstickButton, .l3); on(p.rightThumbstickButton, .r3)
        on(p.buttonMenu, .options); on(p.buttonOptions, .create)
        on(p.dpad.up, .up); on(p.dpad.down, .down); on(p.dpad.left, .left); on(p.dpad.right, .right)
        on(c.physicalInputProfile.buttons[GCInputDualShockTouchpadButton], .pad)
        return b
    }

    /// Whether anything is being touched. While paused, only the two stick buttons matter.
    func isActive(whilePaused paused: Bool) -> Bool {
        guard let c = device, let p = c.extendedGamepad else { return false }
        let b = buttons().union(tapped)
        if paused { return b.isSuperset(of: [.l3, .r3]) }
        return !b.isEmpty || vec(p.leftThumbstick).length > 0.1 || vec(p.rightThumbstick).length > 0.1 || p.leftTrigger.value > 0.05 || p.rightTrigger.value > 0.05
            || finger(c.physicalInputProfile.dpads[GCInputDualShockTouchpadOne]) != nil || finger(c.physicalInputProfile.dpads[GCInputDualShockTouchpadTwo]) != nil
    }

    func read() -> PadState {
        var s = PadState()
        guard let c = device, let p = c.extendedGamepad else { return s }
        s.buttons = buttons().union(tapped)
        tapped = []
        s.left = vec(p.leftThumbstick); s.right = vec(p.rightThumbstick)
        s.l2 = Double(p.leftTrigger.value); s.r2 = Double(p.rightTrigger.value)
        s.touch1 = finger(c.physicalInputProfile.dpads[GCInputDualShockTouchpadOne])
        s.touch2 = finger(c.physicalInputProfile.dpads[GCInputDualShockTouchpadTwo])
        return s
    }
    private func vec(_ d: GCControllerDirectionPad) -> Vec { Vec(Double(d.xAxis.value), Double(d.yAxis.value)) }
    /// A lifted finger reads as exactly zero.
    private func finger(_ d: GCControllerDirectionPad?) -> Vec? {
        guard let d else { return nil }
        let v = vec(d)
        return v == Vec() ? nil : v
    }

    // MARK: Feedback

    func setLight(_ r: Float, _ g: Float, _ b: Float) {
        guard let l = device?.light, light == nil || light! != (r, g, b) else { return }
        light = (r, g, b)
        l.color = GCColor(red: r, green: g, blue: b)
    }

    /// Gives R2 the break point of a mouse button.
    func setTriggerClick(_ on: Bool) {
        guard let t = (device?.extendedGamepad as? GCDualSenseGamepad)?.rightTrigger else { return }
        if on { t.setModeWeaponWithStartPosition(0.3, endPosition: 0.5, resistiveStrength: 0.55) } else { t.setModeOff() }
    }

    func feel(_ f: Feel) {
        guard vibrates, let c = device else { return }
        if haptics == nil {
            haptics = c.haptics?.createEngine(withLocality: .default)
            haptics?.isAutoShutdownEnabled = true
            haptics?.stoppedHandler = { [weak self] _ in DispatchQueue.main.async { self?.haptics = nil } }
        }
        guard let engine = haptics else { return }
        let beats: [(time: Double, strength: Float, sharp: Float)] = switch f {
        case .tick: [(0, 0.35, 0.9)]
        case .bump: [(0, 0.7, 0.6)]
        case .on: [(0, 0.5, 0.5), (0.11, 0.9, 0.7)]
        case .off: [(0, 0.9, 0.4), (0.11, 0.4, 0.2)]
        }
        let events = beats.map { b in
            CHHapticEvent(eventType: .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: b.strength),
                                                                    .init(parameterID: .hapticSharpness, value: b.sharp)], relativeTime: b.time)
        }
        do {
            try engine.start()
            try engine.makePlayer(with: CHHapticPattern(events: events, parameters: [])).start(atTime: CHHapticTimeImmediate)
        } catch { haptics = nil }
    }
}
