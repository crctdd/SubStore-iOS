import Foundation

enum StorePrivacy {
    static let mask = "********"
    static let settingsKey = "store.settings.redact"
    static let listKey = "store.list.redact"

    static func isHidden(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    static func setHidden(_ hidden: Bool, for key: String, defaults: UserDefaults = .standard) {
        defaults.set(hidden, forKey: key)
    }
}
