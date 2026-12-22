import Foundation
import Security

// The passwords Lun made up that nobody has answered about yet (#1661).
//
// Nobody has seen such a password but the page: lost, it locks you out of the
// account just made. So it is held from the moment it is in the page's box
// until you save it or say Discard, whatever becomes of the page:
//
// - The page took it: "Save your password?", as for any other.
// - It can't be told (the form keeps its box, the site is slow, the page or
//   tab went away): asked about all the same, and the question says so.
// - Lun quits or crashes: asked at the next launch.
//
// It isn't a login until you say Save: it is listed nowhere and filled
// nowhere but in the box of the same page asking again. For a quit or a crash
// it is in one data protection keychain item under Lun's own access group:
// this Mac only, readable only while unlocked, never synced or backed up, and
// gone once answered, or after thirty days. Never a file, never the log. A
// copy with no access group holds it in memory alone.

/// Where the ones not answered about wait for the next launch.
protocol MadePasswordStore: AnyObject {
    func load() -> [HeldPassword.Kept]
    /// All there are: none takes what is kept away.
    func save(_ all: [HeldPassword.Kept])
}

@MainActor
final class HeldPassword {
    struct Kept: Codable, Equatable {
        let id: UUID
        /// The page's origin it was made for, and its host as logins name it.
        let origin: String
        let host: String
        var user: String
        let password: String
        let made: Date
        /// The page moved on without a box for a password: it took it.
        var taken = false
    }
    enum Step { case waiting, asking, saving }

    fileprivate(set) var kept: Kept
    fileprivate(set) var step = Step.waiting
    /// When the page last sent it.
    fileprivate(set) var sent: Date?
    let tabID: Tab.ID
    fileprivate(set) weak var tab: Tab?
    fileprivate(set) weak var browser: Browser?
    /// The box it was made for: asked for again under one with the same
    /// rules, the same password goes in.
    fileprivate let box: NewPasswordBox?

    fileprivate init(_ kept: Kept, tab: Tab?, browser: Browser?, box: NewPasswordBox?) {
        self.kept = kept
        self.tab = tab
        self.browser = browser
        self.box = box
        tabID = tab?.id ?? UUID()
    }

    fileprivate func fits(_ other: NewPasswordBox) -> Bool {
        box.map { ($0.rules ?? "", $0.minLength, $0.maxLength) == (other.rules ?? "", other.minLength, other.maxLength) } ?? false
    }
}

@MainActor
final class MadePasswords {
    static let shared = MadePasswords()
    /// How long a page that sent one is given before it is asked about
    /// unsure: as long as a sign-in is waited for (Tab.settleSignIn).
    nonisolated static let waits: TimeInterval = 45
    nonisolated static let keepsFor: TimeInterval = 30 * 24 * 60 * 60

    private(set) var all: [HeldPassword] = []
    private let store: MadePasswordStore?
    private let waits: TimeInterval
    /// A window to ask in when the one it was made in is gone.
    private let anyWindow: @MainActor () -> Browser?

    init(store: MadePasswordStore? = KeychainMadePasswords(), waits: TimeInterval = MadePasswords.waits,
         anyWindow: @escaping @MainActor () -> Browser? = { Browsers.all.first { !$0.retired } }) {
        self.store = store
        self.waits = waits
        self.anyWindow = anyWindow
    }

    private func write() { store?.save(all.map(\.kept)) }

    func held(_ id: UUID) -> HeldPassword? { all.first { $0.kept.id == id } }

    private func held(_ tab: Tab, _ origin: String?, _ password: String) -> HeldPassword? {
        all.first { $0.tabID == tab.id && $0.kept.origin == origin && $0.kept.password == password }
    }

    /// The one to put in again: the form came back, refused or not.
    func again(for box: NewPasswordBox, in tab: Tab, origin: String) -> String? {
        all.last { $0.tabID == tab.id && $0.kept.origin == origin && !$0.kept.taken && $0.step != .saving && $0.fits(box) }?.kept.password
    }

    /// It is in the page's box.
    func hold(_ password: String, user: String, origin: String, host: String, tab: Tab, browser: Browser?, box: NewPasswordBox?) {
        if let again = held(tab, origin, password) {
            if !user.isEmpty { again.kept.user = user }
        } else {
            all.append(HeldPassword(.init(id: UUID(), origin: origin, host: host, user: user, password: password, made: Date()),
                                    tab: tab, browser: browser, box: box))
        }
        write()
    }

    /// The page sent it. A question about an earlier try comes down: this
    /// one may say more.
    func sent(_ password: String, user: String, origin: String?, tab: Tab) {
        guard let one = held(tab, origin, password), one.step != .saving else { return }
        let now = Date()
        one.sent = now
        if !user.isEmpty { one.kept.user = user }
        one.kept.taken = false
        one.step = .waiting
        write()
        (one.tab?.delegate as? Browser ?? one.browser)?.withdrawMade(one.kept.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + waits) { [weak self, weak one] in
            guard let self, let one, one.sent == now, one.step == .waiting else { return }
            self.ask(one)
        }
    }

    /// The page took it. False: it has been answered about already.
    func took(_ password: String, user: String, origin: String?, tab: Tab) -> Bool {
        guard let one = held(tab, origin, password), one.step != .saving else { return false }
        if !user.isEmpty { one.kept.user = user }
        one.kept.taken = true
        // An earlier one for the same account, refused, is no use any more.
        all.removeAll {
            $0 !== one && $0.tabID == one.tabID && $0.kept.origin == one.kept.origin && $0.step != .saving
                && !$0.kept.taken && $0.kept.made < one.kept.made && ($0.kept.user.isEmpty || $0.kept.user == one.kept.user)
        }
        write()
        ask(one)
        return true
    }

    /// The page it was in is gone, or the tab is. One never seen sent is
    /// asked about too: not every page sends a form in a way that shows.
    func left(_ tab: Tab, unsentOnly: Bool = false) {
        for one in all where one.tabID == tab.id && one.step == .waiting && !(unsentOnly && one.sent != nil) { ask(one) }
    }

    private func ask(_ one: HeldPassword) {
        one.step = .asking
        askNext()
    }

    /// The newest one waiting for an answer, in the window it was made in,
    /// or any other. One question at a time: a window asks again when its
    /// question is answered.
    func askNext() {
        var asked = Set<ObjectIdentifier>()
        for one in all.reversed() where one.step == .asking {
            let own = (one.tab?.delegate as? Browser ?? one.browser).flatMap { $0.retired ? nil : $0 }
            guard let browser = own ?? anyWindow(), !browser.retired, asked.insert(ObjectIdentifier(browser)).inserted else { continue }
            browser.offerMade(one)
        }
    }

    func saving(_ id: UUID, _ on: Bool) {
        guard let one = held(id) else { return }
        one.step = on ? .saving : .asking
    }

    /// Saved, or said no to: only then is it let go.
    func answered(_ id: UUID, saved: Bool = false, inApple user: String? = nil) {
        guard let one = held(id) else { return }
        all.removeAll { $0 === one }
        write()
        one.tab?.madeAnswered(one.kept, saved: saved, inApple: user)
    }

    /// At launch, once a kept pairing is picked up. A copy without the
    /// entitlement never made one, and doesn't look.
    func pickUpIfEntitled() {
        if ApplePasswords.holdsBrowserEntitlement { pickUp() }
    }

    /// The ones an earlier Lun was not answered about.
    func pickUp() {
        guard let store else { return }
        let old = store.load().filter { kept in
            Date().timeIntervalSince(kept.made) < Self.keepsFor && held(kept.id) == nil
        }
        all.insert(contentsOf: old.map {
            let one = HeldPassword($0, tab: nil, browser: nil, box: nil)
            one.step = .asking
            return one
        }, at: 0)
        write()
        askNext()
    }
}

final class KeychainMadePasswords: MadePasswordStore {
    /// Nil in a test, which never touches the keychain of whoever runs it,
    /// and in a copy with no access group of its own.
    private var query: [String: Any]? {
        guard !Store.testing, let group = KeychainVault.group else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "com.lunbrowser.lun.made-passwords",
                kSecAttrAccount as String: "waiting"]
    }

    func load() -> [HeldPassword.Kept] {
        guard var asked = query else { return [] }
        asked[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return [] }
        return (try? JSONDecoder().decode([HeldPassword.Kept].self, from: data)) ?? []
    }

    func save(_ all: [HeldPassword.Kept]) {
        guard let query else { return }
        guard !all.isEmpty else { SecItemDelete(query as CFDictionary); return }
        guard let item = Self.item(all, in: query) else { return }
        // Changed in place: never a moment with none kept.
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: item[kSecValueData as String]!] as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item as CFDictionary, nil) }
        if status != errSecSuccess {
            ApplePasswords.log.notice("A made-up password is held in memory only (keychain status \(status, privacy: .public))")
        }
    }

    static func item(_ all: [HeldPassword.Kept], in query: [String: Any]) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(all) else { return nil }
        return query.merging([kSecValueData as String: data,
                              kSecAttrSynchronizable as String: false,
                              kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
    }
}
