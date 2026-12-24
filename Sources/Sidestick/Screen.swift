import AppKit
import ApplicationServices

/// Asks other apps, through Accessibility, what is under the pointer and where the text cursor is.
/// Everything runs on its own queue so a slow app can never hold up the pointer.
final class ScreenReader {
    private let queue = DispatchQueue(label: "sidestick.screen", qos: .userInitiated)
    private let system = AXUIElementCreateSystemWide()
    private var busy = false

    init() { AXUIElementSetMessagingTimeout(system, 0.2) }

    static let clickable: Set<String> = ["AXButton", "AXLink", "AXTextField", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuItem",
                                         "AXMenuButton", "AXMenuBarItem", "AXSlider", "AXDisclosureTriangle", "AXIncrementor", "AXDockItem", "AXColorWell", "AXStepper"]
    static let textFields: Set<String> = ["AXTextField", "AXComboBox", "AXSearchField", "AXSecureTextField"]

    /// Whether the thing at this point can be clicked. Skipped while an earlier question is unanswered.
    func isClickable(at p: CGPoint, _ answer: @escaping (Bool) -> Void) {
        guard !busy else { return }
        busy = true
        queue.async { [self] in
            var hit: AXUIElement?
            AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit)
            var found = false
            // Text inside a button or link reports itself, so look at its parents too.
            for _ in 0..<3 {
                guard let e = hit else { break }
                if let role = Self.string(e, kAXRoleAttribute), Self.clickable.contains(role) {
                    // A huge "button" needs no help.
                    let f = Self.frame(e)
                    found = f == nil || min(f!.width, f!.height) < 90
                    break
                }
                hit = Self.element(e, kAXParentAttribute)
            }
            DispatchQueue.main.async { self.busy = false; answer(found) }
        }
    }

    /// The focused control: whether it is a one-line text field, and where typing will appear.
    func focus(_ answer: @escaping (_ isField: Bool, _ caret: CGRect?) -> Void) {
        queue.async { [self] in
            guard let e = Self.element(system, kAXFocusedUIElementAttribute) else { return DispatchQueue.main.async { answer(false, nil) } }
            let isField = Self.textFields.contains(Self.string(e, kAXRoleAttribute) ?? "")
            var caret = Self.frame(e)
            var range: CFTypeRef?, bounds: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, &range) == .success, let range,
               AXUIElementCopyParameterizedAttributeValue(e, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success, let bounds {
                var r = CGRect.zero
                if AXValueGetValue(bounds as! AXValue, .cgRect, &r), r.height > 0, r.origin != .zero { caret = r }
            }
            DispatchQueue.main.async { answer(isField, caret) }
        }
    }

    /// The front window's frame.
    func window(_ answer: @escaping (CGRect?) -> Void) {
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async {
            let f = app.flatMap { Self.window(of: $0) }.flatMap(Self.frame)
            DispatchQueue.main.async { answer(f) }
        }
    }

    /// Moves the front window to fill part of its screen.
    func tile(_ part: CGRect) {
        guard let app = NSWorkspace.shared.frontmostApplication?.processIdentifier, let primary = NSScreen.screens.first?.frame.height else { return }
        let areas = NSScreen.screens.map { s in
            CGRect(x: s.visibleFrame.minX, y: primary - s.visibleFrame.maxY, width: s.visibleFrame.width, height: s.visibleFrame.height)
        }
        queue.async {
            guard let w = Self.window(of: app), let now = Self.frame(w),
                  let area = areas.max(by: { Self.overlap($0, now) < Self.overlap($1, now) }) else { return }
            var origin = CGPoint(x: area.minX + area.width * part.minX, y: area.minY + area.height * part.minY)
            var size = CGSize(width: area.width * part.width, height: area.height * part.height)
            guard let o = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) else { return }
            // Size, move, size: some apps limit the size by where the window is.
            AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s)
            AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, o)
            AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s)
        }
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let i = a.intersection(b); return i.isNull ? 0 : i.width * i.height }
    private static func window(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
    }
    private static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private static func string(_ e: AXUIElement, _ name: String) -> String? { value(e, name) as? String }
    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), let s = value(e, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
