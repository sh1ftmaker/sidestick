import AppKit
import SwiftUI

/// A click-through window above everything, including full-screen apps, that never takes focus.
final class Overlay {
    enum Place { case centre, top, point(CGPoint) }
    private let panel: NSPanel
    private let host = NSHostingView(rootView: AnyView(EmptyView()))
    private(set) var isShown = false
    private var turn = 0

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .screenSaver
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        host.sizingOptions = []
        panel.contentView = host
    }

    /// Size on screen compared with the design size.
    var scale: CGFloat = 1 { didSet { if scale != oldValue { draw() } } }
    private var content = AnyView(EmptyView()), size = CGSize.zero
    private var fullSize: CGSize { CGSize(width: size.width * scale, height: size.height * scale) }
    /// Where the overlay is, or is sliding to.
    private(set) var frame = CGRect.zero

    func update(_ view: some View, size: CGSize) {
        content = AnyView(view); self.size = size
        draw()
    }
    private func draw() { host.rootView = AnyView(content.scaleEffect(scale).frame(width: fullSize.width, height: fullSize.height)) }

    func show(at place: Place, on screen: NSScreen) {
        let s = fullSize, v = screen.visibleFrame
        let origin: CGPoint = switch place {
        case .centre: CGPoint(x: v.midX - s.width / 2, y: v.midY - s.height / 2)
        case .top: CGPoint(x: v.midX - s.width / 2, y: v.maxY - s.height - 24)
        case .point(let p): CGPoint(x: p.x - s.width / 2, y: p.y - s.height / 2)
        }
        show(in: CGRect(origin: origin, size: s))
    }

    func show(in target: CGRect) {
        turn += 1
        let slides = isShown && frame.size == target.size
        frame = target
        if slides {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); panel.animator().setFrame(target, display: true) }
            return
        }
        panel.setFrame(target, display: true)
        if !isShown {
            isShown = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        fade(to: 1, 0.09)
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        turn += 1
        let mine = turn
        fade(to: 0, 0.13) { [weak self] in
            guard let self, turn == mine else { return }
            panel.orderOut(nil)
            content = AnyView(EmptyView())
            draw()
        }
    }

    private func fade(to alpha: CGFloat, _ time: Double, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ $0.duration = time; panel.animator().alphaValue = alpha }, completionHandler: then)
    }
}

extension NSScreen {
    /// The screen the pointer is on.
    static var underPointer: NSScreen? { screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main ?? screens.first }
    /// The largest scale, up to `wanted`, at which something this size still fits.
    func scale(for size: CGSize, wanted: CGFloat) -> CGFloat {
        min(wanted, (visibleFrame.width - 40) / size.width, (visibleFrame.height - 40) / size.height)
    }
}
