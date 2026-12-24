import Foundation

public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1), shift = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4), control = Modifiers(rawValue: 8)
    public var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

public enum Key: String, Sendable { case enter, tab, escape, delete, left, right, up, down }

public enum MouseButton: Sendable { case left, right, middle }

/// The flower keyboard: eight petals clockwise from the top, four characters each,
/// in the order square, triangle, circle, cross.
public enum Layer: Int, CaseIterable, Sendable {
    case lower, upper, symbols, more

    public var petals: [[String]] {
        switch self {
        case .lower: return Self.letters
        case .upper: return Self.capitals
        case .symbols: return Self.symbolPetals
        case .more: return Self.morePetals
        }
    }
    private static let letters = split("abcd efgh ijkl mnop qrst uvwx yz,. ?!'-")
    private static let capitals = split("ABCD EFGH IJKL MNOP QRST UVWX YZ;: /@\"_")
    private static let symbolPetals = split("1234 5678 90., @#$% &*() -_=+ /\\:; \"'?!")
    private static let morePetals = split("[]{} <>|~ `^°§ €£¥¢ “”‘’ –—…• ©®™¶ ¿¡×÷")
    private static func split(_ s: String) -> [[String]] { s.split(separator: " ").map { $0.map(String.init) } }
}

public enum Command: String, CaseIterable, Sendable {
    case copy, paste, redo, find, selectAll, save, undo, cut
    case addressBar, newTab, forward, nextTab, reload, previousTab, back, closeTab
    case fullScreen, newWindow, tileRight, quitApp, minimise, closeWindow, tileLeft, fill
    case missionControl, spotlight, nextSpace, playPause, showDesktop, screenshot, previousSpace, guide
    case volumeUp, volumeDown, centerPointer

    public var title: String {
        switch self {
        case .copy: "Copy"; case .paste: "Paste"; case .redo: "Redo"; case .find: "Find"
        case .selectAll: "Select All"; case .save: "Save"; case .undo: "Undo"; case .cut: "Cut"
        case .addressBar: "Address Bar"; case .newTab: "New Tab"; case .forward: "Forward"; case .nextTab: "Next Tab"
        case .reload: "Reload"; case .previousTab: "Previous Tab"; case .back: "Back"; case .closeTab: "Close Tab"
        case .fullScreen: "Full Screen"; case .newWindow: "New Window"; case .tileRight: "Right Half"; case .quitApp: "Quit App"
        case .minimise: "Minimise"; case .closeWindow: "Close Window"; case .tileLeft: "Left Half"; case .fill: "Fill Screen"
        case .missionControl: "Mission Control"; case .spotlight: "Spotlight"; case .nextSpace: "Next Space"; case .playPause: "Play or Pause"
        case .showDesktop: "Show Desktop"; case .screenshot: "Screenshot"; case .previousSpace: "Previous Space"; case .guide: "Controls Guide"
        case .volumeUp: "Volume Up"; case .volumeDown: "Volume Down"; case .centerPointer: "Centre Pointer"
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .copy: "doc.on.doc"; case .paste: "doc.on.clipboard"; case .redo: "arrow.uturn.forward"; case .find: "text.magnifyingglass"
        case .selectAll: "selection.pin.in.out"; case .save: "square.and.arrow.down"; case .undo: "arrow.uturn.backward"; case .cut: "scissors"
        case .addressBar: "character.cursor.ibeam"; case .newTab: "plus.square.on.square"; case .forward: "chevron.right"; case .nextTab: "arrow.right.square"
        case .reload: "arrow.clockwise"; case .previousTab: "arrow.left.square"; case .back: "chevron.left"; case .closeTab: "xmark.square"
        case .fullScreen: "arrow.up.left.and.arrow.down.right"; case .newWindow: "macwindow.badge.plus"; case .tileRight: "rectangle.righthalf.filled"; case .quitApp: "power"
        case .minimise: "minus.rectangle"; case .closeWindow: "xmark.rectangle"; case .tileLeft: "rectangle.lefthalf.filled"; case .fill: "rectangle.fill"
        case .missionControl: "rectangle.3.group"; case .spotlight: "magnifyingglass"; case .nextSpace: "arrow.right.to.line"; case .playPause: "playpause.fill"
        case .showDesktop: "menubar.dock.rectangle"; case .screenshot: "camera.viewfinder"; case .previousSpace: "arrow.left.to.line"; case .guide: "questionmark.circle"
        case .volumeUp: "speaker.wave.3.fill"; case .volumeDown: "speaker.wave.1.fill"; case .centerPointer: "scope"
        }
    }

    /// The shortcut this sends, for commands that are plain key presses.
    public var shortcut: (character: String, modifiers: Modifiers)? {
        switch self {
        case .copy: ("c", .command); case .paste: ("v", .command); case .redo: ("z", [.command, .shift]); case .find: ("f", .command)
        case .selectAll: ("a", .command); case .save: ("s", .command); case .undo: ("z", .command); case .cut: ("x", .command)
        case .addressBar: ("l", .command); case .newTab: ("t", .command); case .forward: ("]", .command); case .reload: ("r", .command)
        case .back: ("[", .command); case .closeTab: ("w", .command)
        case .fullScreen: ("f", [.command, .control]); case .newWindow: ("n", .command); case .quitApp: ("q", .command); case .minimise: ("m", .command)
        case .spotlight: (" ", .command); case .screenshot: ("5", [.command, .shift])
        default: nil
        }
    }

    /// Commands that bring up something else to look at, so the wheel should get out of the way.
    public var takesOver: Bool { wantsKeyboard || [.guide, .missionControl, .screenshot].contains(self) }

    /// Commands that put the cursor in a text field, so the keyboard should follow.
    public var wantsKeyboard: Bool { [.find, .addressBar, .spotlight].contains(self) }
}

public enum Wheel {
    public static let pages: [(name: String, commands: [Command])] = [
        ("Edit", [.copy, .paste, .redo, .find, .selectAll, .save, .undo, .cut]),
        ("Browse", [.addressBar, .newTab, .forward, .nextTab, .reload, .previousTab, .back, .closeTab]),
        ("Window", [.fullScreen, .newWindow, .tileRight, .quitApp, .minimise, .closeWindow, .tileLeft, .fill]),
        ("System", [.missionControl, .spotlight, .nextSpace, .playPause, .showDesktop, .screenshot, .previousSpace, .guide]),
    ]
}
