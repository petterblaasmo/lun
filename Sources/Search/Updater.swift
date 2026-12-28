import AppKit
import Combine
import CryptoKit
import Security

// Knowing when there is a newer one, and having it ready.
//
// No framework, no background daemon: one small JSON file next to the
// download, read at launch, when you come back to Lun or the Mac wakes,
// every quarter of an hour while it is open, and whenever asked — never
// twice within five minutes but by hand. If it names a build newer
// than this one, the ZIP it points at is fetched quietly, checked, and put
// where this bundle is — so the next time the app opens, it is the new one.
// Chrome's way, without Chrome's machinery. Nothing relaunches on its own; a
// page you are reading is not interrupted by a browser that wants to be
// newer.
//
// What the updater leaves alone, on purpose: everything in
// ~/Library/Application Support/Lun, the defaults under
// com.lunbrowser.lun, and the keychain. The session, the pins, the
// history, the passwords — none of it is read, moved or rewritten here. Only
// the bundle changes hands, and it keeps its bundle id and its signing
// identity, so the keychain items the old build made open for the new one.
// The updater deletes only what it made: its own scratch folder and the
// `.old` bundle it set aside.
//
// build.sh writes the file (build/appcast.json) at the same time as the DMG
// and the ZIP; release.sh puts them in a release on GitHub, where `feed` points.
//
// The beta: with the hidden default `update.beta` on (no row in Settings, no
// menu item; docs/RELEASES.md says how to join), the newest pre-release's own
// feed is read too, and the newer of the two builds is taken. Without it
// nothing more is asked of anyone. Builds are told apart by their number, so
// a beta gives way to the next beta and then to the release, and turned off
// again on a beta, the next release that is newer takes over.

@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    /// Where the file lives: with the newest release on GitHub, whose
    /// "latest" address always names it (release.sh puts it there, signed).
    /// The ZIP and the disk image it points at are that release's own files,
    /// on the same host, as `link` asks.
    /// One feed for each kind of Mac, side by side in the release (see
    /// `feedName`): a build only ever reads its own.
    /// SEARCH_FEED points a test run at a feed of its own, and is the only
    /// way plain http is accepted. Only a test run: the browser people use
    /// ignores it. A test run with none set has no feed: it asks nobody.
    nonisolated static let feed: URL? = {
        if overridden, let set = ProcessInfo.processInfo.environment["SEARCH_FEED"], let url = URL(string: set) {
            return url
        }
        guard !Store.testing else { return nil }
        return address(for: chip)
    }()

    /// The chip this build is for, as build.sh names it (SEARCH_ARCH) and
    /// writes it in the feed. Not the Mac's: an Intel build translated on
    /// Apple silicon is still the Intel build, and updates as one.
    nonisolated static let chip: String = {
        #if arch(x86_64)
        return "x86_64"
        #else
        return "arm64"
        #endif
    }()

    /// The same, as a bundle's executable says it.
    nonisolated static let architecture = chip == "x86_64" ? NSBundleExecutableArchitectureX86_64 : NSBundleExecutableArchitectureARM64

    /// The feed's name among a release's files. A release on GitHub has no
    /// folders, so the Intel build's files have names of their own beside
    /// the Apple silicon ones (build.sh), which keep the names every build
    /// up to 0.1.3 reads. A beta's files have names of their own as well, so
    /// none of them can stand in for a release's.
    nonisolated static func feedName(for chip: String, beta: Bool = false) -> String {
        "appcast" + (beta ? "-beta" : "") + (chip == "x86_64" ? "-intel" : "") + ".json"
    }

    nonisolated static func address(for chip: String) -> URL? {
        URL(string: "https://github.com/\(repository)/releases/latest/download/\(feedName(for: chip))")
    }

    /// The repository whose releases are Lun's.
    nonisolated static let repository = "petterblaasmo/lun"

    /// Whether this Lun takes betas too. Off, with no row in Settings:
    /// `defaults write com.lunbrowser.lun update.beta -bool true`.
    nonisolated static let betaKey = "update.beta"

    /// GitHub's list of the newest releases, for whoever takes betas, and nil
    /// for everybody else. A pre-release has no address that stays put, as
    /// the newest release has; the list has each one the moment it is
    /// published, a draft never, and there is nothing to do after. GitHub
    /// answers 60 of these an hour without an account; a look every five
    /// minutes at most (`fresh`) is 12. A test run's is beside its own feed.
    nonisolated static func betas(_ store: UserDefaults = Store.settings, feed: URL? = feed) -> URL? {
        guard let feed, store.bool(forKey: betaKey) else { return nil }
        if overridden { return feed.deletingLastPathComponent().appendingPathComponent("releases.json") }
        return URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=10")
    }

    /// The signed beta feed of the pre-release published last, as `list` has
    /// it. The first ten are enough: a beta older than that many releases is
    /// older than the newest of them.
    nonisolated static func betaFeed(in list: Data, for chip: String = chip) -> String? {
        let name = feedName(for: chip, beta: true) + ".zip"
        let releases = (try? JSONSerialization.jsonObject(with: list)) as? [[String: Any]] ?? []
        return releases.compactMap { release -> (published: String, address: String)? in
            guard release["prerelease"] as? Bool == true, release["draft"] as? Bool != true,
                  let published = release["published_at"] as? String,
                  let file = (release["assets"] as? [[String: Any]])?.first(where: { $0["name"] as? String == name }),
                  let address = file["browser_download_url"] as? String
            else { return nil }
            return (published, address)
        }.max { $0.published < $1.published }?.address
    }

    nonisolated static var available: Bool { feed != nil }

    nonisolated static var overridden: Bool {
        Store.testing && ProcessInfo.processInfo.environment["SEARCH_FEED"] != nil
    }

    struct Release: Equatable {
        let version: String
        let build: Int
        /// The ZIP, for the updater.
        let archive: URL
        /// The disk image, for people.
        let dmg: URL
        /// Hex of the ZIP, when the feed gives one.
        let sha256: String?
        /// Hex of the disk image, for the one Search fetches itself.
        var dmgSha256: String? = nil
        let notes: String?
        let minimumSystemVersion: String?

        /// A release that wants a newer macOS than this one is not newer for
        /// this Mac, and is not offered.
        var runsHere: Bool {
            guard let need = minimumSystemVersion else { return true }
            let parts = need.split(separator: ".").map { Int($0) ?? 0 }
            let least = OperatingSystemVersion(
                majorVersion: parts.count > 0 ? parts[0] : 0,
                minorVersion: parts.count > 1 ? parts[1] : 0,
                patchVersion: parts.count > 2 ? parts[2] : 0
            )
            return ProcessInfo.processInfo.isOperatingSystemAtLeast(least)
        }
    }

    /// How far along the newer build is, when there is one.
    enum Stage: Equatable {
        /// None known, or this is the latest.
        case none
        /// The ZIP is on its way, or being looked over.
        case fetching(Release)
        /// Swapped in; it runs at the next launch.
        case ready(Release)
        /// Couldn't be swapped in from here, so the disk image is offered
        /// instead — the same as the first time.
        case offered(Release)
        /// Found, and waiting to be asked for: installing on its own is
        /// switched off in Settings; Install Update is in the Lun menu.
        case waiting(Release)
    }

    @Published private(set) var stage: Stage = .none
    /// True while the file is being fetched.
    @Published private(set) var checking = false
    /// When the file was last read, for the line in Settings.
    @Published private(set) var lastChecked: Date?

    /// What this app is: the version people read, and the build that
    /// decides whether another is newer.
    nonisolated static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    nonisolated static var build: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    private var lastKey: String { "update.checked" }
    /// The build whose bubble was answered (UpdateBubble): it comes once a
    /// build, and the quiet card in the column stays after it.
    nonisolated static let poppedKey = "update.popup.answered"
    @Published private(set) var poppedBuild = Store.settings.integer(forKey: Updater.poppedKey)

    func answerPopup(_ build: Int) {
        poppedBuild = build
        Store.settings.set(build, forKey: Updater.poppedKey)
    }
    nonisolated static let installKey = "update.install"
    /// Settings › About › Install updates on its own. On unless switched off.
    private var installsOnItsOwn: Bool { Store.settings.object(forKey: Updater.installKey) as? Bool ?? true }
    /// Where a line goes when there is one to say, handed over at launch.
    private var say: ((String) -> Void)?

    private init() {
        // The bundle a swap set aside goes once this process is done with
        // it — see Swap.sweep for why not sooner.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in Swap.sweep() }
    }

    /// A look at the feed holds this long: a chance to look within it is
    /// let go. A new version is wanted the moment it is out, and a look is
    /// one small signed file.
    nonisolated static let fresh: TimeInterval = 5 * 60
    /// How often a Lun left open looks on its own.
    nonisolated static let beat: TimeInterval = 15 * 60
    /// `beat` in words. Settings says it, and the README's row for a newer
    /// Lun is held to it (UpdatePaceTests).
    nonisolated static var pace: String { "every \(Int(beat / 60)) minutes" }
    /// After the Mac wakes, a moment for the network to come back first.
    nonisolated static let afterWake: TimeInterval = 10

    /// At launch, then when you come back to Lun, when the Mac wakes and
    /// every quarter of an hour, quietly. A test run, pointed at its own
    /// feed, checks every time.
    func checkIfDue(then say: @escaping (String) -> Void) {
        self.say = say
        guard Updater.available else { return }
        Swap.sweep()
        // Again for as long as the app is up — a browser that is left open
        // for a week would otherwise never look.
        if clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: Updater.beat, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkIfDue() }
            }
            clock?.tolerance = 60
            // The moments someone looks for a new version: coming back to
            // Lun, and the Mac waking, which a timer sleeps through.
            watchers.append(NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkIfDue() }
            })
            watchers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + Updater.afterWake) {
                    MainActor.assumeIsolated { self?.checkIfDue() }
                }
            })
        }
        // At every launch, whenever the last look was.
        check { _ in }
    }

    private var clock: Timer?
    private var watchers: [NSObjectProtocol] = []

    /// Unless the last look was a moment ago: one small signed file.
    private func checkIfDue() {
        let last = Store.settings.object(forKey: lastKey) as? Date
        guard Updater.overridden || Updater.due(last: last, now: Date()) else { return }
        check { _ in }
    }

    /// Whether a look last made at `last` is old enough to make again. A
    /// clock set back counts it as old.
    nonisolated static func due(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= fresh || now < last
    }

    /// Search › Check for Updates…: the result is said in the line at the
    /// foot of the window, and an available update is offered in the menu.
    func checkByHand() {
        switch stage {
        case .ready(let next):
            say?("Lun \(next.version) is ready — relaunch to use it")
            return
        case .fetching(let next):
            say?("Lun \(next.version) is downloading…")
            return
        default: break
        }
        guard !checking else { return }
        say?("Checking for updates…")
        check { [weak self] found in
            guard let self else { return }
            if found == nil { self.say?("Lun is up to date"); return }
            // The waiting branch or `take` announces the next state afterward.
        }
    }

    /// Now, because somebody asked. `done` gets the newer build the feed
    /// names, or nil when this is the latest; what becomes of it after that
    /// is said through the line handed to `checkIfDue`.
    func check(then done: @escaping (Release?) -> Void) {
        guard Updater.available else { done(nil); return }
        guard !checking else { return }
        checking = true
        Task { [weak self] in
            let found = await Updater.fetch()
            guard let self else { return }
            checking = false
            lastChecked = Date()
            Store.settings.set(Date(), forKey: lastKey)
            guard let found, found.build > Updater.build, found.runsHere else {
                stage = Updater.nothingNewer(after: stage)
                done(nil)
                return
            }
            done(found)
            guard !installsOnItsOwn else { take(found); return }
            switch stage {
            case .fetching, .ready: break
            case .waiting(let known) where known == found: break
            case .none, .offered, .waiting:
                stage = .waiting(found)
                say?("Lun \(found.version) is out — choose Install Update in the Lun menu")
            }
        }
    }

    /// What a check that found nothing newer, or couldn't read the feed,
    /// leaves.
    nonisolated static func nothingNewer(after stage: Stage) -> Stage {
        switch stage {
        // A build already swapped in stays ready whatever the feed says
        // now, and one on its way is left to land: forgotten here, `landed`
        // would drop it, and the next check would swap again under the
        // bundle this process is running from (see `take`).
        case .fetching, .ready: return stage
        case .none, .offered, .waiting: return .none
        }
    }

    /// The disk image, when the bundle can't be swapped where it is: fetched
    /// by Search itself, never through a web page, and opened only if its
    /// hash is the signed feed's and its signature is Office Commun's.
    @Published private(set) var fetchingDisk = false
    /// What a test run decided about a disk image, for the bench.
    static var diskVerdict = ""

    func openDisk() {
        guard case .offered(let release) = stage, !fetchingDisk else { return }
        fetchingDisk = true
        say?("Downloading Lun \(release.version)…")
        Task.detached(priority: .utility) {
            let result: Result<URL, Error>
            do { result = .success(try await Swap.disk(release)) } catch { result = .failure(error) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                fetchingDisk = false
                switch result {
                case .success(let dmg):
                    if Store.testing { Updater.diskVerdict = "verified" } else { NSWorkspace.shared.open(dmg) }
                case .failure(let error):
                    Updater.diskVerdict = "refused: \(error)"
                    say?("That download didn't check out — try again later")
                }
            }
        }
    }

    /// Install, because somebody pressed it: the same fetch, checks and swap
    /// as on its own.
    func install() {
        guard case .waiting(let release) = stage else { return }
        take(release)
    }

    /// Fetch it, check it, swap it in — unless one is already on its way,
    /// or one is already in place. A second swap in the same run would pull
    /// the bundle this process is running from out from under it, so the
    /// next launch takes the next one.
    private func take(_ release: Release) {
        switch stage {
        case .fetching, .ready: return
        case .none, .offered, .waiting: break
        }
        stage = .fetching(release)
        say?("Lun \(release.version) is downloading…")
        Task.detached(priority: .utility) {
            let worked: Bool
            do {
                try await Swap.install(release)
                worked = true
            } catch {
                worked = false
            }
            await MainActor.run { [weak self] in self?.landed(release, worked: worked) }
        }
    }

    private func landed(_ release: Release, worked: Bool) {
        guard case .fetching(let fetching) = stage, fetching == release else { return }
        stage = worked ? .ready(release) : .offered(release)
        say?(worked
            ? "Lun \(release.version) is ready — it's there the next time you open it"
            : "Lun \(release.version) is out — choose Download Update in the Lun menu")
    }

    /// A test run's stage, set as told (the bench's `update stage`, and the
    /// notice's tests): never in the browser people use.
    func setStageForTest(_ stage: Stage) {
        guard Store.testing else { return }
        self.stage = stage
    }

    /// Quit, and come back as the new one (Relaunch). Quitting goes through
    /// NSApp so everything that is written on the way out is written, the
    /// same as ⌘Q. Asked about first when something would go with it, a
    /// download or private tabs (RestartQuestion.swift); the shell that opens
    /// Lun again is started only once the answer is yes.
    func relaunch() {
        guard !askingToRestart else { return }
        let loss = RestartLoss.now
        guard !loss.isNone else { return restarts() }
        askingToRestart = true
        let question = loss.question()
        let yes = question.run()
        askingToRestart = false
        // Asked again while waiting: this answer is the one that counts.
        whenDone = nil
        guard yes else { return }
        guard loss.download, !question.tookOther else { return restarts() }
        // In while the question was up. Return said to wait, though, not to
        // let go of what isn't saved: that is asked about by itself.
        guard Links.downloading() else { return loss.unsaved == nil ? restarts() : relaunch() }
        say?("Lun restarts when the download is done")
        whenDone = RestartWhenDone(Shared.fetches, told: loss) { [weak self] restarts in
            self?.whenDone = nil
            if restarts { self?.restarts() } else { self?.say?("Lun didn't restart: choose Restart again when you're ready") }
        }
    }

    private var askingToRestart = false
    private(set) var whenDone: RestartWhenDone?

    /// The restart itself: in a variable, for a test to see it come.
    var restarts: @MainActor () -> Void = {
        let bundle = Bundle.main.bundleIdentifier
        let alone = bundle.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).count < 2 } ?? true
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = Relaunch.arguments(
            pid: ProcessInfo.processInfo.processIdentifier, bundleIdentifier: bundle, alone: alone,
            open: Relaunch.open(bundle: Bundle.main.bundleURL.path, environment: ProcessInfo.processInfo.environment,
                                root: Store.userDataDirectory?.path, alone: alone, background: !NSApp.isActive))
        try? waiter.run()
        NSApp.terminate(nil)
    }

    /// What a feed says: the release, and the developer tools packages that
    /// came with it.
    struct Answer {
        let release: Release
        let devtools: Any?
    }

    private static func fetch() async -> Release? {
        guard let feed, let found = await look(at: feed, betas: betas()) else { return nil }
        // Developer tools packages for this Mac, when the feed lists any (see
        // DevToolsPackages): the list in Settings follows it.
        // https on the feed's host, as the update's own links; plain http
        // only for a test run handed SEARCH_FEED, as the feed itself.
        DevToolsPackages.shared.offered = DevToolsPackages.offers(from: found.devtools) { link($0, beside: feed) }
        return found.release
    }

    /// The newest build the feeds name: the release's and, given `betas`, the
    /// newest beta's. Both are asked at once and each answers for itself, so
    /// a list GitHub won't give, or a beta's feed that isn't signed as one,
    /// leaves the release's as it was. `open` is a test's to replace: only a
    /// release has a feed signed for real.
    static func look(
        at feed: URL, betas: URL?, open: @escaping @Sendable (Data, _ beta: Bool) -> Data? = { opened($0, beta: $1) }
    ) async -> Answer? {
        // The feed as it was signed: appcast.json.zip, next to the
        // plain one older builds read, holding the same file with its code
        // signature (build.sh). Only what comes out of it, checked, is read:
        // a feed a server or a hijacked answer made up is no feed at all.
        @Sendable func read(_ address: URL?, beta: Bool) async -> Answer? {
            guard let address, let packed = await get(address, limit: 1 << 20),
                  let data = await Task.detached(priority: .utility, operation: { open(packed, beta) }).value
            else { return nil }
            return answer(data, beside: feed)
        }
        async let release = read(feed.appendingPathExtension("zip"), beta: false)
        guard let betas else { return await release }
        let list = await get(betas, limit: 4 << 20)
        let beta = await read(link(list.flatMap { betaFeed(in: $0) }, beside: feed), beta: true)
        return newer(await release, beta)
    }

    /// The one with the newer build, of those that run on this Mac: a beta
    /// that wants a newer macOS doesn't hide the release that doesn't.
    nonisolated static func newer(_ one: Answer?, _ other: Answer?) -> Answer? {
        guard let one, let other else { return one ?? other }
        guard one.release.runsHere == other.release.runsHere else { return one.release.runsHere ? one : other }
        return other.release.build > one.release.build ? other : one
    }

    /// A feed's file, read.
    nonisolated static func answer(_ data: Data, beside feed: URL) -> Answer? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], meant(json),
              let version = json["version"] as? String,
              let build = (json["build"] as? Int) ?? Int(json["build"] as? String ?? ""),
              let archive = link(json["url"], beside: feed),
              let dmg = link(json["dmg"], beside: feed)
        else { return nil }
        let sha = (json["sha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dmgSha = (json["dmgSha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let notes = (json["notes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var release = Release(
            version: version,
            build: build,
            archive: archive,
            dmg: dmg,
            sha256: sha.flatMap { $0.isEmpty ? nil : $0 },
            notes: notes.flatMap { $0.isEmpty ? nil : $0 },
            minimumSystemVersion: json["minimumSystemVersion"] as? String
        )
        release.dmgSha256 = dmgSha.flatMap { $0.isEmpty ? nil : $0 }
        return Answer(release: release, devtools: json["devtools"])
    }

    private static func get(_ url: URL, limit: Int) async -> Data? {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12
        guard let (data, response) = try? await ProxyNetwork.session.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              data.count <= limit
        else { return nil }
        return data
    }

    /// The team that signs Search's releases, and with them its feed.
    nonisolated static let team = "VQL4SPXAL3"
    /// What the feed is signed as: each chip's under an identifier of its
    /// own, so the other's feed, handed over whole and validly signed, fails
    /// the same check a forged one does. That holds for the builds that came
    /// before there were two as well. A beta's has its own for the same
    /// reason: neither it nor the release's passes for the other.
    nonisolated static func feedIdentifier(for chip: String, beta: Bool = false) -> String {
        "com.lunbrowser.lun.appcast" + (beta ? ".beta" : "") + (chip == "x86_64" ? ".intel" : "")
    }

    /// Whether a feed is for this build's chip, where it says ("arch", from
    /// build.sh). One that doesn't say is taken on its name and signature.
    nonisolated static func meant(_ json: [String: Any], for chip: String = chip) -> Bool {
        guard let arch = json["arch"] as? String else { return true }
        return arch == chip
    }

    /// The feed inside `packed`, if it is Office Commun's: this chip's file with
    /// a code signature (codesign keeps it in the file's extended attributes,
    /// and ditto carries those in the ZIP) that holds up and meets the
    /// Developer ID requirement for the team and the feed's own identifier.
    /// No new key to keep: the one that signs the app signs its feed.
    /// `signed` is what the signature has to meet, by identifier; a test has
    /// no Developer ID to sign with, so it hands in a requirement without one.
    nonisolated static func opened(
        _ packed: Data, for chip: String = chip, beta: Bool = false,
        signed: (String) -> SecRequirement? = { developerID(team: team, identifier: $0) }
    ) -> Data? {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("search-feed-\(UUID().uuidString)", isDirectory: true)
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        defer { try? files.removeItem(at: folder) }
        let zip = folder.appendingPathComponent("appcast.json.zip")
        let out = folder.appendingPathComponent("out", isDirectory: true)
        guard (try? packed.write(to: zip)) != nil, (try? Swap.unzip(zip, into: out)) != nil else { return nil }
        let file = out.appendingPathComponent(feedName(for: chip, beta: beta))
        // The file itself, not a link to one somewhere else.
        guard let kind = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              kind.isRegularFile == true, kind.isSymbolicLink != true,
              let data = try? Data(contentsOf: file), data.count <= 1 << 20
        else { return nil }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              let requirement = signed(feedIdentifier(for: chip, beta: beta)),
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { return nil }
        return data
    }

    /// An address from the feed: https, unless the feed itself was pointed
    /// at a test server, and on the feed's own host. The ZIP is checked
    /// again by hash and signature before it is ever run, but the DMG is
    /// only ever offered, under the app's own "is out" line - so a feed
    /// that a compromised host or a hijacked DNS answer could redirect must
    /// not be able to point that line at some other address.
    nonisolated static func link(_ value: Any?, beside feed: URL) -> URL? {
        guard let url = (value as? String).flatMap(URL.init(string:)) else { return nil }
        guard url.scheme == "https" || (overridden && url.scheme == "http") else { return nil }
        guard url.host == feed.host else { return nil }
        return url
    }
}

/// The part that touches the disk, off the main thread. Every step checks
/// before anything changes, and the only two things ever removed are the
/// scratch folder it made and the `.old` bundle it set aside.
private enum Swap {
    enum Refused: Error {
        case unsignedHere, readOnly, download, hash, archive, plist, wrongApp, wrongChip, notNewer, unsigned, wrongTeam, move
    }

    /// Where the bundle lives, and so where the new one goes.
    static var target: URL { Bundle.main.bundleURL }

    /// The bundle set aside during a swap: a sibling, so the move is a rename
    /// on the same volume and not a copy.
    static var aside: URL {
        target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + ".old")
    }

    static func install(_ release: Updater.Release) async throws {
        let files = FileManager.default
        // No Team ID on this build means it was signed ad hoc — a development
        // build. Nothing is ever swapped in under an app that could not be
        // told apart from anything else.
        guard let team = teamID(of: target) else { throw Refused.unsignedHere }
        // The folder the app is in has to take a rename, or nothing here can
        // be done: /Applications owned by another account, a disk image.
        guard files.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            throw Refused.readOnly
        }

        // A scratch folder on the same volume as the app, so the last move is
        // a rename too. Cleared whatever happens.
        let scratch = (try? files.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true
        )) ?? files.temporaryDirectory.appendingPathComponent("search-update-\(release.build)", isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }

        let zip = scratch.appendingPathComponent("Search.zip")
        try await download(release.archive, to: zip)
        // A feed with no checksum is refused as a wrong one would be: build.sh
        // always writes it, so one missing is a feed that isn't ours.
        guard let expected = release.sha256, try digest(of: zip) == expected else { throw Refused.hash }
        let unpacked = scratch.appendingPathComponent("unpacked", isDirectory: true)
        try extract(zip, into: unpacked)
        guard let fresh = try files.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" })
        else { throw Refused.archive }
        try verify(fresh, team: team)
        try swap(fresh)
    }

    static func download(_ url: URL, to file: URL) async throws {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        let (got, response) = try await ProxyNetwork.session.download(for: request)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
            throw Refused.download
        }
        // The session's copy lasts only until this returns.
        try FileManager.default.moveItem(at: got, to: file)
    }

    static func digest(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            sha.update(data: chunk)
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// ditto, the way Archive Utility does it: permissions kept. Quarantine
    /// never comes into it — the app declares no LSFileQuarantineEnabled, so
    /// nothing it downloads carries the flag, and there is none to strip.
    /// Keep it that way: the checking is done here, in verify, not by
    /// Gatekeeper at the next launch.
    static func unzip(_ zip: URL, into folder: URL) throws { try extract(zip, into: folder) }

    private static func extract(_ zip: URL, into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, folder.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw Refused.archive }
    }

    /// A bundle is not trusted because it arrived. It is trusted because it
    /// is this app, newer, with a signature that holds up under the strict
    /// check for every architecture and meets Developer ID's requirement:
    /// a certificate chain that ends at Apple's root, through Apple's
    /// Developer ID authority, issued to the same team as the one running.
    /// A Team ID read from the signature alone is only what the certificate
    /// says, and anyone can make a certificate that says it.
    private static func verify(_ bundle: URL, team: String) throws {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw Refused.plist }
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
            throw Refused.wrongApp
        }
        // For this chip, whatever the feed said: the other's app is as well
        // signed as this one, and on an Intel Mac it would not open at all.
        guard Bundle(url: bundle)?.executableArchitectures?.contains(NSNumber(value: Updater.architecture)) == true else {
            throw Refused.wrongChip
        }
        guard Int(info["CFBundleVersion"] as? String ?? "") ?? 0 > Updater.build else {
            throw Refused.notNewer
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else {
            throw Refused.unsigned
        }
        guard let identifier = Bundle.main.bundleIdentifier, let requirement = developerID(team: team, identifier: identifier)
        else { throw Refused.unsigned }
        let strict = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, strict, requirement) == errSecSuccess else { throw Refused.unsigned }
        guard teamID(of: bundle) == team else { throw Refused.wrongTeam }
    }

    /// The requirement every Developer ID app from this team meets, the one
    /// `codesign -d -r-` prints for a shipped Search: Apple's anchor, the
    /// Developer ID intermediate (…6.2.6) and a Developer ID Application
    /// leaf (…6.1.13), with this team in it, for this bundle id.
    /// The disk image, fetched, checked against the signed feed's hash and
    /// against Developer ID for the team. Its name is the build's own.
    static func disk(_ release: Updater.Release) async throws -> URL {
        guard let expected = release.dmgSha256 else { throw Refused.hash }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("search-disk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dmg = folder.appendingPathComponent("Lun \(release.version).dmg")
        try await download(release.dmg, to: dmg)
        guard try digest(of: dmg) == expected else { throw Refused.hash }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(dmg as CFURL, [], &code) == errSecSuccess, let code,
              let requirement = developerID(team: Updater.team, identifier: nil),
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
        else { throw Refused.unsigned }
        return dmg
    }

    static func developerID(team: String, identifier: String?) -> SecRequirement? {
        let text = "anchor apple generic" + (identifier.map { " and identifier \"\($0)\"" } ?? "")
            + " and certificate 1[field.1.2.840.113635.100.6.2.6]"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13]"
            + " and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// The team that signed a bundle, as the system reads it — nil for an
    /// ad-hoc signature, or none.
    private static func teamID(of bundle: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else {
            return nil
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
              let signing = info as? [String: Any]
        else { return nil }
        return signing[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Two renames, and the first one undone if the second fails. The app
    /// that is running keeps its files: the kernel follows the rename, so it
    /// goes on running from `.old` — and validating as itself, which is what
    /// its keychain items are checked against — until it quits.
    private static func swap(_ fresh: URL) throws {
        let files = FileManager.default
        sweep()
        guard !files.fileExists(atPath: aside.path) else { throw Refused.move }
        try files.moveItem(at: target, to: aside)
        do {
            try files.moveItem(at: fresh, to: target)
        } catch {
            try? files.moveItem(at: aside, to: target)
            throw Refused.move
        }
    }

    /// Removes the bundle a swap set aside, once nothing runs from it any
    /// more: at quit, and at the next launch in case the quit was not a
    /// clean one. Only ever a `.old` that is this app; nothing else is ever
    /// deleted here.
    static func sweep() {
        let plist = aside.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier
        else { return }
        try? FileManager.default.removeItem(at: aside)
    }
}

extension Updater {
    /// Developer ID for this team, and the identifier when given: the same
    /// requirement a release is checked against, for developer tools packages too.
    nonisolated static func developerID(team: String, identifier: String?) -> SecRequirement? {
        Swap.developerID(team: team, identifier: identifier)
    }
}
