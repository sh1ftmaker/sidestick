import AppKit
import AudioToolbox
import Carbon.HIToolbox
import SidestickCore

/// Carries out wheel commands.
final class Commands {
    let injector: Injector, screen: ScreenReader
    var showGuide: () -> Void = {}
    var pointerMoved: () -> Void = {}
    init(_ injector: Injector, _ screen: ScreenReader) { self.injector = injector; self.screen = screen }

    func run(_ c: Command) {
        switch c {
        case .spotlight: hotKey(64) ?? { injector.type(" ", .command) }()
        case .previousSpace: hotKey(79) ?? { arrow(.left) }()
        case .nextSpace: hotKey(81) ?? { arrow(.right) }()
        case .nextTab: press(.tab, .control)
        case .previousTab: press(.tab, [.control, .shift])
        case .missionControl: expose([])
        case .showDesktop: expose(["1"])
        case .tileLeft: screen.tile(CGRect(x: 0, y: 0, width: 0.5, height: 1))
        case .tileRight: screen.tile(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        case .fill: screen.tile(CGRect(x: 0, y: 0, width: 1, height: 1))
        case .playPause: injector.media(16)
        case .volumeUp: injector.media(0)
        case .volumeDown: injector.media(1)
        case .guide: showGuide()
        case .centerPointer:
            screen.window { [self] f in
                let area = f ?? CGDisplayBounds(CGMainDisplayID())
                injector.moveTo(CGPoint(x: area.midX.rounded(), y: area.midY.rounded()))
                pointerMoved()
            }
        default: if let s = c.shortcut { injector.type(s.character, s.modifiers) }
        }
    }

    private func press(_ k: Key, _ m: Modifiers) { injector.key(k, m, .down); injector.key(k, m, .up) }
    private func arrow(_ k: Key) { press(k, .control) }

    /// Mission Control is an app; an argument of 1 asks it for the desktop.
    private func expose(_ arguments: [String]) {
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = arguments
        c.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: c)
    }

    /// Presses a system shortcut as set in System Settings > Keyboard. Nil when it has never been changed.
    private func hotKey(_ id: Int) -> Void? {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys"),
              let entry = all[String(id)] as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
              let p = (entry["value"] as? [String: Any])?["parameters"] as? [NSNumber], p.count == 3 else { return nil }
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(truncating: p[1]), keyDown: down) else { return nil }
            e.flags = CGEventFlags(rawValue: p[2].uint64Value)
            injector.post(e)
        }
        return ()
    }

    /// Output volume in percent, or nil when the output has no volume control.
    static func volume() -> Int? {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &device) == noErr else { return nil }
        var v = Float32(0)
        size = 4
        a = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr else { return nil }
        return Int((v * 100).rounded())
    }
}

/// Finishes and corrects words with the Mac's own dictionary. Nothing leaves the computer and nothing is stored.
enum Words {
    static func suggestions(for word: String) -> [String] {
        guard word.count >= 2 else { return [] }
        let checker = NSSpellChecker.shared, range = NSRange(location: 0, length: (word as NSString).length)
        let language = checker.language()
        // Ways to finish the word come first. A correction helps only when nothing starts this way.
        var all = checker.completions(forPartialWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0) ?? []
        if all.isEmpty {
            if let fix = checker.correction(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0) { all.append(fix) }
            all += checker.guesses(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0) ?? []
        }
        var seen: Set<String> = [word], out: [String] = []
        for var s in all where out.count < 3 {
            if word.count > 1, word == word.uppercased(), word != word.lowercased() { s = s.uppercased() } else if word.first!.isUppercase { s = s.prefix(1).uppercased() + s.dropFirst() }
            if seen.insert(s).inserted { out.append(s) }
        }
        return out
    }
}

/// Decides when a game is in front and should have the controller to itself.
enum Games {
    static let launchers: Set<String> = ["com.valvesoftware.steam", "app.uncork.launcher", "com.epicgames.EpicGamesLauncher", "com.gog.galaxy"]
    static func isGame(id: String?, name: String?, path: String?, category: String?) -> Bool {
        if let id, launchers.contains(id) { return false }
        if category?.hasSuffix("games") == true { return true }
        // Windows programs running through Wine have no Mac category.
        return name?.lowercased().hasSuffix(".exe") == true || path?.split(separator: "/").last?.lowercased().hasPrefix("wine") == true
    }
    static func isGame(_ app: NSRunningApplication) -> Bool {
        isGame(id: app.bundleIdentifier, name: app.localizedName, path: app.executableURL?.path,
               category: app.bundleURL.flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String)
    }
}
