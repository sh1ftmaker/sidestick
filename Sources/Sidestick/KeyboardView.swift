import SidestickCore
import SwiftUI

struct KeyboardState: Equatable {
    var layer = Layer.lower, petal: Int?, stick = Vec(), latch: Modifiers = [], word = "", suggestions: [String] = [], chosen = 0, canSpeak = true
}

struct KeyboardView: View {
    static let size = CGSize(width: 712, height: 372)
    let state: KeyboardState

    var body: some View {
        Panel {
            HStack(spacing: 30) {
                flower.frame(width: 324, height: 324)
                VStack(alignment: .leading, spacing: 0) {
                    suggestions
                    Spacer(minLength: 0)
                    legend
                }.frame(width: 274, height: 316)
            }
            .padding(.leading, 26).padding(.trailing, 28)
            .frame(width: Self.size.width, height: Self.size.height)
        }
    }

    private var flower: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.035))
            if let p = state.petal { Wedge(index: p, inner: 56, outer: 160).fill(Style.raised) }
            ForEach(0..<8, id: \.self) { i in
                petal(i).offset(Style.offset(i, 113)).opacity(state.petal == nil || state.petal == i ? 1 : 0.42)
            }
            Circle().strokeBorder(Style.line, lineWidth: 1.5).frame(width: 84, height: 84)
            if !state.latch.isEmpty {
                Text(state.latch.symbols).font(Style.font(26, .bold)).foregroundStyle(Style.accent)
            }
            Circle().fill(Style.accent).frame(width: 15, height: 15)
                .offset(x: state.stick.x * 32, y: -state.stick.y * 32)
                .opacity(state.latch.isEmpty || state.petal != nil ? 1 : 0)
        }
    }

    private func petal(_ i: Int) -> some View {
        let chars = state.layer.petals[i], on = state.petal == i
        let places = [CGSize(width: -1, height: 0), CGSize(width: 0, height: -1), CGSize(width: 1, height: 0), CGSize(width: 0, height: 1)]
        return ZStack {
            ForEach(0..<4, id: \.self) { k in
                Text(chars[k]).font(Style.font(on ? 27 : 21, on ? .bold : .medium))
                    .foregroundStyle(on ? Style.face[k] : Style.text)
                    .offset(x: places[k].width * (on ? 25 : 20), y: places[k].height * (on ? 25 : 20))
            }
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.suggestions.isEmpty {
                HStack(spacing: 8) {
                    Glyph(kind: .symbol("l.joystick.fill"), size: 28)
                    Text("Tilt to a petal, then press the matching button")
                        .font(Style.font(15)).foregroundStyle(Style.quiet).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 4)
                if state.canSpeak {
                    HStack(spacing: 8) {
                        Glyph(kind: .face(1), size: 28)
                        Text("Hold to speak instead").font(Style.font(15)).foregroundStyle(Style.quiet)
                    }.padding(.top, 4)
                }
            } else {
                ForEach(Array(state.suggestions.prefix(3).enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 8) {
                        Text(s).font(Style.font(18, i == state.chosen ? .bold : .medium)).lineLimit(1)
                            .foregroundStyle(i == state.chosen ? Style.text : Style.quiet)
                        Spacer(minLength: 0)
                        if i == state.chosen, state.petal == nil { Glyph(kind: .face(3), size: 24) }
                    }
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(i == state.chosen ? Style.raised : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
    }

    private var legend: some View {
        Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 9) {
            GridRow { hint(.text("R1"), "Space"); hint(.text("L1"), "Delete") }
            GridRow { hint(.text("L2"), "Capitals", state.layer == .upper || state.layer == .more); hint(.text("R2"), "Symbols", state.layer == .symbols || state.layer == .more) }
            GridRow { hint(.symbol("line.3.horizontal"), "Return"); hint(.face(0), "Tab") }
            GridRow { hint(.text("L3"), "⌘ ⌥ ⌃", !state.latch.isEmpty); hint(.text("R3"), "Next word") }
            GridRow { hint(.face(1), "Close"); hint(.face(2), "Escape") }
        }
    }
    @ViewBuilder private func hint(_ g: Glyph.Kind, _ label: String, _ lit: Bool = false) -> some View {
        Glyph(kind: g, size: 25).frame(width: 34)
        Text(label).font(Style.font(15)).foregroundStyle(lit ? Style.accent : Style.quiet).lineLimit(1).frame(width: 84, alignment: .leading)
    }
}
