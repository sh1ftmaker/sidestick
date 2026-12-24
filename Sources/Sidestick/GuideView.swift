import SwiftUI

/// The controls on one page: a drawing of the controller with a line to every label.
struct GuideView: View {
    static let size = CGSize(width: 1060, height: 616)

    private struct Call: Identifiable {
        let id: Int, glyph: Glyph.Kind, title: String, note: String, y: CGFloat, to: CGPoint?
    }
    // Points on the drawing, relative to its centre.
    private let left: [Call] = [
        Call(id: 0, glyph: .text("L2"), title: "Slow, exact pointer", note: "Squeeze harder for finer aim", y: 104, to: CGPoint(x: -158, y: -140)),
        Call(id: 1, glyph: .text("L1"), title: "Switch apps", note: "Hold, move with R1 or a stick, let go", y: 184, to: CGPoint(x: -166, y: -109)),
        Call(id: 2, glyph: .symbol("dpad.fill"), title: "Arrow keys", note: "Hold to repeat", y: 264, to: CGPoint(x: -148, y: -42)),
        Call(id: 3, glyph: .symbol("l.joystick.fill"), title: "Move the pointer", note: "Click to centre it on the window", y: 344, to: CGPoint(x: -80, y: 32)),
    ]
    private let right: [Call] = [
        Call(id: 0, glyph: .text("R2"), title: "Click", note: "Same as ✕. Hold to drag", y: 92, to: CGPoint(x: 158, y: -140)),
        Call(id: 1, glyph: .text("R1"), title: "Command wheel", note: "Copy, tabs, windows, volume and more", y: 152, to: CGPoint(x: 166, y: -109)),
        Call(id: 2, glyph: .face(1), title: "Type or speak", note: "Tap for the keyboard, hold to speak", y: 212, to: nil),
        Call(id: 3, glyph: .face(2), title: "Escape", note: "Back out of menus", y: 272, to: nil),
        Call(id: 4, glyph: .face(3), title: "Click", note: "Hold to drag, twice to open", y: 332, to: nil),
        Call(id: 5, glyph: .face(0), title: "Right click", note: "Opens the menu for an item", y: 392, to: nil),
        Call(id: 6, glyph: .symbol("r.joystick.fill"), title: "Scroll", note: "Click to open a link in a new tab", y: 452, to: CGPoint(x: 78, y: 40)),
    ]
    private static let centre = CGPoint(x: 530, y: 296), scale: CGFloat = 0.84

    var body: some View {
        Panel(radius: 36) {
            ZStack {
                Text("Sidestick controls").font(Style.font(25, .bold)).foregroundStyle(Style.text).position(x: 530, y: 44)
                Canvas { g, _ in
                    var drawing = g
                    drawing.translateBy(x: Self.centre.x, y: Self.centre.y); drawing.scaleBy(x: Self.scale, y: Self.scale)
                    controller(drawing)
                    lines(g)
                }
                ForEach(left) { c in
                    HStack(spacing: 12) {
                        words(c.title, c.note, .trailing)
                        Glyph(kind: c.glyph, size: 34)
                    }.frame(width: 294, alignment: .trailing).position(x: 26 + 147, y: c.y)
                }
                ForEach(right) { c in
                    HStack(spacing: 12) {
                        Glyph(kind: c.glyph, size: 34)
                        words(c.title, c.note, .leading)
                    }.frame(width: 294, alignment: .leading).position(x: 1034 - 147, y: c.y)
                }
                HStack(spacing: 0) {
                    foot("Touchpad", "Slide to move, press to click,\ntwo fingers to scroll")
                    foot("Options", "Return key")
                    foot("Create", "Mission Control")
                    foot("L3 + R3 together", "Hold to pause or resume")
                }.frame(width: 1000).position(x: 530, y: 552)
            }.frame(width: Self.size.width, height: Self.size.height)
        }
    }

    private func words(_ title: String, _ note: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 1) {
            Text(title).font(Style.font(18, .bold)).foregroundStyle(Style.text)
            Text(note).font(Style.font(13.5)).foregroundStyle(Style.quiet)
        }
    }
    private func foot(_ title: String, _ note: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Style.font(16, .bold)).foregroundStyle(Style.text)
            Text(note).font(Style.font(13.5)).foregroundStyle(Style.quiet).multilineTextAlignment(.center)
        }.frame(width: 250, height: 62, alignment: .top)
    }

    // MARK: Drawing

    private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private func lines(_ g: GraphicsContext) {
        for (calls, x, bend) in [(left, CGFloat(328), CGFloat(350)), (right, CGFloat(732), CGFloat(710))] {
            for c in calls {
                guard let to = c.to else { continue }
                let end = CGPoint(x: Self.centre.x + to.x * Self.scale, y: Self.centre.y + to.y * Self.scale)
                let blue = Color(red: 0.25, green: 0.52, blue: 0.96)
                var p = Path()
                p.move(to: CGPoint(x: x, y: c.y)); p.addLine(to: CGPoint(x: bend, y: c.y)); p.addLine(to: end)
                g.stroke(p, with: .color(blue), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                g.fill(Path(ellipseIn: CGRect(x: end.x - 4.5, y: end.y - 4.5, width: 9, height: 9)), with: .color(blue))
            }
        }
    }

    private func controller(_ g: GraphicsContext) {
        let edge = Color.white.opacity(0.30), body = Color(red: 0.86, green: 0.88, blue: 0.92), dark = Color(red: 0.11, green: 0.12, blue: 0.15)
        // Shoulders sit behind the body.
        for s in [CGFloat(-1), 1] {
            let r1 = CGRect(x: s * 130 - 38, y: -121, width: 76, height: 26)
            let r2 = CGRect(x: s * 128 - 33, y: -154, width: 66, height: 30)
            g.fill(Path(roundedRect: r2, cornerRadius: 11), with: .color(Style.raised)); g.stroke(Path(roundedRect: r2, cornerRadius: 11), with: .color(edge))
            g.fill(Path(roundedRect: r1, cornerRadius: 9), with: .color(Style.raised)); g.stroke(Path(roundedRect: r1, cornerRadius: 9), with: .color(edge))
        }
        var b = Path()
        b.move(to: at(-78, -103))
        b.addLine(to: at(78, -103))
        b.addCurve(to: at(188, -62), control1: at(120, -110), control2: at(172, -108))
        b.addCurve(to: at(212, 118), control1: at(205, -8), control2: at(222, 66))
        b.addCurve(to: at(134, 122), control1: at(204, 162), control2: at(158, 160))
        b.addCurve(to: at(84, 66), control1: at(118, 96), control2: at(110, 66))
        b.addLine(to: at(-84, 66))
        b.addCurve(to: at(-134, 122), control1: at(-110, 66), control2: at(-118, 96))
        b.addCurve(to: at(-212, 118), control1: at(-158, 160), control2: at(-204, 162))
        b.addCurve(to: at(-188, -62), control1: at(-222, 66), control2: at(-205, -8))
        b.addCurve(to: at(-78, -103), control1: at(-172, -108), control2: at(-120, -110))
        b.closeSubpath()
        g.fill(b, with: .color(body))
        // The dark lower bridge between the grips.
        var bridge = Path()
        bridge.move(to: at(-70, -34)); bridge.addLine(to: at(70, -34))
        bridge.addCurve(to: at(100, 30), control1: at(84, -20), control2: at(100, 0))
        bridge.addCurve(to: at(84, 66), control1: at(100, 48), control2: at(96, 60))
        bridge.addLine(to: at(-84, 66))
        bridge.addCurve(to: at(-100, 30), control1: at(-96, 60), control2: at(-100, 48))
        bridge.addCurve(to: at(-70, -34), control1: at(-100, 0), control2: at(-84, -20))
        g.fill(bridge, with: .color(dark))
        // Touchpad with its light.
        var pad = Path()
        pad.move(to: at(-68, -101)); pad.addLine(to: at(68, -101)); pad.addLine(to: at(59, -44))
        pad.addQuadCurve(to: at(49, -34), control: at(57, -34)); pad.addLine(to: at(-49, -34)); pad.addQuadCurve(to: at(-59, -44), control: at(-57, -34)); pad.closeSubpath()
        g.stroke(pad, with: .color(Style.accent), lineWidth: 5)
        g.fill(pad, with: .color(Color(red: 0.95, green: 0.96, blue: 0.98)))
        // Create and Options.
        for s in [CGFloat(-1), 1] {
            g.fill(Path(roundedRect: CGRect(x: s * 82 - 4, y: -92, width: 8, height: 21), cornerRadius: 4), with: .color(Color(white: 0.45)))
        }
        // D-pad.
        for (dx, dy) in [(0, -1), (0, 1), (-1, 0), (1, 0)] as [(CGFloat, CGFloat)] {
            let w: CGFloat = dx == 0 ? 18 : 22, h: CGFloat = dx == 0 ? 22 : 18
            g.fill(Path(roundedRect: CGRect(x: -126 + dx * 20 - w / 2, y: -42 + dy * 20 - h / 2, width: w, height: h), cornerRadius: 5), with: .color(Color(white: 0.34)))
        }
        // Face buttons: square, triangle, circle, cross.
        for (i, d) in [(-1, 0), (0, -1), (1, 0), (0, 1)].enumerated() {
            let p = at(126 + CGFloat(d.0) * 24, -42 + CGFloat(d.1) * 24)
            g.fill(Path(ellipseIn: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26)), with: .color(dark))
            var mark = g.resolve(Image(systemName: Style.faceSymbols[i])); mark.shading = .color(Style.face[i])
            g.draw(mark, in: CGRect(x: p.x - 6.5, y: p.y - 6.5, width: 13, height: 13))
        }
        // Sticks.
        for x in [CGFloat(-62), 62] {
            let p = at(x, 26)
            g.fill(Path(ellipseIn: CGRect(x: p.x - 31, y: p.y - 31, width: 62, height: 62)), with: .color(Color(white: 0.05)))
            g.fill(Path(ellipseIn: CGRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48)), with: .color(Color(white: 0.30)))
            g.fill(Path(ellipseIn: CGRect(x: p.x - 17, y: p.y - 17, width: 34, height: 34)), with: .color(Color(white: 0.20)))
        }
    }
}
