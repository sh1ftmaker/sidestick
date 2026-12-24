import SwiftUI

/// Overlays sit on top of anything, often seen from a sofa, so they are near-opaque, dark and large.
enum Style {
    static let panel = Color(red: 0.075, green: 0.082, blue: 0.105).opacity(0.95)
    static let raised = Color(red: 0.150, green: 0.163, blue: 0.205)
    static let line = Color.white.opacity(0.10)
    static let text = Color(red: 0.94, green: 0.95, blue: 0.97)
    static let quiet = Color(red: 0.66, green: 0.69, blue: 0.76)
    static let accent = Color(red: 0.42, green: 0.66, blue: 1.0)
    // Face buttons, in petal order: square, triangle, circle, cross.
    static let face = [Color(red: 0.96, green: 0.62, blue: 0.82), Color(red: 0.42, green: 0.86, blue: 0.72),
                       Color(red: 1.0, green: 0.50, blue: 0.47), Color(red: 0.52, green: 0.72, blue: 1.0)]
    static let faceSymbols = ["square", "triangle", "circle", "xmark"]
    static func font(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .rounded) }
    /// Offset of slot i of eight, clockwise from the top.
    static func offset(_ i: Int, _ radius: CGFloat) -> CGSize {
        let a = Double(i) * .pi / 4
        return CGSize(width: sin(a) * radius, height: -cos(a) * radius)
    }
}

struct Panel<Content: View>: View {
    var radius: CGFloat = 30
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(Style.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Style.line))
            .environment(\.colorScheme, .dark)
    }
}

/// A controller button drawn as a small badge.
struct Glyph: View {
    enum Kind: Equatable { case face(Int), text(String), symbol(String) }
    let kind: Kind
    var size: CGFloat = 24
    var body: some View {
        switch kind {
        case .face(let i):
            Image(systemName: Style.faceSymbols[i]).font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(Style.face[i])
                .frame(width: size, height: size).background(Style.raised, in: Circle())
        case .text(let s):
            Text(s).font(Style.font(size * 0.5, .bold)).foregroundStyle(Style.text)
                .padding(.horizontal, size * 0.28).frame(minWidth: size, minHeight: size)
                .background(Style.raised, in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)).fixedSize()
        case .symbol(let s):
            Image(systemName: s).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Style.text)
                .frame(width: size, height: size).background(Style.raised, in: Circle())
        }
    }
}

/// Eight-way wedge used behind the chosen petal or command.
struct Wedge: Shape {
    var index: Int
    var inner: CGFloat, outer: CGFloat
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), mid = Double(index) * 45 - 90, half = 21.0
        var p = Path()
        p.addArc(center: c, radius: outer, startAngle: .degrees(mid - half), endAngle: .degrees(mid + half), clockwise: false)
        p.addArc(center: c, radius: inner, startAngle: .degrees(mid + half), endAngle: .degrees(mid - half), clockwise: true)
        p.closeSubpath()
        return p
    }
}
