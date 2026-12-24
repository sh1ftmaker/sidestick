import SidestickCore
import SwiftUI

struct KeyboardState: Equatable {
    var rows: [[Cell]], focus: Spot, waiting: Spot
    var latch: Modifiers = [], shifted = false, locked = false, symbols = false
    var suggestions: [String] = [], canSpeak = true
}

/// A Mac keyboard for two thumbs. Every shortcut is printed on the key it presses, so there is nothing to memorise.
struct KeyboardView: View {
    static let size = CGSize(width: 780, height: 362)
    private static let key = CGSize(width: 55, height: 48), gap: CGFloat = 6, split: CGFloat = 12
    let state: KeyboardState

    var body: some View {
        Panel(radius: 28) {
            VStack(spacing: Self.gap) {
                top.frame(height: 44).padding(.bottom, 4)
                ForEach(1..<Board.rows, id: \.self) { r in
                    HStack(spacing: Self.gap) {
                        ForEach(state.rows[r], id: \.col) { c in
                            keycap(r, c).padding(.leading, c.col == Board.middle ? Self.split : 0)
                        }
                    }
                }
            }.frame(width: Self.size.width, height: Self.size.height)
        }
    }

    // MARK: Top strip

    @ViewBuilder private var top: some View {
        HStack(spacing: Self.gap) {
            if state.suggestions.isEmpty {
                HStack(spacing: 18) {
                    HStack(spacing: 6) { Glyph(kind: .symbol("l.joystick.fill"), size: 27); Glyph(kind: .symbol("r.joystick.fill"), size: 27); Text("Choose a key") }
                    HStack(spacing: 6) { Glyph(kind: .face(3), size: 27); Text("or"); Glyph(kind: .text("R2"), size: 27); Text("Type it") }
                    if state.canSpeak { HStack(spacing: 6) { Glyph(kind: .face(1), size: 27); Text("Hold to speak") } }
                }
                Spacer(minLength: 0)
            } else {
                ForEach(state.rows[0], id: \.col) { c in
                    if case .suggestion(let i) = c.cap, state.suggestions.indices.contains(i) {
                        let on = isFocus(0, c)
                        HStack(spacing: 8) {
                            Text(state.suggestions[i]).font(Style.font(18, .semibold)).lineLimit(1).foregroundStyle(on ? Self.ink : Style.text)
                            if i == 0 { hint("R3", on) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(on ? Style.accent : Style.raised, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                }
                if state.suggestions.count < 3 { Spacer(minLength: 0) }
            }
            HStack(spacing: 6) { Glyph(kind: .face(2), size: 27); Text("Close") }.padding(.leading, 10)
        }
        .font(Style.font(15)).foregroundStyle(Style.quiet)
        .frame(width: 12 * Self.key.width + 11 * Self.gap + Self.split)
    }

    // MARK: Keys

    private static let ink = Color(red: 0.04, green: 0.07, blue: 0.13)
    private func isFocus(_ r: Int, _ c: Cell) -> Bool { state.focus.row == r && c.columns.contains(state.focus.col) }

    private func keycap(_ r: Int, _ c: Cell) -> some View {
        let on = isFocus(r, c), waits = !on && state.waiting.row == r && c.columns.contains(state.waiting.col), lit = isLit(c.cap)
        let isLetter: Bool = if case .char = c.cap { true } else { false }
        let width = CGFloat(c.span) * Self.key.width + CGFloat(c.span - 1) * Self.gap + (c.columns.contains(Board.middle) && c.col < Board.middle ? Self.split : 0)
        return label(c.cap, on, lit)
            .frame(width: width, height: Self.key.height)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(on ? Style.accent : lit ? Style.accent.opacity(0.28) : isLetter || c.cap == .space ? Style.raised : Style.raised.opacity(0.5))
                    .shadow(color: .black.opacity(on ? 0.45 : 0), radius: 7, y: 3)
            }
            .overlay { if waits { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Style.accent.opacity(0.75), lineWidth: 2) } }
            .scaleEffect(on ? 1 + 0.1 / CGFloat(c.span) : 1)
            .zIndex(on ? 1 : 0)
    }

    private func isLit(_ cap: Cap) -> Bool {
        switch cap {
        case .shift: state.shifted && !state.locked
        case .caps: state.locked
        case .symbols: state.symbols
        case .modifier(let m): state.latch.contains(m)
        default: false
        }
    }

    @ViewBuilder private func label(_ cap: Cap, _ on: Bool, _ lit: Bool) -> some View {
        let ink = on ? Self.ink : lit ? Style.accent : Style.text
        switch cap {
        case .char(let s): Text(s).font(Style.font(23, on ? .bold : .medium)).foregroundStyle(ink)
        case .space:
            HStack(spacing: 9) { hint(1, on); Text("space").font(Style.font(16)).foregroundStyle(ink) }
        case .shift: icon(state.shifted && !state.locked ? "shift.fill" : "shift", "L2", ink, on)
        case .caps: icon(state.locked ? "capslock.fill" : "capslock", nil, ink, on)
        case .symbols: word(state.symbols ? "abc" : "#+=", "L3", ink, on)
        case .modifier(let m): Text(m.symbols).font(Style.font(20)).foregroundStyle(ink)
        case .key(.delete): VStack(spacing: 1) { Image(systemName: "delete.left").font(.system(size: 17, weight: .medium)).foregroundStyle(ink); hint(0, on) }
        case .key(.enter):
            VStack(spacing: 3) {
                Image(systemName: "return").font(.system(size: 17, weight: .medium)).foregroundStyle(ink)
                Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .black)).foregroundStyle(on ? Self.ink.opacity(0.75) : Style.quiet)
            }
        case .key(.tab): Text("tab").font(Style.font(15)).foregroundStyle(ink)
        case .key(.escape): Text("esc").font(Style.font(15)).foregroundStyle(ink)
        case .key(.left): icon("arrow.left", "L1", ink, on)
        case .key(.right): icon("arrow.right", "R1", ink, on)
        case .key(.up): icon("arrow.up", nil, ink, on)
        case .key(.down): icon("arrow.down", nil, ink, on)
        case .suggestion: EmptyView()
        }
    }
    private func icon(_ symbol: String, _ button: String?, _ ink: Color, _ on: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(ink)
            if let button { hint(button, on) }
        }
    }
    private func word(_ s: String, _ button: String, _ ink: Color, _ on: Bool) -> some View {
        VStack(spacing: 0) { Text(s).font(Style.font(15)).foregroundStyle(ink); hint(button, on) }
    }
    /// The controller button that presses this key from anywhere.
    private func hint(_ button: String, _ on: Bool) -> some View {
        Text(button).font(Style.font(12, .bold)).foregroundStyle(on ? Self.ink.opacity(0.75) : Style.quiet)
    }
    private func hint(_ face: Int, _ on: Bool) -> some View {
        Image(systemName: Style.faceSymbols[face]).font(.system(size: 12, weight: .black)).foregroundStyle(on ? Self.ink.opacity(0.75) : Style.face[face])
    }
}
