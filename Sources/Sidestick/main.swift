import AppKit
import SidestickCore
import SwiftUI

/// Draws every overlay to image files, for checking how they look.
@MainActor func render(to folder: String) {
    func save(_ name: String, _ v: some View) {
        let r = ImageRenderer(content: v.padding(20).background(LinearGradient(colors: [.orange, .teal], startPoint: .top, endPoint: .bottom)))
        r.scale = 2
        guard let i = r.cgImage, let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return }
        try? d.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    func board(_ focus: Spot, _ waiting: Spot, symbols: Bool = false, shift: Bool = false, latch: Modifiers = [], _ words: [String] = []) -> KeyboardView {
        KeyboardView(state: KeyboardState(rows: (0..<Board.rows).map { Board.row($0, symbols: symbols, shift: shift, suggestions: words.count) }, focus: focus, waiting: waiting,
                                          latch: latch, shifted: shift, locked: false, symbols: symbols, suggestions: words, canSpeak: true))
    }
    save("keyboard", board(Spot(3, 3), Spot(3, 8)))
    save("keyboard-word", board(Spot(3, 9), Spot(2, 3), ["hello", "help", "helpful"]))
    save("keyboard-shift", board(Spot(5, 5), Spot(3, 8), shift: true, latch: .command))
    save("keyboard-symbols", board(Spot(2, 4), Spot(3, 8), symbols: true))
    save("speak", SpeakView(state: SpeakState(step: .listening, words: "Can you move the meeting to Thursday", level: 0.7)))
    save("speak-writing", SpeakView(state: SpeakState(step: .writing)))
    save("speak-start", SpeakView(state: SpeakState(step: .listening)))
    save("wheel", WheelView(state: WheelState()))
    save("wheel-window", WheelView(state: WheelState(page: 2, slot: 2)))
    save("wheel-system", WheelView(state: WheelState(page: 3, slot: 0)))
    save("notice", NoticeView(notice: Notice(symbol: "gamecontroller.fill", title: "DualSense connected", detail: "80% battery")))
    save("guide", GuideView())
    save("setup", SetupView())
}

/// The app icon: a thumbstick pushed towards the top left, where a pointer is waiting.
struct IconView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.50, blue: 1.0), Color(red: 0.08, green: 0.16, blue: 0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: 824, height: 824)
            Circle().fill(Color(red: 0.04, green: 0.07, blue: 0.22)).frame(width: 560, height: 560)
            Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 10).frame(width: 560, height: 560)
            Circle().fill(LinearGradient(colors: [Color(white: 0.99), Color(white: 0.78)], startPoint: .top, endPoint: .bottom))
                .frame(width: 380, height: 380).shadow(color: .black.opacity(0.55), radius: 26, y: 20).offset(x: 34, y: 34)
            Image(systemName: "cursorarrow").font(.system(size: 210, weight: .semibold)).foregroundStyle(Color(red: 0.10, green: 0.22, blue: 0.68)).offset(x: 40, y: 40)
        }.frame(width: 1024, height: 1024)
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > i + 1 {
    MainActor.assumeIsolated {
        if let c = ImageRenderer(content: IconView()).cgImage { try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
    }
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
    MainActor.assumeIsolated { render(to: CommandLine.arguments[i + 1]) }
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
