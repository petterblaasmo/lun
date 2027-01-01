import Foundation
import OSLog
import Security

// Always Allow: an agent remembered, so its question isn't asked again, until
// you forget it in Settings. Allow Once is never kept here: it lasts as long
// as the client that was let in runs (AgentControl.once).
//
// What is remembered is never the name a client gives itself, which is its
// own word. It is the program that started the client — Claude Code's
// `claude`, T3 Code, Cursor, which run the app's helper (`lun mcp`) — with
// the name the client gave beside it. The helper itself is never enough:
// anything can run it.
//
// How the program is found: the client's audit token, from the socket
// (LOCAL_PEERTOKEN), names the very process that connected, never a pid
// some other process has since been given. Its parent is looked up by pid,
// which has no token to be had; the chain is read again once the parent's
// signature has been checked: the client still alive by its token, its
// parent the same pid, started at the same moment. A parent that died
// leaves its children to launchd, so a pid given to someone else no longer
// reads as the parent.
//
// A program signed by a named developer is known by its signature: its
// identifier and its maker's team, so an update is still it and nothing else
// is. For Claude Code and OpenCode the requirement is written out here
// (AgentLauncher.requirements). One that isn't, as Codex's CLI from npm or
// Homebrew, is known only by where it is on this Mac (AgentLauncher.place):
// weaker, since whatever is put there instead is let in too, and the
// question says so before you press Always Allow. Never a shell, an
// interpreter or tmux, which run whatever they are given: those can only be
// allowed once. Checked again on every connection: the parent must be what
// was remembered, and the client give the same name; anything else and the
// question is asked. Stop only disconnects it: it stays allowed, and
// Settings forgets it. It never carries "Let it see my open tabs": let in
// without asking, an agent sees its own tabs, and your dev servers' if you
// ticked that when you allowed it.
//
// Kept in the keychain's data protection half, under Search's own access
// group, as the switch's mark is (SwitchMark): only an app signed as Search
// with its profile reads or writes it, so another program writing the
// defaults, or a file, adds nobody. A copy of Search built without the
// profile has nowhere safe to keep it, and asks every time. Turning the
// setting off — or on — forgets everyone.
//
// Even remembered, it is the same connection: Stop shows for as long as it
// is there, it works in tabs of its own, and every limit in AgentControl
// holds.

/// The program that started an agent's client, as its code signature says.
struct AgentLauncher: Equatable {
    /// Its executable, as it ran.
    var path = ""
    var identifier = ""
    var team = ""
    /// Who signed it, from its certificate: "Developer ID Application: Anthropic PBC (Q6L2SF6YDW)".
    var signer = ""
    /// Its designated requirement, as text.
    var requirement = ""
    var adhoc = false
    var signed = false
    /// Why it can't be remembered, or nil when it can (AgentLauncher.refusal).
    var unrememberable: String?

    var name: String { Self.called(path) }

    /// A program as a person would name it, from its executable's path: the
    /// app it is part of, the file's name, or the folder it is kept in when
    /// the file is named for its version — Claude Code keeps each one as
    /// …/claude/versions/2.1.332.
    static func called(_ path: String, own: URL = Bundle.main.bundleURL) -> String {
        var parts = path.split(separator: "/").map(String.init)
        guard let file = parts.last else { return "" }
        // Apps start their servers through helpers of their own: Claude's
        // "disclaimer", VS Code's and Cursor's "Code Helper (Plugin)". Named
        // for the outermost app, as the Dock names it. Not this Lun's own
        // helper, which is "lun".
        if let outer = parts.firstIndex(where: { $0.hasSuffix(".app") }), outer < parts.count - 1 {
            let app = URL(fileURLWithPath: "/" + parts[...outer].joined(separator: "/"))
            if app.resolvingSymlinksInPath().path != own.resolvingSymlinksInPath().path {
                return String(parts[outer].dropLast(4))
            }
        }
        guard isVersion(file) else { return file }
        parts.removeLast()
        while let folder = parts.last, isVersion(folder) || ["versions", "bin", "libexec", "current"].contains(folder.lowercased()) {
            parts.removeLast()
        }
        return parts.last ?? file
    }

    /// "2.1.332", "1.0.3-beta": a digit first, a dot somewhere, nothing a
    /// version doesn't have. "7z" and "python3.14" are names.
    private static func isVersion(_ name: String) -> Bool {
        name.first?.isNumber == true && name.contains(".")
            && name.allSatisfy { $0.isNumber || $0.isLetter || ".-+_".contains($0) }
    }

    /// The signer as a person would say it: "Anthropic PBC".
    var who: String {
        var text = signer
        for prefix in ["Developer ID Application: ", "Apple Development: ", "Apple Distribution: ", "Mac Developer: "]
        where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        if let open = text.range(of: " (", options: .backwards), text.hasSuffix(")") { text = String(text[..<open.lowerBound]) }
        return text.isEmpty ? team : text
    }

    /// What agents' own programs are checked against, and remembered by:
    /// written here. Each: its identifier, a Developer ID certificate from
    /// Apple, its maker's team (Anthropic's for Claude Code, Anomaly
    /// Innovations' for OpenCode).
    static let requirements: [String: String] = [
        "com.anthropic.claude-code": #"identifier "com.anthropic.claude-code" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "Q6L2SF6YDW""#,
        "opencode": #"identifier "opencode" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = "5NZ4Q7NXJ4""#,
    ]

    /// Its signature passed the requirement made for it (`signature`); false
    /// for one whose certificate names its team another way, as the App
    /// Store's do, which is known by its place instead.
    var passesOwn = true

    /// What its signature is checked against, for one signed by a named
    /// developer: Lun's own for an agent it knows, or its identifier and team.
    var signature: String? {
        guard signed, !adhoc, !team.isEmpty else { return nil }
        if let known = Self.requirements[identifier], known.contains("\"\(team)\"") { return known }
        // Both go into the requirement's own language: nothing that could
        // end the quotes they stand in.
        let plain = { (text: String) in !text.isEmpty && !text.contains { $0 == "\"" || $0 == "\\" || $0.isNewline } }
        guard plain(identifier), plain(team) else { return nil }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// Where it is, for one with no signature to know it by: its path, with
    /// each folder named for a version left open, so an update is still it
    /// (/opt/homebrew/Caskroom/codex/0.80.0/codex).
    static let placed = "place:"
    static func place(_ path: String) -> String {
        placed + path.split(separator: "/", omittingEmptySubsequences: false)
            .map { isVersion(String($0)) ? "*" : String($0) }.joined(separator: "/")
    }

    /// Known only by where it is: the question says so.
    var byPlace: Bool { signature == nil || !passesOwn }

    /// What this launcher is remembered by, once it can be.
    var rememberedBy: String? {
        guard unrememberable == nil, !path.isEmpty else { return nil }
        return byPlace ? Self.place(path) : signature
    }

    /// Programs that run whatever they are given: remembered, any script
    /// would be let in.
    private static let runners: Set<String> = [
        "sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "nu", "pwsh", "env", "xargs", "nohup", "sudo", "login", "launchd",
        "node", "nodejs", "bun", "deno", "npm", "npx", "pnpm", "yarn", "python", "pythonw", "uv", "uvx", "pipx", "ruby", "perl", "php",
        "lua", "java", "osascript", "tmux", "screen", "electron", "automator", "script editor",
    ]

    static func runsAnything(_ path: String) -> Bool {
        var file = (path.split(separator: "/").last.map(String.init) ?? "").lowercased()
        // Signed code in an app is known by the app: Xcode's python is
        // …/Resources/Python.app.
        if file.hasSuffix(".app") { file.removeLast(4) }
        // python3.14 and node22 are python and node.
        let name = String(file.prefix { !$0.isNumber })
        return runners.contains(file) || runners.contains(name)
            || ["/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/"].contains { path.hasPrefix($0) }
    }

    /// Why a launcher can't be remembered, or nil when it can.
    static func refusal(path: String) -> String? {
        guard !path.isEmpty else { return "Lun couldn't tell which program started it" }
        guard !runsAnything(path) else { return "it was started by \(called(path)), which runs anything it's given" }
        return nil
    }
}

// MARK: - the signature

enum AgentIdentity {
    static let log = Logger(subsystem: "com.lunbrowser.lun", category: "Agent")

    /// The audit token of the process at the other end of a Unix socket: the
    /// process that connected, as the kernel knows it (pid and its version).
    static func token(of fd: Int32) -> audit_token_t? {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        // SOL_LOCAL, LOCAL_PEERTOKEN.
        guard getsockopt(fd, 0, 0x006, &token, &size) == 0, size == socklen_t(MemoryLayout<audit_token_t>.size) else { return nil }
        return token
    }

    static func pid(_ token: audit_token_t) -> pid_t { pid_t(bitPattern: token.val.5) }

    /// A running process's code: by its audit token, or by pid.
    static func code(token: audit_token_t) -> SecCode? {
        var token = token
        let data = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        return guest([kSecGuestAttributeAudit: data])
    }

    static func code(pid: pid_t) -> SecCode? { guest([kSecGuestAttributePid: NSNumber(value: pid)]) }

    private static func guest(_ attributes: [CFString: Any]) -> SecCode? {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess else { return nil }
        return code
    }

    /// A process's parent and the moment it started.
    static func process(_ pid: pid_t) -> (parent: pid_t, started: timeval)? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        return (info.kp_eproc.e_ppid, info.kp_proc.p_starttime)
    }

    /// Whether running code passes a requirement written as text: its
    /// signature valid now, in the kernel's eyes and on disk, and the
    /// requirement met.
    static func passes(_ code: SecCode, _ requirement: String) -> Bool {
        var made: SecRequirement?
        guard !requirement.isEmpty, SecRequirementCreateWithString(requirement as CFString, [], &made) == errSecSuccess,
              let made else { return false }
        return SecCodeCheckValidity(code, [], made) == errSecSuccess
    }

    /// Whether a running launcher is what was remembered: its signature
    /// passes that, or, for one known by its place, it is there.
    static func meets(_ code: SecCode, _ launcher: AgentLauncher, _ remembered: String) -> Bool {
        guard remembered.hasPrefix(AgentLauncher.placed) else { return passes(code, remembered) }
        return !launcher.path.isEmpty && AgentLauncher.place(launcher.path) == remembered
    }

    /// What a running process's signature says.
    static func describe(_ code: SecCode) -> AgentLauncher {
        var out = AgentLauncher()
        out.signed = SecCodeCheckValidity(code, [], nil) == errSecSuccess
        var staticCode: SecStaticCode?
        if SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode {
            var path: CFURL?
            if SecCodeCopyPath(staticCode, [], &path) == errSecSuccess, let path { out.path = (path as URL).path }
            var info: CFDictionary?
            if SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
               let info = info as? [String: Any] {
                out.identifier = info[kSecCodeInfoIdentifier as String] as? String ?? ""
                out.team = info[kSecCodeInfoTeamIdentifier as String] as? String ?? ""
                let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
                out.adhoc = flags & SecCodeSignatureFlags.adhoc.rawValue != 0
                if let leaf = (info[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first {
                    out.signer = SecCertificateCopySubjectSummary(leaf) as String? ?? ""
                }
            }
            var requirement: SecRequirement?
            var text: CFString?
            if SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
               SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text {
                out.requirement = text as String
            }
        }
        if out.requirement.isEmpty { out.signed = false }
        out.unrememberable = AgentLauncher.refusal(path: out.path)
        // What it says it is, checked against what that must be.
        if let own = out.signature { out.passesOwn = passes(code, own) }
        return out
    }

    /// The program that started the client at the other end of `token`, and
    /// which of `requirements` it passes — or nil when the chain can't be
    /// read, or changed while it was being read. Slow (the signature is
    /// checked on disk): never on the main thread.
    static func examine(_ token: audit_token_t, against requirements: [String]) -> (launcher: AgentLauncher, passed: Set<String>)? {
        let peer = pid(token)
        // The client by its token: alive, and the very process that connected.
        guard peer > 0, code(token: token) != nil, let before = process(peer), before.parent > 1,
              let parentBefore = process(before.parent), let parent = code(pid: before.parent) else { return nil }
        let launcher = describe(parent)
        let passed = Set(requirements.filter { meets(parent, launcher, $0) })
        // The same chain afterwards: the client still the one that
        // connected, its parent the same pid, started at the same moment.
        guard code(token: token) != nil, let after = process(peer), after.parent == before.parent,
              let parentAfter = process(before.parent),
              parentAfter.started.tv_sec == parentBefore.started.tv_sec,
              parentAfter.started.tv_usec == parentBefore.started.tv_usec else {
            log.notice("the program that started an agent changed while it was being checked")
            return nil
        }
        return (launcher, passed)
    }
}

// MARK: - what is remembered

/// One agent you allowed, remembered.
struct RememberedAgent: Codable, Equatable, Identifiable {
    /// The name it gave itself, as shown ("Claude Code").
    var client: String
    /// What the program that started it is known by (AgentLauncher.rememberedBy).
    var requirement: String
    var team: String
    var identifier: String
    /// "Anthropic PBC".
    var signer: String
    /// Where that program was, the last time: shown, not checked — an update
    /// moves it (~/.local/share/claude/versions/<version>).
    var path: String
    var added: Date
    var used: Date
    /// Stopped, in a Lun from before Stop only disconnected: read so
    /// that entry is forgotten (AgentTrust.init), never written.
    var suspended: Bool?
    /// Put there by the bench in a probe's world (`agents trust`), for a
    /// program that couldn't otherwise be remembered. Never honoured outside
    /// a test run.
    var simulated: Bool?
    /// "Use my dev servers", ticked when it was allowed: carried when it is
    /// let in without asking.
    var devServers: Bool?
    /// Always Allow: kept until you forget it. Nil for one from before that
    /// button, when Allow was remembered for a while.
    var always: Bool?
    /// Allowed by a question that said it may sign in with your saved
    /// passwords (AgentSignIn). Nil for one from before it did.
    var passwords: Bool?
    /// Let in by a question that said less than it does now: asked about
    /// once more, and then remembered with it. A probe's own only when it
    /// says so, as no question of yours let it in.
    var asksAnew: Bool { simulated == true ? passwords == false : passwords != true }

    var id: String { client + "\n" + requirement }

    /// From before Always Allow: remembered for this long after it was granted…
    static let lasts: TimeInterval = 30 * 86_400
    /// …and for this long after it was last let in, whichever ends first.
    static let idleLasts: TimeInterval = 7 * 86_400

    /// When it is forgotten by itself: never, for Always Allow. Before it, 7
    /// days unused, and for one without your dev servers 30 days after it
    /// was granted at most.
    var expires: Date {
        if always == true { return .distantFuture }
        let idle = used.addingTimeInterval(Self.idleLasts)
        return devServers == true ? idle : min(added.addingTimeInterval(Self.lasts), idle)
    }
    func expired(at now: Date) -> Bool { now >= expires }
}

/// Where the remembered agents are kept.
protocol AgentVault {
    /// There is somewhere safe to keep them.
    var usable: Bool { get }
    func read() -> Data?
    @discardableResult func write(_ data: Data) -> Bool
    func erase()
}

/// The keychain's data protection half, under Search's own access group: what
/// SwitchMark keeps the switch's mark in.
struct KeychainVault: AgentVault {
    let service: String
    let account: String

    /// Search's own access group, named outright: the application identifier
    /// this copy is signed with (TEAM.com.lunbrowser.lun), from its own
    /// entitlements. A copy without one has no group, and nowhere to keep this.
    static let group: String? = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil)
        else { return nil }
        return value as? String
    }()

    static let agents = KeychainVault(service: "com.lunbrowser.lun.agents.trusted",
                                      account: Store.world.map { "trusted (\($0))" } ?? "trusted")

    private var query: [String: Any] {
        var out: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecUseDataProtectionKeychain as String: true,
                                  kSecAttrService as String: service,
                                  kSecAttrAccount as String: account]
        if let group = Self.group { out[kSecAttrAccessGroup as String] = group }
        return out
    }

    /// A copy built without Search's profile has no access group: no.
    var usable: Bool {
        guard Self.group != nil else { return false }
        var asked = query
        asked[kSecReturnAttributes as String] = true
        let status = SecItemCopyMatching(asked as CFDictionary, nil)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    func read() -> Data? {
        var asked = query
        asked[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess else { return nil }
        return found as? Data
    }

    func write(_ data: Data) -> Bool {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func erase() {
        SecItemDelete(query as CFDictionary)
    }
}

/// For the tests and the probes: somewhere in memory.
final class MemoryVault: AgentVault {
    var data: Data?
    var usable = true
    /// Every write fails, as a keychain might.
    var refuses = false
    init(_ data: Data? = nil) { self.data = data }
    func read() -> Data? { usable ? data : nil }
    func write(_ data: Data) -> Bool {
        guard usable, !refuses else { return false }
        self.data = data
        return true
    }
    func erase() { data = nil }
}

@MainActor
final class AgentTrust: ObservableObject {
    /// The keychain's; in a probe's world that asks for it, in memory, as a
    /// development build has nowhere safe to keep an agent (Store.testing).
    static let shared = AgentTrust(vault: Store.testing && ProcessInfo.processInfo.environment["SEARCH_TRUST_IN_MEMORY"] == "1"
        ? MemoryVault() : KeychainVault.agents)

    @Published private(set) var remembered: [RememberedAgent] = []
    private let vault: AgentVault
    /// Whether this copy can keep anyone, asked once.
    let usable: Bool

    init(vault: AgentVault, now: Date = Date()) {
        self.vault = vault
        usable = vault.usable
        if usable, let data = vault.read(),
           let found = try? JSONDecoder().decode([RememberedAgent].self, from: data) {
            // What has run out is forgotten for good, and so is what an
            // older Lun's Stop set to be asked again: asked once more, and
            // remembered again on Allow. Left out here even if the keychain
            // won't take the change.
            let kept = found.filter { !$0.expired(at: now) && $0.suspended != true }
            remembered = kept
            if kept != found { _ = save(kept) }
        }
    }

    /// Always Allow: the client by its name, the program that started it by
    /// its signature or its place. Only a launcher that can be.
    @discardableResult
    func remember(client: String, launcher: AgentLauncher, devServers: Bool = false, now: Date = Date()) -> Bool {
        guard usable, let requirement = launcher.rememberedBy else { return false }
        let entry = RememberedAgent(client: client, requirement: requirement, team: launcher.team,
                                    identifier: launcher.identifier, signer: launcher.who, path: launcher.path,
                                    added: now, used: now, devServers: devServers ? true : nil, always: true, passwords: true)
        return keep(entry)
    }

    /// The bench's, in a probe's world only: a requirement remembered for a
    /// launcher that couldn't otherwise be — a test harness's own.
    @discardableResult
    func rememberSimulated(client: String, requirement: String, added: Date = Date(), devServers: Bool = false, old: Bool = false) -> Bool {
        guard Store.testing, usable else { return false }
        return keep(RememberedAgent(client: client, requirement: requirement, team: "TESTTEAM", identifier: "probe",
                                    signer: "a probe", path: "", added: added, used: added, simulated: true,
                                    devServers: devServers ? true : nil, passwords: old ? false : true))
    }

    private func keep(_ entry: RememberedAgent) -> Bool {
        var next = remembered.filter { $0.id != entry.id }
        next.append(entry)
        return save(next)
    }

    /// Asked again from now on.
    func forget(_ id: RememberedAgent.ID) {
        _ = save(remembered.filter { $0.id != id })
    }

    func forgetAll() {
        vault.erase()
        remembered = []
    }

    /// Last let in now.
    func used(_ entry: RememberedAgent, now: Date = Date()) {
        guard let index = remembered.firstIndex(where: { $0.id == entry.id }) else { return }
        var next = remembered
        next[index].used = now
        next[index].path = entry.path
        _ = save(next)
    }

    private func save(_ next: [RememberedAgent]) -> Bool {
        guard usable, let data = try? JSONEncoder().encode(next) else { return false }
        if next.isEmpty {
            vault.erase()
        } else if !vault.write(data) {
            return false
        }
        remembered = next
        return true
    }

    /// The requirements to check a client by, before it is let in: those
    /// remembered under the name it gave.
    func requirements(for client: String, now: Date = Date()) -> [String] {
        remembered.filter { $0.client == client && !$0.expired(at: now) }.map(\.requirement)
    }

    /// The entry that lets a connection in without asking, if one does: the
    /// same name, and the program that started it passing that entry's
    /// requirement (`passed`, from AgentIdentity.examine) and still one that
    /// could be remembered. Nothing read, nothing let in.
    static func match(client: String, launcher: AgentLauncher?, passed: Set<String>,
                      among remembered: [RememberedAgent], testing: Bool = Store.testing, now: Date = Date()) -> RememberedAgent? {
        guard let launcher else { return nil }
        return remembered.first { entry in
            guard entry.client == client, passed.contains(entry.requirement),
                  !entry.expired(at: now) else { return false }
            if entry.simulated == true { return testing }
            return launcher.unrememberable == nil
        }
    }
}
