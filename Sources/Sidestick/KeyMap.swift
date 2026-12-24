import AppKit
import Carbon.HIToolbox
import SidestickCore

/// Finds the physical key for a character on whatever keyboard layout is active, so typed text
/// and shortcuts look exactly like a real keyboard to every app.
final class KeyMap {
    private var keys: [String: (code: CGKeyCode, flags: CGEventFlags)] = [:]
    private var observer: NSObjectProtocol?

    init() {
        rebuild()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { [weak self] _ in self?.rebuild() }
    }

    func stroke(for character: String) -> (code: CGKeyCode, flags: CGEventFlags)? { keys[character] }

    func rebuild() {
        keys = [:]
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        let sets: [(UInt32, CGEventFlags)] = [(0, []), (UInt32(shiftKey), .maskShift), (UInt32(optionKey), .maskAlternate),
                                              (UInt32(shiftKey | optionKey), [.maskShift, .maskAlternate])]
        data.withUnsafeBytes { bytes in
            let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            for (carbon, flags) in sets {
                for code in 0..<UInt16(128) where !(65...92).contains(code) {      // skip the number pad
                    var dead: UInt32 = 0, length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), (carbon >> 8) & 0xFF,
                                                UInt32(LMGetKbdType()), 0, &dead, 4, &length, &chars)
                    // Dead keys wait for a second press, so those characters are sent as text instead.
                    guard status == noErr, dead == 0, length > 0 else { continue }
                    let s = String(utf16CodeUnits: chars, count: length)
                    if keys[s] == nil { keys[s] = (CGKeyCode(code), flags) }
                }
            }
        }
    }
}

extension Key {
    var code: CGKeyCode {
        switch self {
        case .enter: CGKeyCode(kVK_Return)
        case .tab: CGKeyCode(kVK_Tab)
        case .escape: CGKeyCode(kVK_Escape)
        case .delete: CGKeyCode(kVK_Delete)
        case .left: CGKeyCode(kVK_LeftArrow)
        case .right: CGKeyCode(kVK_RightArrow)
        case .up: CGKeyCode(kVK_UpArrow)
        case .down: CGKeyCode(kVK_DownArrow)
        }
    }
    /// Real arrow keys carry these two flags, and some shortcuts check for them.
    var extraFlags: CGEventFlags {
        [.left, .right, .up, .down].contains(self) ? [.maskNumericPad, .maskSecondaryFn] : []
    }
}

extension Modifiers {
    var flags: CGEventFlags {
        var f: CGEventFlags = []
        if contains(.command) { f.insert(.maskCommand) }
        if contains(.shift) { f.insert(.maskShift) }
        if contains(.option) { f.insert(.maskAlternate) }
        if contains(.control) { f.insert(.maskControl) }
        return f
    }
}
