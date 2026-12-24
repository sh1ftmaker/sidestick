import AppKit
import SidestickCore
import Testing
@testable import Sidestick

/// Catches events instead of posting them, so the real pointer and keyboard are never touched.
@MainActor final class Catcher {
    let injector = Injector()
    var events: [CGEvent] = []
    init() { injector.post = { [unowned self] in events.append($0) } }
}

@MainActor @Suite(.serialized) struct Output {
    /// Feeds every character on the on-screen keyboard into a real text view and reads back what it shows.
    @Test func everyCharacterArrivesInATextView() {
        _ = NSApplication.shared
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100)), c = Catcher()
        for off in [\NSTextView.isAutomaticQuoteSubstitutionEnabled, \.isAutomaticDashSubstitutionEnabled, \.isAutomaticTextReplacementEnabled, \.isAutomaticSpellingCorrectionEnabled] { view[keyPath: off] = false }
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        window.makeFirstResponder(view)
        let caps = [(false, false), (false, true), (true, false)].flatMap { p in (1...4).flatMap { Board.row($0, symbols: p.0, shift: p.1) } }
        for text in caps.compactMap({ if case .char(let c) = $0.cap { c } else { nil } }) + [" "] {
            view.string = ""; c.events = []
            c.injector.type(text)
            for e in c.events { if let n = NSEvent(cgEvent: e), n.type == .keyDown { view.insertText(n.characters ?? "", replacementRange: NSRange(location: NSNotFound, length: 0)) } }
            #expect(view.string == text, "wanted \(text), got \(view.string)")
        }
    }
    @Test func shortcutsUseThePlainKey() {
        let c = Catcher()
        c.injector.type("z", [.command, .shift])
        #expect(c.events.count == 2)
        let n = NSEvent(cgEvent: c.events[0])!
        #expect(n.charactersIgnoringModifiers?.lowercased() == "z" && n.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift])
    }
    @Test func switcherHoldsCommandUntilChosen() {
        let c = Catcher()
        for s in [SwitcherStep.open, .next, .previous, .choose] { c.injector.switcher(s) }
        #expect(c.events.first?.flags.contains(.maskCommand) == true && c.events.last?.flags.contains(.maskCommand) == false)
        #expect(c.events.first?.type == .flagsChanged && c.events.last?.type == .flagsChanged)
        #expect(c.events.dropFirst().dropLast().allSatisfy { $0.flags.contains(.maskCommand) })
    }
    @Test func quickSecondClickIsADoubleClick() {
        let c = Catcher()
        func count() -> Int64 { c.events.last!.getIntegerValueField(.mouseEventClickState) }
        c.injector.mouse(.left, true, at: 1); #expect(count() == 1); c.injector.mouse(.left, false, at: 1.05)
        c.injector.mouse(.left, true, at: 1.2); #expect(count() == 2); c.injector.mouse(.left, false, at: 1.25); #expect(count() == 2)
        c.injector.mouse(.left, true, at: 5); #expect(count() == 1)
    }
    @Test func holdingTurnsMovesIntoDrags() {
        let c = Catcher()
        c.injector.move(Vec(3, 0)); #expect(c.events.last?.type == .mouseMoved)
        c.injector.mouse(.left, true, at: 1); c.injector.move(Vec(3, 0)); #expect(c.events.last?.type == .leftMouseDragged)
        c.injector.mouse(.left, false, at: 2); c.injector.move(Vec(3, 0)); #expect(c.events.last?.type == .mouseMoved)
    }
    @Test func slowMovesAddUp() {
        let c = Catcher()
        for _ in 0..<10 { c.injector.move(Vec(0.3, 0)) }
        #expect(c.events.reduce(0) { $0 + $1.getIntegerValueField(.mouseEventDeltaX) } >= 2)
    }
    @Test func pointerStaysOnScreensAndSlidesAlongEdges() {
        let a = CGRect(x: 0, y: 0, width: 1000, height: 800), b = CGRect(x: 1000, y: 200, width: 500, height: 400)
        func go(_ x: Double, _ y: Double) -> CGPoint { Injector.clamp(CGPoint(x: x, y: y), from: .zero, screens: [a, b]) }
        #expect(go(-20, 300) == CGPoint(x: 0, y: 300))
        #expect(go(1100, 300) == CGPoint(x: 1100, y: 300))
        #expect(go(500, 900) == CGPoint(x: 500, y: 799))
    }
    @Test func suggestionsFinishAndFix() {
        #expect(Words.suggestions(for: "hel").allSatisfy { $0.lowercased().hasPrefix("hel") } && !Words.suggestions(for: "hel").isEmpty)
        #expect(Words.suggestions(for: "teh").contains("the"))
        #expect(Words.suggestions(for: "Hel").allSatisfy { $0.first == "H" })
        #expect(Words.suggestions(for: "h").isEmpty)
    }
    @Test func gamesAreToldApart() {
        #expect(Games.isGame(id: "com.studio.game", name: "Game", path: "/Applications/Game.app/x", category: "public.app-category.action-games"))
        #expect(Games.isGame(id: nil, name: "ffxiiiimg.exe", path: nil, category: nil))
        #expect(Games.isGame(id: nil, name: "FINAL FANTASY XIII", path: "/Applications/Uncork.app/Contents/Resources/engine/bin/wine", category: nil))
        #expect(!Games.isGame(id: "app.uncork.launcher", name: "Uncork", path: nil, category: "public.app-category.games"))
        #expect(!Games.isGame(id: "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app/Contents/MacOS/Safari", category: "public.app-category.productivity"))
        #expect(!Games.isGame(id: "x", name: "Winery", path: "/Users/winefan/Applications/Notes.app/Contents/MacOS/Notes", category: nil))
    }
    @Test func everySymbolExists() {
        for c in Command.allCases { #expect(NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil) != nil, "\(c.symbol)") }
    }
}
