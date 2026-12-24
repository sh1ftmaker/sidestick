import AppKit
import AVFoundation
import Carbon.HIToolbox
import IOKit.pwr_mgt
import QuartzCore
import ServiceManagement
import SidestickCore
import SwiftUI
import os

/// What happened, for finding faults: `log stream --predicate 'subsystem == "app.sidestick.mac"'`.
/// Never contains anything typed.
let journal = Logger(subsystem: "app.sidestick.mac", category: "app")

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Pause: Equatable { case user, game(String) }

    private var engine = Engine()
    private let settings = Settings(), controller = Controller(), injector = Injector(), screen = ScreenReader()
    private lazy var commands = Commands(injector, screen)
    private let keyboard = Overlay(), wheel = Overlay(), speech = Overlay(), guide = Overlay(), notice = Overlay(), ping = Overlay()

    private var item: NSStatusItem!
    private var link: CADisplayLink?
    private var lastTick = 0.0, quietSince = 0.0, lastAwake = -100.0
    private var trusted = false, setup: SetupWindow?, trustTimer: Timer?

    private var pause: Pause? { didSet { controller.isPaused = pause != nil } }
    private var takenOver: pid_t?               // a game the user chose to control with Sidestick anyway
    private var shownKeyboard: KeyboardState?, shownWheel: WheelState?
    private var typingAt = CGPoint.zero, lastLook = 0.0       // where the text box is, if the app will not say
    private var speaking: SpeakState?, shownSpeech: SpeakState?, listener: AnyObject?
    private var suggestedFor = "", volume: Int?, volumeUntil = 0.0
    private var guideOpen = false, swallow = false
    private var lastAim = 0.0, aimedAt = CGPoint(x: -1, y: -1)
    private var leftDownAt: CGPoint?
    private var noticeTurn = 0

    // MARK: Start and stop

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        applySettings()

        commands.showGuide = { [weak self] in self?.showGuide() }
        commands.pointerMoved = { [weak self] in self?.showPing() }
        controller.onInput = { [weak self] in self?.wake() }
        controller.onChange = { [weak self] in self?.controllerChanged() }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.appCameForward(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.letGo() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.makeLink() }
        makeLink()
        checkTrust(first: true)
        controller.start()
        updateIcon()
    }

    func applicationWillTerminate(_ n: Notification) { letGo(); controller.setTriggerClick(false) }

    /// Opening the app again from Finder or Spotlight shows the controls, since there is no Dock icon to click.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if trusted { showGuide() } else { showSetup() }
        return false
    }

    private func letGo() { perform(engine.reset()); drawOverlays() }

    private func applySettings() {
        engine.config.pointerSpeed = 1500 * Settings.speeds[min(max(settings.pointerSpeed, 0), 2)].factor
        engine.config.scrollSpeed = 2400 * Settings.speeds[min(max(settings.scrollSpeed, 0), 2)].factor
        if #available(macOS 26, *) {} else { engine.config.canSpeak = false }
        engine.config.steadyOverButtons = settings.steady
        engine.config.naturalScroll = UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        controller.vibrates = settings.vibration
        dressController()
    }

    // MARK: Permission

    private func checkTrust(first: Bool = false) {
        let now = AXIsProcessTrusted()
        if now, !trusted {
            trusted = true
            journal.notice("permission given")
            setup?.close(); setup = nil
            if !settings.seenGuide { settings.seenGuide = true; showGuide() } else if !first { say("checkmark.circle.fill", "Sidestick is ready", nil) }
            appCameForward(NSWorkspace.shared.frontmostApplication)
        } else if !now, trusted || first {
            trusted = false
            journal.notice("no permission")
            letGo()
            showSetup()
        }
        updateIcon(); dressController()
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: trusted ? 10 : 1, repeats: false) { [weak self] _ in self?.checkTrust() }
        trustTimer?.tolerance = trusted ? 5 : 0.3
    }

    private func showSetup() {
        if setup == nil { setup = SetupWindow() }
        setup?.present()
    }

    // MARK: Controller

    private func controllerChanged() {
        journal.notice("controller: \(self.controller.device == nil ? "none" : self.controller.name, privacy: .public)")
        if controller.device != nil {
            say("gamecontroller.fill", "\(controller.name) connected", trusted ? engine.config.canSpeak ? "Hold R1 for commands, tap △ to type, hold △ to speak" : "Hold R1 for commands, △ to type" : "Waiting for permission to control this Mac")
            appCameForward(NSWorkspace.shared.frontmostApplication)
        } else {
            letGo()
            say("gamecontroller", "Controller disconnected", nil)
        }
        dressController(); updateIcon()
    }

    /// The light bar shows the mode: blue pointer, violet keyboard, amber wheel, faint while paused.
    private func dressController() {
        guard trusted, pause == nil else { controller.setTriggerClick(false); controller.setLight(0.03, 0.03, 0.04); return }
        controller.setTriggerClick(settings.triggerClick && engine.mode != .keyboard)
        if speaking != nil { controller.setLight(1, 0.05, 0.05); return }
        switch engine.mode {
        case .pointer: controller.setLight(0.05, 0.25, 1)
        case .keyboard: controller.setLight(0.55, 0.1, 1)
        case .wheel, .switcher: controller.setLight(1, 0.42, 0)
        }
    }

    // MARK: Games

    private func appCameForward(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        if app.processIdentifier != takenOver { takenOver = nil }
        let id = app.bundleIdentifier ?? app.localizedName ?? ""
        let hands = settings.pauseChoice(id) ?? Games.isGame(app)
        if hands, takenOver == nil, pause == nil {
            pause = .game(app.localizedName ?? "this app")
            perform(engine.setPaused(true))
        } else if !hands, case .game? = pause {
            pause = nil
            perform(engine.setPaused(false))
        }
        updateIcon()
    }

    private func pauseChanged(_ on: Bool) {
        journal.notice("paused: \(on)")
        if on { if pause == nil { pause = .user } } else {
            if case .game? = pause { takenOver = NSWorkspace.shared.frontmostApplication?.processIdentifier }
            pause = nil
        }
        switch pause {
        case .game(let name): say("gamecontroller.fill", "\(name) has the controller", "Hold L3 + R3 to take it back")
        case .user: say("pause.circle.fill", "Sidestick paused", "Hold L3 + R3 to resume")
        case nil: say("cursorarrow.motionlines", "Sidestick is on", nil)
        }
        dressController(); updateIcon()
    }

    // MARK: Frame loop

    private func makeLink() {
        link?.invalidate()
        link = (NSScreen.main ?? NSScreen.screens.first)?.displayLink(target: self, selector: #selector(frame))
        link?.add(to: .main, forMode: .common)          // keeps going while a menu is open
    }

    /// Controller input arrived. Runs the loop only while there is something to do.
    private func wake() {
        guard trusted else { return }
        let now = CACurrentMediaTime()
        if link?.isPaused == false {
            // The display link stops while the screen sleeps, so keep going without it and wake the screen.
            if now - lastTick > 0.25 { stayAwake(now); tick(now) }
            return
        }
        guard controller.isActive else { return }
        quietSince = now
        link?.isPaused = false
        if link == nil { tick(now) }
    }

    @objc private func frame(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        tick(now)
        if engine.needsTicks || controller.isActive || volume != nil { quietSince = now } else if now - quietSince > 0.5 { l.isPaused = true }
    }

    private func tick(_ now: Double) {
        lastTick = now
        guard trusted else { return }
        var pad = controller.read()
        let pressing = !pad.buttons.isEmpty || pad.l2 > 0.5 || pad.r2 > 0.5
        if guideOpen, pressing, !swallow { hideGuide(); swallow = true }        // that press only closes the guide
        if swallow { if pressing { pad.buttons = []; pad.l2 = 0; pad.r2 = 0 } else { swallow = false } }
        if pressing || pad.left.length > 0.2 || pad.right.length > 0.2 || pad.touch1 != nil, pause == nil { stayAwake(now) }

        let mode = engine.mode
        perform(engine.step(pad, at: now), now)
        if volume != nil, now > volumeUntil { volume = nil }
        suggest()
        aim(now)
        if shownKeyboard != nil || speaking != nil, now - lastLook > 0.3 { lastLook = now; keepClear() }
        if engine.mode != mode { dressController(); journal.notice("mode: \(String(describing: self.engine.mode), privacy: .public)") }
        drawOverlays()
    }

    /// Controller use does not count as activity for macOS, so say so now and then.
    private func stayAwake(_ now: Double) {
        guard now - lastAwake > 15 else { return }
        lastAwake = now
        var id = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("Sidestick controller input" as CFString, kIOPMUserActiveLocal, &id)
    }

    private func perform(_ events: [Event], _ now: Double = CACurrentMediaTime()) {
        for e in events {
            switch e {
            case .move(let d): injector.move(d)
            case .scroll(let d): injector.scroll(d)
            case .mouse(let b, let down):
                injector.mouse(b, down, at: now)
                if down { journal.notice("click: \(String(describing: b), privacy: .public)") }
                if b == .left, engine.mode == .keyboard { typingAt = injector.pointer; lookSoon() }
                if b == .left { down ? (leftDownAt = injector.pointer) : clicked() }
            case .key(let k, let m, let phase): injector.key(k, m, phase)
            case .type(let s, let m): injector.type(s, m)
            case .erase(let n): injector.erase(n)
            case .switcher(let s): injector.switcher(s)
            case .feel(let f): controller.feel(f)
            case .speak(let step): speak(step)
            case .paused(let on): pauseChanged(on)
            case .run(let c):
                journal.notice("command: \(c.rawValue, privacy: .public)")
                commands.run(c)
                if c == .volumeUp || c == .volumeDown {
                    volume = Commands.volume(); volumeUntil = now + 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in if self?.volume != nil { self?.volume = Commands.volume() } }
                }
            }
        }
    }

    // MARK: Help while pointing and typing

    /// After a click in a one-line text field, brings up the keyboard.
    private func clicked() {
        defer { leftDownAt = nil }
        guard settings.autoKeyboard, engine.mode == .pointer, pause == nil, let from = leftDownAt else { return }
        let p = injector.pointer
        guard hypot(p.x - from.x, p.y - from.y) < 4 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.screen.focus { [weak self] f in
                // Only when the click landed in the field that has focus.
                guard let self, f.isField, let box = f.box, engine.mode == .pointer, box.insetBy(dx: -8, dy: -8).contains(p) else { return }
                engine.openKeyboard()
                dressController(); drawOverlays()
            }
        }
    }

    private func aim(_ now: Double) {
        guard settings.steady, engine.mode == .pointer, pause == nil else { engine.overTarget = false; return }
        let p = injector.pointer
        guard p != aimedAt, now - lastAim > 0.07 else { return }
        lastAim = now; aimedAt = p
        screen.isClickable(at: p) { [weak self] in self?.engine.overTarget = $0 }
    }

    private func suggest() {
        // Never look at, or show, what is typed into a password field.
        let word = engine.mode == .keyboard && !IsSecureEventInputEnabled() ? engine.word : ""
        guard word != suggestedFor else { return }
        suggestedFor = word
        engine.suggestions = Words.suggestions(for: word)
    }

    // MARK: Overlays

    private var wantedScale: CGFloat { settings.large ? 1.4 : 1 }

    private func drawOverlays() {
        // Speech takes the keyboard's place while it listens.
        if engine.mode == .keyboard, speaking == nil {
            let s = KeyboardState(layer: engine.layer, petal: engine.petal, stick: engine.petal == nil && engine.stick.length < 0.12 ? Vec() : engine.stick,
                                  latch: engine.latch, word: suggestedFor, suggestions: engine.suggestions, chosen: engine.suggestionIndex, canSpeak: engine.config.canSpeak)
            if s != shownKeyboard { open(keyboard, KeyboardView(state: s), KeyboardView.size, first: shownKeyboard == nil); shownKeyboard = s }
        } else if shownKeyboard != nil { shownKeyboard = nil; keyboard.hide() }

        if let s = speaking {
            if s != shownSpeech { open(speech, SpeakView(state: s), SpeakView.size, first: shownSpeech == nil); shownSpeech = s }
        } else if shownSpeech != nil { shownSpeech = nil; speech.hide() }

        if engine.mode == .wheel {
            let s = WheelState(page: engine.page, slot: engine.slot, volume: volume)
            if s != shownWheel, let on = NSScreen.underPointer {
                let opening = shownWheel == nil
                shownWheel = s
                wheel.scale = on.scale(for: WheelView.size, wanted: wantedScale)
                wheel.update(WheelView(state: s), size: WheelView.size)
                if opening { wheel.show(at: .centre, on: on) }
            }
        } else if shownWheel != nil { shownWheel = nil; wheel.hide() }
    }

    private func open(_ overlay: Overlay, _ view: some View, _ size: CGSize, first: Bool) {
        overlay.update(view, size: size)
        guard first else { return }
        typingAt = injector.pointer         // most likely the box was just clicked
        lookSoon()
        // A busy app can take a while to answer. Do not wait for it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in if !overlay.isShown { self?.place(ScreenReader.Focus()) } }
    }

    /// Looks for the text box now, and again shortly: focus settles a moment after a click, and some apps are slow to answer.
    private func lookSoon() {
        keepClear()
        for wait in [0.15, 0.5, 1.2] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.keepClear() } }
    }

    /// Moves the keyboard or the speech panel off whatever is being typed into.
    private func keepClear() {
        guard engine.mode == .keyboard || speaking != nil else { return }
        screen.focus { [weak self] in self?.place($0) }
    }

    private func place(_ f: ScreenReader.Focus) {
        guard let primary = NSScreen.screens.first?.frame.height else { return }
        let isSpeech = speaking != nil
        guard isSpeech || engine.mode == .keyboard else { return }
        func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: primary - r.maxY, width: r.width, height: r.height) }
        let spot = up((f.caret ?? CGRect(origin: typingAt, size: .zero)).insetBy(dx: -240, dy: -34))
        let look = f.box.map(up) ?? spot
        guard let on = NSScreen.screens.max(by: { $0.frame.intersection(look).size.area < $1.frame.intersection(look).size.area }) else { return }
        var avoid = [spot]
        // Half a screen of text cannot be kept clear, so then only the line with the cursor counts.
        if let box = f.box.map(up), box.height < on.visibleFrame.height * 0.5 { avoid.insert(box, at: 0) }
        let overlay = isSpeech ? speech : keyboard, size = isSpeech ? SpeakView.size : KeyboardView.size
        let scale = on.scale(for: size, wanted: wantedScale), full = CGSize(width: size.width * scale, height: size.height * scale)
        let to = Placement.frame(size: full, in: on.visibleFrame, avoid: avoid, window: f.window.map(up), current: overlay.isShown ? overlay.frame : nil)
        guard !overlay.isShown || to != overlay.frame else { return }
        overlay.scale = to.width / size.width
        overlay.show(in: to)
        journal.notice("placed by \(f.box != nil ? "text box" : "pointer", privacy: .public), clear: \(!avoid.contains { $0.intersects(to) })")
    }

    // MARK: Speech

    private func speak(_ step: SpeakStep) {
        guard #available(macOS 26, *) else { return }
        switch step {
        case .start:
            guard speaking == nil else { return }           // still writing the last one
            if IsSecureEventInputEnabled() { return say("lock.fill", "Speaking is off in password fields", "Tap △ to type it instead") }
            switch Listener.microphone {
            case .authorized: break
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { [weak self] in if ok { self?.say("mic.fill", "Ready to listen", "Hold △ and speak") } } }
                return
            default:
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                return say("mic.slash.fill", "Sidestick cannot use the microphone", "Turn it on in the list that just opened")
            }
            MainActor.assumeIsolated {
                let l = Listener()
                l.onChange = { [weak self] words, level, fetching in
                    guard let self, speaking != nil, speaking?.step != .writing else { return }
                    if speaking?.step == .starting { controller.feel(.bump) }          // the cue to start talking
                    speaking = SpeakState(step: fetching ? .fetching : .listening, words: words, level: (level * 12).rounded() / 12)
                    drawOverlays()
                }
                speaking = SpeakState()
                if let problem = l.start() { speaking = nil; return say("mic.slash.fill", problem, nil) }
                listener = l
            }
            journal.notice("speech: listening")
        case .finish:
            guard let l = listener as? Listener else { return }
            listener = nil
            speaking?.step = .writing; speaking?.level = 0
            Task { @MainActor [weak self] in
                let outcome = await l.finish()
                guard let self else { return }
                speaking = nil
                switch outcome {
                case .text(let t): write(t)
                case .nothing: say("mic", "Didn't catch that", "Hold △ while you speak")
                case .failed(let why): say("exclamationmark.triangle.fill", why, nil)
                }
                journal.notice("speech: done")
                dressController(); drawOverlays()
            }
        case .cancel:
            (listener as? Listener).map { l in MainActor.assumeIsolated { l.cancel() } }
            listener = nil; speaking = nil
        }
        dressController(); drawOverlays()
    }

    /// Types what was said, with a space first when it follows straight on from other text.
    private func write(_ text: String) {
        screen.focus { [weak self] f in
            guard let self, pause == nil, !IsSecureEventInputEnabled() else { return }
            let joined = f.before.map { !$0.isWhitespace && !"([{\"'“‘/@#".contains($0) } ?? false
            injector.type((joined ? " " : "") + text)
        }
    }

    private func showGuide() {
        guard let on = NSScreen.underPointer else { return }
        guide.scale = on.scale(for: GuideView.size, wanted: wantedScale)
        guide.update(GuideView(), size: GuideView.size)
        guide.show(at: .centre, on: on)
        guideOpen = true
        swallow = true          // whatever opened it must be let go first
        // A real mouse click or key closes it too.
        guideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] _ in self?.hideGuide() }
        wake()
    }
    private var guideMonitor: Any?
    private func hideGuide() {
        guideOpen = false
        guide.hide()
        if let m = guideMonitor { NSEvent.removeMonitor(m); guideMonitor = nil }
    }

    private func say(_ symbol: String, _ title: String, _ detail: String?) {
        guard let on = NSScreen.underPointer else { return }
        let v = NoticeView(notice: Notice(symbol: symbol, title: title, detail: detail))
        let size = NSHostingView(rootView: v).fittingSize
        notice.scale = on.scale(for: size, wanted: wantedScale)
        notice.update(v, size: size)
        notice.show(at: .top, on: on)
        noticeTurn += 1
        let mine = noticeTurn
        DispatchQueue.main.asyncAfter(deadline: .now() + (detail == nil ? 1.6 : 3)) { [weak self] in if self?.noticeTurn == mine { self?.notice.hide() } }
    }

    private func showPing() {
        // The pointer has only just been told to move; ask again on the next turn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, let on = NSScreen.underPointer else { return }
            let size = CGSize(width: 190, height: 190)
            ping.update(PingView().id(UUID()), size: size)
            ping.show(at: .point(NSEvent.mouseLocation), on: on)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.ping.hide() }
        }
    }

    // MARK: Menu

    private func updateIcon() {
        let on = trusted && controller.device != nil && pause == nil
        let image = NSImage(systemSymbolName: on ? "gamecontroller.fill" : "gamecontroller", accessibilityDescription: "Sidestick")
        item?.button?.image = image
        item?.button?.appearsDisabled = !on
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = !trusted ? "Needs permission to control this Mac"
            : controller.device == nil ? "No controller connected"
            : controller.name + (controller.battery.map { ", \($0)% battery" } ?? "")
        menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        if !trusted { add(menu, "Give Permission…") { [weak self] in self?.showSetup() } }
        if case .game(let name)? = pause { menu.addItem(withTitle: "\(name) has the controller", action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        if trusted {
            add(menu, pause == nil ? "Pause" : "Resume") { [weak self] in guard let self else { return }; perform(engine.setPaused(pause == nil)) }
        }
        add(menu, "Show Controls") { [weak self] in self?.showGuide() }
        if let app = NSWorkspace.shared.frontmostApplication, let name = app.localizedName, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let id = app.bundleIdentifier ?? name, now = settings.pauseChoice(id) ?? Games.isGame(app)
            add(menu, "Always Pause in \(name)", on: now) { [weak self] in
                self?.settings.setPauseChoice(id, !now)
                self?.takenOver = nil
                self?.appCameForward(app)
            }
        }
        menu.addItem(.separator())
        for (title, path) in [("Pointer Speed", \Settings.pointerSpeed), ("Scroll Speed", \Settings.scrollSpeed)] {
            let sub = NSMenu()
            for (i, s) in Settings.speeds.enumerated() {
                add(sub, s.name, on: settings[keyPath: path] == i) { [weak self] in self?.settings[keyPath: path] = i; self?.applySettings() }
            }
            let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
        }
        for (title, path) in [("Slow Down Over Buttons", \Settings.steady), ("Open Keyboard in Text Fields", \Settings.autoKeyboard), ("Vibration", \Settings.vibration),
                              ("R2 Feels Like a Click", \Settings.triggerClick), ("Large Overlays", \Settings.large)] {
            add(menu, title, on: settings[keyPath: path]) { [weak self] in self?.settings[keyPath: path].toggle(); self?.applySettings() }
        }
        menu.addItem(.separator())
        let login = SMAppService.mainApp
        add(menu, "Open at Login", on: login.status == .enabled) { [weak self] in
            do { login.status == .enabled ? try login.unregister() : try login.register() } catch { self?.say("exclamationmark.triangle.fill", "Could not change Open at Login", error.localizedDescription) }
        }
        add(menu, "Quit Sidestick") { NSApp.terminate(nil) }
    }

    private func add(_ menu: NSMenu, _ title: String, on: Bool = false, _ run: @escaping () -> Void) {
        let i = ActionItem(title: title, run: run)
        i.state = on ? .on : .off
        menu.addItem(i)
    }
}

extension CGSize { var area: CGFloat { width * height } }

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// Asks once for the Accessibility permission. The last thing that needs a mouse.
final class SetupWindow {
    private let window: NSWindow
    init() {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false; window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = "Set up Sidestick"
        window.contentView = NSHostingView(rootView: SetupView())
        window.setContentSize(window.contentView!.fittingSize)
        window.center()
    }
    func present() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    func close() { window.close() }
}

struct SetupView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 46)).foregroundStyle(Style.accent)
            Text("Let Sidestick move the pointer").font(Style.font(23, .bold)).foregroundStyle(Style.text)
            Text("macOS asks before an app may click and type for you. Turn on Sidestick in the Accessibility list, and from then on the controller does the rest.")
                .font(Style.font(15)).foregroundStyle(Style.quiet).multilineTextAlignment(.center).frame(width: 350).fixedSize(horizontal: false, vertical: true)
            Button {
                AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary)
                CGRequestPostEventAccess()
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            } label: { Text("Open Accessibility Settings").font(Style.font(16, .semibold)).padding(.horizontal, 10).padding(.vertical, 5) }
                .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)
        }
        .padding(.horizontal, 44).padding(.top, 44).padding(.bottom, 36)
        .background(Color(red: 0.075, green: 0.082, blue: 0.105))
    }
}
