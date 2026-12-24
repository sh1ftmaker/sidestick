import Foundation

/// Choices kept between launches.
final class Settings {
    static let speeds: [(name: String, factor: Double)] = [("Slow", 0.65), ("Normal", 1), ("Fast", 1.45)]
    private let store: UserDefaults
    init(_ store: UserDefaults = .standard) {
        self.store = store
        store.register(defaults: ["pointerSpeed": 1, "scrollSpeed": 1, "steady": true, "autoKeyboard": true, "vibration": true, "triggerClick": true, "large": false])
    }
    var pointerSpeed: Int { get { store.integer(forKey: "pointerSpeed") } set { store.set(newValue, forKey: "pointerSpeed") } }
    var scrollSpeed: Int { get { store.integer(forKey: "scrollSpeed") } set { store.set(newValue, forKey: "scrollSpeed") } }
    var steady: Bool { get { store.bool(forKey: "steady") } set { store.set(newValue, forKey: "steady") } }
    var autoKeyboard: Bool { get { store.bool(forKey: "autoKeyboard") } set { store.set(newValue, forKey: "autoKeyboard") } }
    var vibration: Bool { get { store.bool(forKey: "vibration") } set { store.set(newValue, forKey: "vibration") } }
    var triggerClick: Bool { get { store.bool(forKey: "triggerClick") } set { store.set(newValue, forKey: "triggerClick") } }
    var large: Bool { get { store.bool(forKey: "large") } set { store.set(newValue, forKey: "large") } }
    var seenGuide: Bool { get { store.bool(forKey: "seenGuide") } set { store.set(newValue, forKey: "seenGuide") } }

    /// Apps the user has decided about: true pauses there, false never pauses there.
    func pauseChoice(_ app: String) -> Bool? { (store.dictionary(forKey: "pauseIn") as? [String: Bool])?[app] }
    func setPauseChoice(_ app: String, _ pause: Bool) {
        var all = store.dictionary(forKey: "pauseIn") as? [String: Bool] ?? [:]
        all[app] = pause
        store.set(all, forKey: "pauseIn")
    }
}
