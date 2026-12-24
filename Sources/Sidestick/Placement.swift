import CoreGraphics

/// Finds a spot for the keyboard that leaves the text being written in view.
enum Placement {
    /// `avoid` lists what must stay visible, most wanted first: the whole text box, then just the line with the cursor.
    /// If there is no room at full size the keyboard shrinks a little; if that is not enough, the next one counts.
    /// Coordinates run upwards.
    static func frame(size full: CGSize, in area: CGRect, avoid: [CGRect], window: CGRect? = nil, current: CGRect? = nil) -> CGRect {
        // Already out of the way: stay put rather than hop around.
        if let current, let box = avoid.first, area.insetBy(dx: -1, dy: -1).contains(current), !current.intersects(box.insetBy(dx: -8, dy: -8)) { return current }
        for keep in avoid {
            for shrink in [1, 0.92, 0.84, 0.76, 0.68] {
                let size = CGSize(width: full.width * shrink, height: full.height * shrink)
                let f = CGRect(origin: origin(size: size, in: area, avoid: keep, window: window), size: size)
                if !f.intersects(keep) { return f }
            }
        }
        return CGRect(origin: origin(size: full, in: area, avoid: avoid.last, window: window), size: full)
    }

    /// The best of eight spots around the screen for one size.
    private static func origin(size: CGSize, in area: CGRect, avoid: CGRect?, window: CGRect?, gap: CGFloat = 16) -> CGPoint {
        let edge: CGFloat = 24
        let left = area.minX + edge, right = area.maxX - size.width - edge, middle = area.midX - size.width / 2
        let low = area.minY + edge, high = area.maxY - size.height - edge, half = area.midY - size.height / 2
        let spots = [(middle, low), (middle, high), (left, low), (right, low), (left, high), (right, high), (left, half), (right, half)]
            .map { CGPoint(x: min(max($0, area.minX), max(area.maxX - size.width, area.minX)), y: min(max($1, area.minY), max(area.maxY - size.height, area.minY))) }
        func rect(_ p: CGPoint) -> CGRect { CGRect(origin: p, size: size) }
        func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let i = a.intersection(b); return i.isNull ? 0 : i.width * i.height }
        // Staying clear of a small window, such as Spotlight or a dialog, is nice to have.
        let dialog = window.flatMap { $0.width * $0.height < area.width * area.height * 0.45 ? $0 : nil }
        func cost(_ i: Int) -> CGFloat { CGFloat(i) * 0.02 + (dialog.map { overlap(rect(spots[i]), $0) / (size.width * size.height) } ?? 0) }

        guard let avoid else { return spots[0] }
        let clear = avoid.insetBy(dx: -gap, dy: -gap)
        if let best = spots.indices.filter({ !rect(spots[$0]).intersects(clear) }).min(by: { cost($0) < cost($1) }) { return spots[best] }
        return spots[spots.indices.min { overlap(rect(spots[$0]), clear) < overlap(rect(spots[$1]), clear) }!]
    }
}
