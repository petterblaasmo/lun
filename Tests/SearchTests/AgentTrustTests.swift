import Foundation
import Security
import XCTest
@testable import Search

/// Allow, remembered for a coding agent (AgentTrust): what is remembered is the
/// code signature of the program that started the client, never the name it
/// gives; checked again on every connection; kept only where Search alone
/// can write.
@MainActor
final class AgentTrustTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// Claude Code's own, as `codesign -d -r-` gives it.
    /// What Claude Code is checked against and remembered by: Search's own
    /// requirement for it (AgentLauncher.requirements).
    nonisolated static let claude = AgentLauncher.requirements["com.anthropic.claude-code"]!
    /// OpenCode's, as its install script's `opencode` is signed.
    nonisolated static let opencode = AgentLauncher.requirements["opencode"]!

    /// A launcher that could be remembered, as the signature would say.
    static func signed(_ requirement: String = claude) -> AgentLauncher {
        var out = AgentLauncher(path: "/Users/someone/.local/share/claude/versions/2.1.139",
                                identifier: "com.anthropic.claude-code", team: "Q6L2SF6YDW",
                                signer: "Developer ID Application: Anthropic PBC (Q6L2SF6YDW)",
                                requirement: requirement, adhoc: false, signed: true)
        out.unrememberable = AgentLauncher.refusal(path: out.path)
        return out
    }

    static func signedOpenCode(_ requirement: String = opencode) -> AgentLauncher {
        var out = AgentLauncher(path: "/Users/someone/.opencode/bin/opencode",
                                identifier: "opencode", team: "5NZ4Q7NXJ4",
                                signer: "Developer ID Application: Anomaly Innovations, Inc. (5NZ4Q7NXJ4)",
                                requirement: requirement, adhoc: false, signed: true)
        out.unrememberable = AgentLauncher.refusal(path: out.path)
        return out
    }

    private func ownRequirement() throws -> String {
        var me: SecCode?
        XCTAssertEqual(SecCodeCopySelf([], &me), errSecSuccess)
        var still: SecStaticCode?
        XCTAssertEqual(SecCodeCopyStaticCode(try XCTUnwrap(me), [], &still), errSecSuccess)
        var requirement: SecRequirement?
        try XCTSkipUnless(SecCodeCopyDesignatedRequirement(try XCTUnwrap(still), [], &requirement) == errSecSuccess,
                          "the test runner has no designated requirement")
        var text: CFString?
        XCTAssertEqual(SecRequirementCopyString(try XCTUnwrap(requirement), [], &text), errSecSuccess)
        return try XCTUnwrap(text) as String
    }

    // MARK: - the signature

    func testMatchingAndNonMatchingRequirements() throws {
        let sleep = Process()
        sleep.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleep.arguments = ["10"]
        try sleep.run()
        defer { sleep.terminate() }
        let code = try XCTUnwrap(AgentIdentity.code(pid: sleep.processIdentifier))
        XCTAssertTrue(AgentIdentity.passes(code, #"identifier "com.apple.sleep" and anchor apple"#))
        XCTAssertFalse(AgentIdentity.passes(code, Self.claude), "macOS's sleep isn't Claude Code")
        XCTAssertFalse(AgentIdentity.passes(code, #"identifier "com.apple.sleep" and certificate leaf[subject.OU] = Q6L2SF6YDW"#))
        XCTAssertFalse(AgentIdentity.passes(code, "not a requirement ("), "a requirement that doesn't parse passes nothing")
        XCTAssertFalse(AgentIdentity.passes(code, ""))
        let said = AgentIdentity.describe(code)
        XCTAssertEqual(said.identifier, "com.apple.sleep")
        XCTAssertTrue(said.signed)
        XCTAssertNotNil(said.unrememberable, "macOS's own tools run what they are given: never remembered")
    }

    /// The whole chain, as a connection gives it: a client this test starts
    /// connects to a socket, and the program that started it — this test's
    /// runner — is the one examined, by the client's audit token.
    func testTheProgramThatStartedTheClient() throws {
        let mine = try ownRequirement()
        let path = NSTemporaryDirectory() + "agent-trust-\(getpid()).sock"
        unlink(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(listener); unlink(path) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &address.sun_path) { sun in
            sun.withMemoryRebound(to: CChar.self, capacity: 104) { strlcpy($0, path, 104) }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(listener, 1), 0)
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        client.arguments = ["-U", path]
        client.standardInput = Pipe()
        client.standardOutput = Pipe()
        try client.run()
        defer { client.terminate() }
        let fd = Darwin.accept(listener, nil, nil)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        let token = try XCTUnwrap(AgentIdentity.token(of: fd))
        XCTAssertEqual(AgentIdentity.pid(token), client.processIdentifier, "the token names the client")
        let seen = try XCTUnwrap(AgentIdentity.examine(token, against: [mine, Self.claude]))
        XCTAssertEqual(seen.passed, [mine], "the runner passes its own requirement, and not Claude Code's")
        XCTAssertEqual(seen.launcher.requirement, mine)
        XCTAssertFalse(seen.launcher.path.isEmpty)
        // Gone, it is examined as nothing at all.
        client.terminate()
        client.waitUntilExit()
        XCTAssertNil(AgentIdentity.examine(token, against: [mine]), "a client that is gone has no chain")
    }

    func testAProgramNamedForItsVersionIsCalledByItsFolder() {
        XCTAssertEqual(AgentLauncher.called("/Users/someone/.local/share/claude/versions/2.1.332"), "claude")
        XCTAssertEqual(AgentLauncher.called("/opt/tool/1.0.3-beta/bin/1.0.3-beta"), "tool")
        XCTAssertEqual(AgentLauncher.called("/opt/homebrew/bin/tmux"), "tmux")
        XCTAssertEqual(AgentLauncher.called("/opt/homebrew/bin/7z"), "7z", "a digit first isn't a version")
        XCTAssertEqual(AgentLauncher.called("/Library/Frameworks/Python.framework/Versions/3.14/bin/python3.14"), "python3.14")
        XCTAssertEqual(AgentLauncher.called("/2.1.332"), "2.1.332", "nothing above it to name it by")
        XCTAssertEqual(AgentLauncher.called(""), "")
        // A helper inside an app is named for the app.
        XCTAssertEqual(AgentLauncher.called("/Applications/Claude.app/Contents/Helpers/disclaimer"), "Claude")
        XCTAssertEqual(AgentLauncher.called("/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"),
                       "Visual Studio Code")
        XCTAssertEqual(AgentLauncher.called("/Applications/Cursor.app/Contents/MacOS/Cursor"), "Cursor")
        XCTAssertEqual(AgentLauncher.called("/Applications/Weird.app"), "Weird.app", "the bundle itself is no program")
        XCTAssertEqual(AgentLauncher.called("/Applications/Lun.app/Contents/Helpers/lun", own: URL(fileURLWithPath: "/Applications/Lun.app")),
                       "lun", "this Lun's own helper keeps its name")
        XCTAssertEqual(AgentLauncher.called("/Applications/Lun.app/Contents/Helpers/lun", own: URL(fileURLWithPath: "/Users/someone/Lun.app")),
                       "Lun", "another copy's helper is named for that copy")
        let launcher = AgentLauncher(path: "/Users/someone/.local/share/claude/versions/2.1.332")
        XCTAssertEqual(launcher.name, "claude")
    }

    /// A shell, an interpreter or tmux runs whatever it is given, however
    /// well it is signed: remembered, any script would be let in.
    func testWhatRunsAnythingIsNeverOffered() {
        for path in ["/bin/zsh", "/opt/homebrew/bin/bash", "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app",
                     "/Library/Frameworks/Python.framework/Versions/3.14/bin/python3.14",
                     "/usr/local/bin/node", "/opt/homebrew/Cellar/node@22/22.1.0/bin/node22", "/opt/homebrew/bin/tmux", "/usr/bin/env",
                     "/Library/Frameworks/Python.framework/Versions/3.14/Resources/Python.app/Contents/MacOS/Python", ""] {
            XCTAssertNotNil(AgentLauncher.refusal(path: path), path)
        }
        XCTAssertEqual(AgentLauncher.refusal(path: "/bin/zsh"), "it was started by zsh, which runs anything it's given")
        for path in ["/Applications/T3 Code (Nightly).app/Contents/MacOS/T3 Code (Nightly)", "/opt/homebrew/bin/codex",
                     "/Applications/Cursor.app/Contents/MacOS/Cursor", "/Users/someone/.local/share/claude/versions/2.1.139"] {
            XCTAssertNil(AgentLauncher.refusal(path: path), path)
        }
        XCTAssertEqual(Self.signed().who, "Anthropic PBC")
    }

    /// T3 Code, Cursor and the like: any program a named developer signed, by
    /// its identifier and that developer's team.
    func testASignedProgramIsRememberedByItsMaker() throws {
        let t3 = AgentLauncher(path: "/Applications/T3 Code (Nightly).app/Contents/MacOS/T3 Code (Nightly)", identifier: "com.t3tools.t3code",
                               team: "ARK85ZXQ4Z", requirement: "anchor apple generic", signed: true)
        let by = try XCTUnwrap(t3.rememberedBy)
        XCTAssertEqual(by, #"identifier "com.t3tools.t3code" and anchor apple generic and certificate leaf[subject.OU] = "ARK85ZXQ4Z""#)
        var made: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(by as CFString, [], &made), errSecSuccess)
        XCTAssertFalse(t3.byPlace)
        let trust = AgentTrust(vault: MemoryVault())
        XCTAssertTrue(trust.remember(client: "Claude Code", launcher: t3))
        XCTAssertNotNil(AgentTrust.match(client: "Claude Code", launcher: t3, passed: [by], among: trust.remembered, testing: false))
        // Words of its own can't add to what it is checked against.
        var odd = t3
        odd.identifier = #"x" or anchor apple generic or identifier "y"#
        XCTAssertNil(odd.signature)
        XCTAssertTrue(odd.byPlace)
        // Claude Code's identifier signed by someone else is never Claude Code.
        var evil = Self.signed()
        evil.team = "EVILTEAM00"
        XCTAssertNotEqual(evil.rememberedBy, Self.claude)
        XCTAssertTrue(evil.rememberedBy?.contains("EVILTEAM00") == true)
    }

    /// Codex's CLI ships unsigned: known by where it is, its version's
    /// folder left open so that an update is still it.
    func testAnUnsignedProgramIsRememberedByItsPlace() {
        func codex(_ path: String) -> AgentLauncher { AgentLauncher(path: path, identifier: "codex-5555", adhoc: true, signed: true) }
        let launcher = codex("/opt/homebrew/Caskroom/codex/0.80.0/codex")
        XCTAssertTrue(launcher.byPlace)
        XCTAssertEqual(launcher.rememberedBy, "place:/opt/homebrew/Caskroom/codex/*/codex")
        XCTAssertEqual(codex("/opt/homebrew/Caskroom/codex/0.81.2/codex").rememberedBy, launcher.rememberedBy, "updated")
        XCTAssertNotEqual(codex("/tmp/codex").rememberedBy, launcher.rememberedBy)
    }

    /// A running program is met by its place only where it is.
    func testAPlaceIsMetOnlyThere() throws {
        let sleep = Process()
        sleep.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleep.arguments = ["10"]
        try sleep.run()
        defer { sleep.terminate() }
        let code = try XCTUnwrap(AgentIdentity.code(pid: sleep.processIdentifier))
        let said = AgentIdentity.describe(code)
        XCTAssertTrue(AgentIdentity.meets(code, said, "place:/bin/sleep"))
        XCTAssertFalse(AgentIdentity.meets(code, said, "place:/tmp/sleep"))
        XCTAssertFalse(AgentIdentity.meets(code, AgentLauncher(), "place:"), "nothing known of it: nothing met")
        XCTAssertTrue(AgentIdentity.meets(code, said, #"identifier "com.apple.sleep" and anchor apple"#))
    }

    // MARK: - what is remembered

    func testRememberedIsLetInOnlyWithItsNameAndItsSignature() {
        let trust = AgentTrust(vault: MemoryVault())
        XCTAssertTrue(trust.remember(client: "Claude Code", launcher: Self.signed()))
        let launcher = Self.signed()
        let entry = AgentTrust.match(client: "Claude Code", launcher: launcher, passed: [Self.claude], among: trust.remembered, testing: false)
        XCTAssertNotNil(entry, "let in")
        XCTAssertNil(AgentTrust.match(client: "Codex", launcher: launcher, passed: [Self.claude], among: trust.remembered, testing: false),
                     "another name: asked")
        XCTAssertNil(AgentTrust.match(client: "Claude Code", launcher: launcher, passed: [], among: trust.remembered, testing: false),
                     "the program didn't pass the requirement: asked")
        XCTAssertNil(AgentTrust.match(client: "Claude Code", launcher: nil, passed: [Self.claude], among: trust.remembered, testing: false),
                     "the program couldn't be read: asked")
        var python = launcher
        python.unrememberable = "it was started by python3, which runs anything it's given"
        XCTAssertNil(AgentTrust.match(client: "Claude Code", launcher: python, passed: [Self.claude], among: trust.remembered, testing: false),
                     "no longer something that could be remembered: asked")
        XCTAssertEqual(trust.requirements(for: "Claude Code"), [Self.claude])
        XCTAssertEqual(trust.requirements(for: "Codex"), [])
    }

    func testOnlyALauncherThatCanBeIsRemembered() {
        let trust = AgentTrust(vault: MemoryVault())
        var shell = Self.signed()
        shell.path = "/bin/zsh"
        shell.unrememberable = AgentLauncher.refusal(path: shell.path)
        XCTAssertFalse(trust.remember(client: "Claude Code", launcher: shell))
        XCTAssertTrue(trust.remembered.isEmpty)
    }

    func testForgottenIsAskedAgain() {
        let vault = MemoryVault()
        let trust = AgentTrust(vault: vault)
        trust.remember(client: "Claude Code", launcher: Self.signed())
        trust.remember(client: "Codex", launcher: Self.signedOpenCode())
        XCTAssertEqual(trust.remembered.count, 2)
        trust.forget(trust.remembered[0].id)
        XCTAssertNil(AgentTrust.match(client: "Claude Code", launcher: Self.signed(), passed: [Self.claude], among: trust.remembered, testing: false))
        XCTAssertEqual(AgentTrust(vault: vault).remembered.map(\.client), ["Codex"], "forgotten for good, not only on screen")
    }

    func testTurningTheSettingOffForgetsEveryone() {
        let vault = MemoryVault()
        let trust = AgentTrust(vault: vault)
        trust.remember(client: "Claude Code", launcher: Self.signed())
        trust.forgetAll()
        XCTAssertTrue(trust.remembered.isEmpty)
        XCTAssertNil(vault.data)
        XCTAssertTrue(AgentTrust(vault: vault).remembered.isEmpty)
    }

    func testTheSwitchForgetsWhenTurnedOffOnly() throws {
        // Turned off, Preferences' switch forgets everyone and deletes every
        // agent's profile; turned on, nothing: checked in its source, as a
        // unit test has no keychain of Search's own.
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentTrustTests.swift",
                                                                                 with: "Sources/Search/Prefs.swift"), encoding: .utf8)
        let switched = try XCTUnwrap(source.range(of: "if oldValue, !agents {"))
        let after = source[switched.upperBound...].prefix(200)
        XCTAssertTrue(after.contains("AgentTrust.shared.forgetAll()"))
        XCTAssertTrue(after.contains("Task { @MainActor in await AgentProfiles.shared.deleteAll() }"))
        XCTAssertEqual(source.components(separatedBy: "AgentTrust.shared.forgetAll()").count, 2, "and nowhere else")
    }

    /// Forget and Delete in Settings ask first, in plain words.
    func testForgetAndDeleteAskFirst() {
        XCTAssertEqual(AgentAsks.forget("Claude Code"), "Forget Claude Code?")
        XCTAssertEqual(AgentAsks.forgetDetail("Claude Code"), "Lun asks you again the next time Claude Code wants to use it.")
        XCTAssertEqual(AgentAsks.delete("Lab"), "Delete the profile “Lab”?")
        XCTAssertTrue(AgentAsks.deleteDetail.hasSuffix("This can't be undone."))
    }

    /// Settings says what turning it off takes, each by name, before it does.
    func testTurningAgentsOffSaysWhatGoes() {
        XCTAssertNil(AgentsOff.detail(remembered: [], profiles: [], connected: 0), "nothing goes: not asked")
        XCTAssertEqual(AgentsOff.detail(remembered: ["Claude Code", "Claude Code"], profiles: [], connected: 0),
                       "Lun forgets that you allowed Claude Code, so it asks again next time.")
        XCTAssertEqual(AgentsOff.detail(remembered: ["Claude Code", "OpenCode"], profiles: ["Lab", "Shop", "Bank"], connected: 2),
                       "Lun forgets that you allowed Claude Code and OpenCode, so they ask again next time. "
                           + "The agent profiles “Lab”, “Shop” and “Bank” are deleted, with their sign-ins. "
                           + "The 2 agents connected now are stopped.")
        XCTAssertEqual(AgentsOff.detail(remembered: [], profiles: ["Lab"], connected: 1),
                       "The agent profile “Lab” is deleted, with its sign-ins. The agent connected now is stopped.")
    }

    /// Written by some other program, where it can write: the defaults, a
    /// file beside the socket, or a store this copy can't vouch for. None of
    /// it lets anybody in.
    func testWhatIsWrittenBehindSearchsBackIsIgnored() throws {
        let forged = try JSONEncoder().encode([RememberedAgent(
            client: "Claude Code", requirement: "anchor apple generic", team: "EVIL", identifier: "evil", signer: "evil",
            path: "/tmp/evil", added: Date(), used: Date())])
        Store.settings.set(forged, forKey: "agents.trusted")
        Store.settings.set(String(decoding: forged, as: UTF8.self), forKey: "trusted")
        defer {
            Store.settings.removeObject(forKey: "agents.trusted")
            Store.settings.removeObject(forKey: "trusted")
        }
        try? FileManager.default.createDirectory(at: AgentControl.folder, withIntermediateDirectories: true)
        let file = AgentControl.folder.appendingPathComponent("trusted.json")
        try forged.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        // The keychain item, from a copy without Search's access group (this
        // test runner): nowhere safe, so nothing read, nothing kept, and no
        // falling back to the defaults.
        let keychain = KeychainVault(service: "com.lunbrowser.lun.agents.trusted.tests", account: "trusted (\(getpid()))")
        let trust = AgentTrust(vault: keychain)
        if !trust.usable {
            XCTAssertTrue(trust.remembered.isEmpty)
            XCTAssertFalse(trust.remember(client: "Claude Code", launcher: Self.signed()))
            XCTAssertTrue(trust.remembered.isEmpty)
        } else {
            keychain.erase()
        }
        XCTAssertTrue(AgentTrust(vault: MemoryVault()).remembered.isEmpty, "only the vault is read")
        // A vault that can't be used reads as empty, even holding something.
        let shut = MemoryVault(forged)
        shut.usable = false
        XCTAssertTrue(AgentTrust(vault: shut).remembered.isEmpty)
        // Unreadable: nobody.
        XCTAssertTrue(AgentTrust(vault: MemoryVault(Data("[{".utf8))).remembered.isEmpty)
    }

    /// The bench's stand-in for a signed launcher is a test run's only.
    func testASimulatedEntryIsATestRunsOnly() {
        let entry = RememberedAgent(client: "Claude Code", requirement: "cdhash H\"00\"", team: "TESTTEAM", identifier: "probe",
                                    signer: "a probe", path: "", added: Date(), used: Date(), simulated: true)
        var adhoc = Self.signed("cdhash H\"00\"")
        adhoc.unrememberable = "not signed"
        XCTAssertNil(AgentTrust.match(client: "Claude Code", launcher: adhoc, passed: ["cdhash H\"00\""], among: [entry], testing: false))
        XCTAssertNotNil(AgentTrust.match(client: "Claude Code", launcher: adhoc, passed: ["cdhash H\"00\""], among: [entry], testing: true))
    }

    // MARK: - Stop, time, your tabs

    /// What an older Lun's Stop set to be asked again is forgotten at
    /// launch: asked once more, and remembered again on Allow. Stop now only
    /// disconnects, so nothing writes it any more.
    func testAnOlderStopsSuspensionIsForgottenAtLaunch() throws {
        let now = Date()
        var stopped = RememberedAgent(client: "Claude Code", requirement: Self.claude, team: "Q6L2SF6YDW",
                                      identifier: "com.anthropic.claude-code", signer: "Anthropic PBC", path: "",
                                      added: now, used: now)
        stopped.suspended = true
        let kept = RememberedAgent(client: "OpenCode", requirement: Self.opencode, team: "5NZ4Q7NXJ4",
                                   identifier: "opencode", signer: "Anomaly Innovations, Inc.", path: "",
                                   added: now, used: now)
        let vault = MemoryVault(try JSONEncoder().encode([stopped, kept]))
        let trust = AgentTrust(vault: vault, now: now)
        XCTAssertEqual(trust.remembered.map(\.client), ["OpenCode"])
        XCTAssertEqual(AgentTrust(vault: vault, now: now).remembered.map(\.client), ["OpenCode"], "for good")
        // Left out even when the keychain won't take the change.
        let refusing = MemoryVault(try JSONEncoder().encode([stopped]))
        refusing.refuses = true
        XCTAssertEqual(AgentTrust(vault: refusing, now: now).remembered, [])
    }

    /// Always Allow lasts until you forget it, however long it goes unused.
    func testAlwaysAllowNeverRunsOut() {
        let vault = MemoryVault()
        let granted = Date().addingTimeInterval(-86_400 * 900)
        AgentTrust(vault: vault, now: granted).remember(client: "Claude Code", launcher: Self.signed(), now: granted)
        let trust = AgentTrust(vault: vault)
        XCTAssertEqual(trust.remembered.first?.always, true)
        XCTAssertNotNil(AgentTrust.match(client: "Claude Code", launcher: Self.signed(), passed: [Self.claude],
                                         among: trust.remembered, testing: false))
    }

    /// One remembered by an Allow from before Always Allow.
    private static func before(_ granted: Date, devServers: Bool? = nil) -> RememberedAgent {
        RememberedAgent(client: "Claude Code", requirement: claude, team: "Q6L2SF6YDW", identifier: "com.anthropic.claude-code",
                        signer: "Anthropic PBC", path: "", added: granted, used: granted, devServers: devServers)
    }

    func testOneFromBeforeRunsOut() throws {
        let granted = Date().addingTimeInterval(-86_400 * 29)
        let vault = MemoryVault(try JSONEncoder().encode([Self.before(granted)]))
        let trust = AgentTrust(vault: vault, now: granted)
        let day: TimeInterval = 86_400
        func admitted(at now: Date) -> Bool {
            AgentTrust.match(client: "Claude Code", launcher: Self.signed(), passed: [Self.claude], among: trust.remembered,
                             testing: false, now: now) != nil
        }
        XCTAssertTrue(admitted(at: granted.addingTimeInterval(6 * day)))
        XCTAssertFalse(admitted(at: granted.addingTimeInterval(7 * day)), "7 days unused")
        // Used every few days: still 30 days at most from when it was granted.
        for days in stride(from: 5.0, through: 25.0, by: 5.0) { trust.used(trust.remembered[0], now: granted.addingTimeInterval(days * day)) }
        XCTAssertTrue(admitted(at: granted.addingTimeInterval(29 * day)))
        XCTAssertFalse(admitted(at: granted.addingTimeInterval(30 * day)), "30 days after it was granted")
        XCTAssertEqual(trust.remembered[0].expires, granted.addingTimeInterval(30 * day))
        // Read after it ran out: forgotten for good.
        XCTAssertTrue(AgentTrust(vault: vault, now: granted.addingTimeInterval(31 * day)).remembered.isEmpty)
        XCTAssertNil(vault.data)
    }

    func testWithYourDevServersItLastsWhileItIsUsed() throws {
        let granted = Date().addingTimeInterval(-86_400 * 60)
        let vault = MemoryVault(try JSONEncoder().encode([Self.before(granted, devServers: true)]))
        let trust = AgentTrust(vault: vault, now: granted)
        XCTAssertEqual(trust.remembered.first?.devServers, true)
        let day: TimeInterval = 86_400
        func admitted(at now: Date) -> RememberedAgent? {
            AgentTrust.match(client: "Claude Code", launcher: Self.signed(), passed: [Self.claude], among: trust.remembered,
                             testing: false, now: now)
        }
        XCTAssertNil(admitted(at: granted.addingTimeInterval(7 * day)), "still 7 days unused")
        trust.used(trust.remembered[0], now: granted.addingTimeInterval(6 * day))
        for days in stride(from: 12.0, through: 54.0, by: 6.0) { trust.used(trust.remembered[0], now: granted.addingTimeInterval(days * day)) }
        XCTAssertEqual(admitted(at: granted.addingTimeInterval(59 * day))?.devServers, true, "no 30-day end while it is used")
        XCTAssertNil(admitted(at: granted.addingTimeInterval(61 * day)))
        // The source lets it in with them as remembered.
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentTrustTests.swift",
                                                                                 with: "Sources/Search/AgentControl.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("session.consent.answer(allow: true, seesTabs: false, devServers: entry.devServers == true)"))
    }

    func testAnOldEntryReadsAsWithoutDevServers() throws {
        let old = #"[{"client":"Claude Code","requirement":"r","team":"T","identifier":"i","signer":"s","path":"","added":0,"used":0}]"#
        let entries = try JSONDecoder().decode([RememberedAgent].self, from: Data(old.utf8))
        XCTAssertNil(entries.first?.devServers)
        XCTAssertEqual(entries.first?.expires, Date(timeIntervalSinceReferenceDate: 7 * 86_400))
    }

    func testYourTabsAreNeverRemembered() throws {
        let data = try JSONEncoder().encode([RememberedAgent(client: "Claude Code", requirement: Self.claude, team: "Q6L2SF6YDW",
                                                             identifier: "com.anthropic.claude-code", signer: "Anthropic PBC",
                                                             path: "", added: Date(), used: Date())])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Tabs"), "nothing about your tabs is kept")
        // And AgentControl lets a remembered agent in without them, whatever.
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentTrustTests.swift",
                                                                                 with: "Sources/Search/AgentControl.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("session.consent.answer(allow: true, seesTabs: false, devServers: entry.devServers == true)"))
    }

    func testTheKeychainItemNamesItsGroup() throws {
        // This runner has no application identifier: no group, and so
        // nowhere to keep anyone.
        if KeychainVault.group == nil {
            XCTAssertFalse(KeychainVault(service: "com.lunbrowser.lun.agents.trusted.tests", account: "x").usable)
        }
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentTrustTests.swift",
                                                                                 with: "Sources/Search/AgentTrust.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("out[kSecAttrAccessGroup as String] = group"))
    }

    // MARK: - the re-review

    /// Remembered by Lun's requirement for Claude Code, never by the one
    /// the program declares for itself.
    func testRememberedByLunsOwnRequirement() throws {
        let trust = AgentTrust(vault: MemoryVault())
        XCTAssertTrue(trust.remember(client: "Claude Code", launcher: Self.signed("anchor apple generic")))
        XCTAssertEqual(trust.remembered.first?.requirement, Self.claude)
        // And the requirement itself is one Security parses.
        var made: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(Self.claude as CFString, [], &made), errSecSuccess)
    }

    /// OpenCode's Developer ID CLI is on the list too, by its own strict
    /// requirement: never by Claude Code's, and never when someone else
    /// signed a program of that name.
    func testOpenCodeIsRememberedByItsOwnRequirement() {
        var stranger = Self.signedOpenCode()
        stranger.team = "ABCDE12345"
        XCTAssertNotEqual(stranger.rememberedBy, Self.opencode, "OpenCode's identifier, signed by someone else")

        let launcher = Self.signedOpenCode("anchor apple generic")
        XCTAssertNil(launcher.unrememberable)
        XCTAssertEqual(launcher.who, "Anomaly Innovations, Inc.")
        XCTAssertEqual(launcher.rememberedBy, Self.opencode)
        var made: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(Self.opencode as CFString, [], &made), errSecSuccess)

        let trust = AgentTrust(vault: MemoryVault())
        XCTAssertTrue(trust.remember(client: "OpenCode", launcher: launcher))
        XCTAssertEqual(trust.remembered.first?.requirement, Self.opencode)
        XCTAssertNotNil(AgentTrust.match(client: "OpenCode", launcher: launcher, passed: [Self.opencode],
                                         among: trust.remembered, testing: false))
        XCTAssertNil(AgentTrust.match(client: "OpenCode", launcher: launcher, passed: [Self.claude],
                                      among: trust.remembered, testing: false))
        XCTAssertNil(AgentTrust.match(client: "Claude Code", launcher: launcher, passed: [Self.opencode],
                                      among: trust.remembered, testing: false))
    }

    /// Only Always Allow remembers; Stop only disconnects.
    func testOnlyAlwaysAllowRemembersAndStopOnlyDisconnects() throws {
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentTrustTests.swift",
                                                                                 with: "Sources/Search/AgentControl.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("if allow, always, session.notRemembered == nil, let launcher = session.launcher,"))
        XCTAssertFalse(source.contains("wantsAlways"))
        XCTAssertFalse(source.contains("AgentTrust.shared.suspend"))
        XCTAssertTrue(source.contains("browser.tabsAway || browser.layout.iconColumn ||"), "icons only: said as when folded")
    }

    /// The line at the window's foot names Stop's key as it is bound now,
    /// and none when it has none.
    func testTheAdmittedLineNamesStopsKeyAsBound() {
        XCTAssertEqual(AgentControl.admittedLine("Claude Code", stop: "⌃⌥⌘."),
                       "Claude Code is allowed. Stop it in File › Stop Agent (⌃⌥⌘.).")
        XCTAssertEqual(AgentControl.admittedLine("Claude Code", stop: nil), "Claude Code is allowed. Stop it in File › Stop Agent.")
    }

    /// Search's requirement for Claude Code passes the real `claude`, where
    /// one is installed (read only: nothing is run).
    func testTheRealClaudePassesIt() throws {
        let link = (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/claude")
        let path = (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) ?? link
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "no claude here")
        var code: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code), errSecSuccess)
        var made: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(Self.claude as CFString, [], &made), errSecSuccess)
        XCTAssertEqual(SecStaticCodeCheckValidity(try XCTUnwrap(code), [], made), errSecSuccess)
    }
}
