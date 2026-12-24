import AppKit
import SwiftUI

/// A click-through window above everything, including full-screen apps, that never takes focus.
final class Overlay {
    enum Place { case centre, bottom, top, point(CGPoint) }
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

    func update(_ view: some View, size: CGSize, scale: CGFloat) {
        host.rootView = AnyView(view.scaleEffect(scale).frame(width: size.width * scale, height: size.height * scale))
    }

    func show(size: CGSize, scale: CGFloat, at place: Place, on screen: NSScreen) {
        let s = CGSize(width: size.width * scale, height: size.height * scale), v = screen.visibleFrame
        let origin: CGPoint = switch place {
        case .centre: CGPoint(x: v.midX - s.width / 2, y: v.midY - s.height / 2)
        case .bottom: CGPoint(x: v.midX - s.width / 2, y: v.minY + 24)
        case .top: CGPoint(x: v.midX - s.width / 2, y: v.maxY - s.height - 24)
        case .point(let p): CGPoint(x: p.x - s.width / 2, y: p.y - s.height / 2)
        }
        panel.setFrame(CGRect(origin: origin, size: s), display: true)
        turn += 1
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
            host.rootView = AnyView(EmptyView())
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
