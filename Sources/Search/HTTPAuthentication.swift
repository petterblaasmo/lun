import Foundation
import Security

// The name and password of a site that asks for them before it shows
// anything: a staging server, a router. Kept with your other passwords when
// Remember is ticked, and put in the boxes the next time that same server
// asks. The question itself is in Dialogs.swift (Browser.askSignIn).

/// The server asking, to the letter: what is kept for one is never offered
/// to another port, another realm or plain http on the same name, nor to a
/// server that has started asking in a weaker way (`method`).
struct HTTPAuthSpace: Codable, Hashable {
    let scheme: String
    let host: String
    let port: Int
    let realm: String?
    let method: String

    /// Nil for a proxy, which is no site of yours, and for anything that
    /// isn't a name and a password.
    init?(_ space: URLProtectionSpace) {
        let scheme = space.protocol?.lowercased() ?? ""
        guard !space.isProxy(), ["http", "https"].contains(scheme), !space.host.isEmpty,
              [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest,
               NSURLAuthenticationMethodNTLM].contains(space.authenticationMethod) else { return nil }
        self.scheme = scheme
        host = space.host.lowercased()
        port = space.port == 0 ? (scheme == "https" ? 443 : 80) : space.port
        realm = space.realm.flatMap { $0.isEmpty ? nil : $0 }
        method = space.authenticationMethod
    }

    var origin: String {
        let standard = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(scheme)://\(name)" + (standard ? "" : ":\(port)")
    }

    /// What the server calls the place it guards, in its own words, or its
    /// address where it has none.
    var named: String { realm.map { "“\($0)”" } ?? origin }

    /// Anyone on the way can read what is sent there. Not this Mac itself:
    /// nothing leaves it.
    var inTheClear: Bool { scheme == "http" && !Dialogs.isLoopback(host) }

    /// The whole of it in one line, for the keychain.
    fileprivate var id: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// What a tab last sent to a server asking who you are, until a page comes.
/// Refused, the server asks again: the name is put back in its box, Remember
/// is left as it was left, and what it had only just kept is taken back.
struct SentSignIn {
    let space: HTTPAuthSpace
    let user: String
    /// Nil where Remember wasn't offered.
    let remember: Bool?
    let takeBack: () -> Void
}

enum HTTPAuthentication {
    /// Whether the server asking is the page the tab is on. A picture, a
    /// script or a frame from another one is asked about as it always was,
    /// with nothing filled in and nothing kept: a page could otherwise have
    /// your password for another site put up over it by asking for a picture
    /// from there.
    static func forPage(_ page: String?, asking host: String) -> Bool {
        guard let page, !page.isEmpty else { return false }
        return page.lowercased() == host.lowercased()
    }

    /// Kept as the person left Remember, once they have pressed Sign In.
    /// Unticked, what was kept for that name goes, and what the boxes were
    /// filled with (`filled`), whatever was typed over it. `done` is false
    /// where the keychain refused; `takeBack` undoes it.
    static func submit(user: String, password: String, for space: HTTPAuthSpace, remember: Bool,
                       filled: Kept?) -> (done: Bool, takeBack: () -> Void) {
        let kept = Vault.kept(for: space)
        guard remember else {
            let going = kept.filter { $0.user == user || $0.user == filled?.user }
            return (going.map { Vault.forget($0) }.allSatisfy { $0 }, {})
        }
        // An empty password is never kept, as for a page's own sign-in.
        guard !password.isEmpty else { return (true, {}) }
        let before = kept.first { $0.user == user }
        let old = before.flatMap(Vault.secret(of:))
        guard Vault.save(user: user, password: password, for: space) else { return (false, {}) }
        // Kept before, and the same: it stays, for you to say what is wrong.
        if before != nil, old == nil || old == password { return (true, {}) }
        return (true, {
            if let old { Vault.save(user: user, password: old, for: space, used: before?.used) }
            else { Vault.kept(for: space).filter { $0.user == user }.forEach { Vault.forget($0) } }
        })
    }
}

// MARK: - in the keychain

extension Vault {
    /// A label of their own: everything that offers a password to a page
    /// asks for the other one (`rows`), so none of these is ever among them.
    private static var httpLabel: String { label + " HTTP" }
    /// A test run's own, in the item as well: the keychain leaves the label
    /// out when it says that one is there already.
    private static let httpMark = Store.world.map { "Lun test \($0):" } ?? ""

    /// Tagged as a web form's, not as what it is: WebKit helps itself to a
    /// server's own items in the keychain and signs in with them, before
    /// anyone has pressed Sign In.
    private static func attributes(_ space: HTTPAuthSpace) -> [String: Any] {
        [kSecAttrLabel as String: httpLabel,
         kSecAttrServer as String: space.host,
         kSecAttrPort as String: space.port,
         kSecAttrSecurityDomain as String: httpMark + space.id,
         kSecAttrProtocol as String: space.scheme == "https" ? kSecAttrProtocolHTTPS : kSecAttrProtocolHTTP,
         kSecAttrAuthenticationType as String: kSecAttrAuthenticationTypeHTMLForm]
    }

    static func identity(_ space: HTTPAuthSpace, user: String) -> [String: Any] {
        attributes(space).merging([kSecClass as String: kSecClassInternetPassword,
                                   kSecAttrAccount as String: user]) { own, _ in own }
    }

    private static func space(from row: [String: Any]) -> HTTPAuthSpace? {
        guard let text = row[kSecAttrSecurityDomain as String] as? String, text.hasPrefix(httpMark),
              let space = try? JSONDecoder().decode(HTTPAuthSpace.self, from: Data(text.dropFirst(httpMark.count).utf8)),
              space.host == row[kSecAttrServer as String] as? String
        else { return nil }
        return space
    }

    private static func keptForServer(_ row: [String: Any]) -> Kept? {
        guard let space = space(from: row), var kept = kept(from: row) else { return nil }
        kept.http = space
        return kept
    }

    /// What is kept for this server, the one used last first. No secrets, as
    /// for every list (see `kept(for:)`).
    static func kept(for space: HTTPAuthSpace) -> [Kept] {
        rows(where: attributes(space)).compactMap(keptForServer).filter { $0.http == space }
            .sorted { ($0.used ?? .distantPast, $1.user) > ($1.used ?? .distantPast, $0.user) }
    }

    /// Every server's, for Settings' list.
    static func keptForServers() -> [Kept] {
        rows(where: [kSecAttrLabel as String: httpLabel]).compactMap(keptForServer)
    }

    @discardableResult
    static func save(user: String, password: String, for space: HTTPAuthSpace, used: Date? = Date()) -> Bool {
        guard !password.isEmpty, !space.id.isEmpty, let data = password.data(using: .utf8) else { return false }
        let identity = identity(space, user: user)
        var fields: [String: Any] = [kSecValueData as String: data]
        if let used { fields[kSecAttrComment as String] = String(used.timeIntervalSince1970) }
        let status = SecItemUpdate(identity as CFDictionary, fields as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var fresh = identity.merging(fields) { _, new in new }
        fresh[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(fresh as CFDictionary, nil) == errSecSuccess
    }
}
