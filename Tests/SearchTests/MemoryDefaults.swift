import Foundation

/// A settings store that is only in memory, for the tests: a new one is
/// `MemoryDefaults()`, one asked for by its name `MemoryDefaults.named(_:)`.
///
/// A suite of macOS's own (`UserDefaults(suiteName:)`) leaves something
/// behind however well a test clears it. Its emptied file comes back in
/// ~/Library/Preferences, written by the settings service some seconds after
/// the test is over: 20,000 of them lay there on 28 Dec 2026. And the
/// service opens a folder for a suite it is asked for, and has 512 places
/// for every app on the Mac. It lets go of them again, but that day it
/// didn't, and no app could open new settings until it was restarted.
/// SettingsSuitesTests holds the tests to this one.
///
/// Three methods and the store is nearly whole: Foundation's typed getters
/// and setters go through them, so a number read as a string or a file's
/// address kept as its path are Foundation's own answers.
/// MemoryDefaultsTests compares it with a real suite.
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    /// What a suite of this name would be called.
    let name: String
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    /// What the run was started with (-key value), which goes before what is
    /// kept, as in a suite.
    private let given = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)

    init(name: String = "memory-\(UUID().uuidString)") {
        self.name = name
        super.init(suiteName: nil)!
    }

    private static let naming = NSLock()
    nonisolated(unsafe) private static var stores: [String: MemoryDefaults] = [:]

    /// The store of this name, the same one each time, as two suites opened
    /// by one name hold the same settings.
    static func named(_ name: String) -> MemoryDefaults {
        naming.withLock {
            if let store = stores[name] { return store }
            let store = MemoryDefaults(name: name)
            stores[name] = store
            return store
        }
    }

    // MARK: - the three the rest goes through

    override func object(forKey key: String) -> Any? {
        given[key] ?? lock.withLock { values[key] } ?? beneath(key)
    }

    override func set(_ value: Any?, forKey key: String) {
        guard let value else { return removeObject(forKey: key) }
        guard let copy = Self.copy(value) else {
            NSException(name: .invalidArgumentException,
                        reason: "Attempt to insert non-property list object \(value) for key \(key)").raise()
            return
        }
        change(key, to: copy)
    }

    override func removeObject(forKey key: String) { change(key, to: nil) }

    // Words as a suite reads them. A store Foundation doesn't know has "12"
    // for true and "1.75" for 1; a suite says no, and 0.
    override func bool(forKey key: String) -> Bool {
        guard let word = object(forKey: key) as? String else { return super.bool(forKey: key) }
        return ["1", "true", "yes"].contains(word.lowercased())
    }

    override func integer(forKey key: String) -> Int {
        guard let word = object(forKey: key) as? String else { return super.integer(forKey: key) }
        return Int(word.drop(while: \.isWhitespace)) ?? 0
    }

    // MARK: - a whole domain

    override func persistentDomain(forName domain: String) -> [String: Any]? {
        if domain == UserDefaults.globalDomain { return super.persistentDomain(forName: domain) }
        guard let store = held(domain) else { return nil }
        let all = store.lock.withLock { store.values }
        return all.isEmpty ? nil : all
    }

    /// Whoever watches a key isn't told: a suite tells some of the time.
    override func setPersistentDomain(_ domain: [String: Any], forName name: String) {
        guard let store = held(name) else { return }
        store.lock.withLock { store.values = domain.compactMapValues(Self.copy) }
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: store)
    }

    /// Never passed on: asked about any name, the settings service opens it.
    override func removePersistentDomain(forName name: String) { setPersistentDomain([:], forName: name) }

    override func dictionaryRepresentation() -> [String: Any] {
        var all = volatileDomain(forName: UserDefaults.registrationDomain)
        for under in [persistentDomain(forName: UserDefaults.globalDomain) ?? [:], lock.withLock { values }, given] {
            all.merge(under) { $1 }
        }
        return all
    }

    override func synchronize() -> Bool { true }

    // MARK: -

    /// Copied, so what is changed afterwards isn't changed here; and nil for
    /// what no settings file can hold, which a suite throws at.
    static func copy(_ value: Any) -> Any? {
        CFPropertyListCreateDeepCopy(kCFAllocatorDefault, value as CFPropertyList, 0)
    }

    private func held(_ domain: String) -> MemoryDefaults? {
        domain == name ? self : Self.naming.withLock { Self.stores[domain] }
    }

    /// What a suite reads where it holds nothing itself: the Mac's own
    /// settings, then what the app registered. `super` is the test program's
    /// own store, which has both beneath it, and settings of its own that no
    /// suite would see.
    private func beneath(_ key: String) -> Any? {
        guard let found = super.object(forKey: key) else { return nil }
        guard CFPreferencesCopyValue(key as CFString, kCFPreferencesCurrentApplication,
                                     kCFPreferencesCurrentUser, kCFPreferencesAnyHost) != nil else { return found }
        return CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            ?? volatileDomain(forName: UserDefaults.registrationDomain)[key]
    }

    /// Told as a suite tells: whoever watches the key only when it changed,
    /// the notification each time, on the thread that made the change.
    private func change(_ key: String, to value: Any?) {
        let differs = switch (lock.withLock({ values[key] }), value) {
        case (nil, nil): false
        case let (old?, new?): !(old as AnyObject).isEqual(new)
        default: true
        }
        if differs { willChangeValue(forKey: key) }
        lock.withLock { values[key] = value }
        if differs { didChangeValue(forKey: key) }
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: self)
    }
}
