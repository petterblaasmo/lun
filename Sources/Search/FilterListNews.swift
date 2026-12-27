import Foundation

// A newer EasyList and EasyPrivacy than the ones that came with Lun.
//
// Ads move to new addresses every day, and Lun doesn't come out every day.
// So while Shield is on, easylist.to is asked once a week for each of the two
// files, "newer than the one I have?", and most of that is a yes or a no: a
// file is a megabyte on its way, and only when there is a new one. It is asked
// for the way anybody's browser would ask, with nothing about the person: no
// cookie, no account, not which Lun or which Mac. Off with Shield, and never on
// a connection the person has said to go easy on (Low Data Mode, a phone's).
//
// The file is kept as it came, beside the compiled lists, and read as the ones
// in the app are (FilterLists.swift), when the Mac has a quiet moment; the
// lists at work stay until then. All a list can say is what is stopped, what is
// let through and what is hidden: the converter writes nothing else, whatever
// is in the file. One that isn't what it should be is thrown away, and a new
// Lun with newer lists of its own goes before what was fetched.
@MainActor
final class FilterListNews {
    nonisolated static let week: TimeInterval = 7 * 24 * 3600
    /// After an answer that wasn't one: a server in trouble, or no connection.
    nonisolated static let again: TimeInterval = 24 * 3600
    /// The first look, after the launch's own work. A test doesn't wait for it.
    static var first: TimeInterval = 60

    /// Where the lists are published. A test run asks nobody, unless it has a
    /// stand-in (`test.filterLists` in the test settings).
    static var place: URL? {
        guard Store.testing else { return URL(string: "https://easylist.to/easylist/") }
        return Store.settings.string(forKey: "test.filterLists").flatMap(URL.init(string:))
    }

    struct Kept: Codable, Equatable {
        /// When to ask next. Nil until it was asked once.
        var next: Date?
        /// What the server calls the file that was fetched, by name: sent back
        /// to it, and answered with nothing where that is still the newest.
        var tags: [String: String] = [:]
    }

    private let bundled: [URL]
    private let folder: URL
    private var note: URL { folder.appendingPathComponent("news.json") }
    private(set) var kept: Kept
    private(set) var asking = false
    private var watch: Timer?
    /// When it looks next. Nil with Shield off.
    var looks: Date? { watch?.fireDate }
    /// Told the files to go by from now on, when one of them is new.
    var fresh: (([URL]) -> Void)?

    init(bundled: [URL], folder: URL) {
        self.bundled = bundled
        self.folder = folder
        kept = (try? Data(contentsOf: folder.appendingPathComponent("news.json"))).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
    }

    /// Each list, the one that came with Lun or a newer one that was fetched.
    var files: [URL] {
        bundled.map { own in
            let fetched = folder.appendingPathComponent(own.lastPathComponent)
            guard let new = FilterLists.version(of: fetched), let old = FilterLists.version(of: own) else { return own }
            return new > old ? fetched : own
        }
    }

    /// Back to the lists that came with Lun. False where they are at work.
    func forget() -> Bool {
        guard files != bundled else { return false }
        for own in bundled { try? FileManager.default.removeItem(at: folder.appendingPathComponent(own.lastPathComponent)) }
        kept.tags = [:]
        save()
        return true
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(kept).write(to: note, options: .atomic)
    }

    // MARK: - When

    /// A week after it was last asked, or, in a Lun that never has, a week
    /// after its lists were made. A date further off than that is a clock that
    /// was wrong once.
    nonisolated static func isDue(next: Date?, oldest: String?, now: Date) -> Bool {
        guard let next = next ?? oldest.flatMap(made)?.addingTimeInterval(week) else { return true }
        return now >= next || next > now.addingTimeInterval(week)
    }

    /// When a version was made: 202612271202, in UTC.
    nonisolated static func made(_ version: String) -> Date? {
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = TimeZone(identifier: "UTC")
        reader.dateFormat = "yyyyMMddHHmm"
        return reader.date(from: version)
    }

    /// With Shield on, looked at a minute after the launch and every hour: a
    /// week is counted in days of use, not in hours open.
    func want(_ on: Bool) {
        guard on, Self.place != nil else {
            watch?.invalidate()
            watch = nil
            return
        }
        guard watch == nil else { return }
        let timer = Timer(fire: Date().addingTimeInterval(Self.first), interval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Self.isDue(next: self.kept.next, oldest: self.files.compactMap(FilterLists.version).min(), now: Date()) else { return }
                Task { await self.ask() }
            }
        }
        // macOS takes all it is given when nothing else is going on.
        timer.tolerance = Self.first / 2
        RunLoop.main.add(timer, forMode: .default)
        watch = timer
    }

    // MARK: - Asking

    enum Refused: Error { case answer(Int), notTheList }

    /// Both lists asked for, one after the other. A list that can't be had
    /// takes nothing from the other, and is asked for again tomorrow.
    func ask() async {
        guard let place = Self.place, !asking else { return }
        asking = true
        defer { asking = false }
        var changed = false, missed = false
        for (own, current) in zip(bundled, files) {
            do {
                if try await get(own.lastPathComponent, from: place, than: current) { changed = true }
            } catch {
                missed = true
                NSLog("Filter lists: %@ wasn't fetched: %@", own.lastPathComponent, "\(error)")
            }
        }
        kept.next = Date().addingTimeInterval(missed ? Self.again : Self.week)
        save()
        if changed { fresh?(files) }
    }

    /// Whether there was a newer one, which is then in the folder.
    private func get(_ name: String, from place: URL, than current: URL) async throws -> Bool {
        let own = folder.appendingPathComponent(name)
        var request = URLRequest(url: place.appendingPathComponent(name), cachePolicy: .reloadIgnoringLocalCacheData)
        if current == own, let tag = kept.tags[name] { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (file, response) = try await Self.session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 304 { return false }
        guard status == 200 else { throw Refused.answer(status) }
        let newer = try await Task.detached(priority: .utility) { try Self.isNewer(file, than: current) }.value
        guard newer else { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: own.path) {
            _ = try FileManager.default.replaceItemAt(own, withItemAt: file)
        } else {
            try FileManager.default.moveItem(at: file, to: own)
        }
        kept.tags[name] = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
        return true
    }

    /// Whether what came is the same list in a later version. Throws where it
    /// isn't the list: a page about an outage, another file, half of one.
    nonisolated static func isNewer(_ file: URL, than current: URL) throws -> Bool {
        guard let new = FilterLists.head(of: file), let old = FilterLists.head(of: current), new.title == old.title,
              new.version.count == old.version.count, new.version.allSatisfy(\.isASCIIDigit),
              new.size >= old.size / 2, new.size <= max(old.size, 1 << 20) * 8,
              (try? String(contentsOf: file, encoding: .utf8)) != nil else { throw Refused.notTheList }
        return new.version > old.version
    }

    private static var session: URLSession {
        ProxyNetwork.kept("filter lists") {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 300
            configuration.allowsExpensiveNetworkAccess = false
            configuration.allowsConstrainedNetworkAccess = false
            // In place of what macOS would write: Lun's version, the Mac's,
            // and the person's languages.
            configuration.httpAdditionalHeaders = ["User-Agent": "Lun", "Accept-Language": "en"]
            ProxyNetwork.stamp(configuration)
            return URLSession(configuration: configuration, delegate: Stay(), delegateQueue: nil)
        }
    }

    /// Nowhere but where it was asked: a redirect is an answer like any other,
    /// and not the list.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
