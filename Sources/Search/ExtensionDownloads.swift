import Combine
import Foundation

// chrome.downloads, as an extension sees it: one download, under way or in
// the Downloads list, in Chrome's words, and the events that tell of it.
//
// An extension used to be given a file's place in the list as its id. New
// files go first there, so the id of a new one named the oldest, and with
// the list full it named nothing: an extension that waited for its file was
// told it had failed, though it was saved. Each download now has a number
// of its own (Loot.nextNumber), the same from its first moment until it
// leaves the list.

struct ExtensionDownload {
    enum State: String {
        case going = "in_progress"
        case interrupted
        case complete
    }

    let id: Int
    var state: State
    /// Its web address. Empty for a file from inside a page, and once the
    /// address has gone with the history (Keep.address).
    var url: String
    /// Where the file is, or is going: empty until that is settled.
    var file: String
    var started: Date
    var ended: Date?
    var paused = false
    var canResume = false
    var error: String?
    var received: Int64 = 0
    var total: Int64 = 0

    init(id: Int, state: State = .going, url: String = "", file: String = "", started: Date = Date(), ended: Date? = nil) {
        self.id = id
        self.state = state
        self.url = url
        self.file = file
        self.started = started
        self.ended = ended
    }

    /// A row of the Downloads panel: under way, paused or failed. One that
    /// failed while you are asked where to save it, or that is asked for
    /// again by itself, goes on.
    @MainActor init?(_ entry: FetchEntry) {
        guard let number = entry.number else { return nil }
        let failed = entry.state == .failed && !entry.goesOn && !entry.asking
        self.init(id: number, state: failed ? .interrupted : .going, url: entry.address ?? "",
                  file: entry.destination?.path ?? "", started: entry.started)
        paused = entry.state == .paused || entry.state == .pausing
        canResume = entry.canResume
        error = failed ? Self.interruption(entry.failure) : nil
        received = entry.completedBytes
        total = entry.totalBytes
    }

    init?(_ keep: Keep) {
        guard let number = keep.number else { return nil }
        self.init(id: number, state: .complete, url: keep.address ?? "", file: keep.path, started: keep.date, ended: keep.date)
    }

    /// Taken off the panel before it was done.
    var calledOff: ExtensionDownload {
        var off = self
        off.state = .interrupted
        off.error = "USER_CANCELED"
        off.paused = false
        off.canResume = false
        return off
    }

    /// Chrome's name for what stopped a download (InterruptReason). With no
    /// error it was stopped by you, and the server can't go on from there.
    @MainActor static func interruption(_ error: Error?) -> String {
        guard let error else { return "SERVER_NO_RANGE" }
        if FetchEntry.refusedByFolder(error) { return "FILE_ACCESS_DENIED" }
        if FetchEntry.failedWritingFile(error) { return "FILE_FAILED" }
        switch (error as? URLError)?.code {
        case .timedOut: return "NETWORK_TIMEOUT"
        case .networkConnectionLost, .notConnectedToInternet: return "NETWORK_DISCONNECTED"
        case .cannotFindHost, .cannotConnectToHost: return "NETWORK_SERVER_DOWN"
        default: return "NETWORK_FAILED"
        }
    }

    /// Chrome's DownloadItem.
    var described: [String: Any] {
        let found = file.isEmpty ? nil : try? FileManager.default.attributesOfItem(atPath: file)
        // Chrome says -1 for a size nobody knows.
        let size = state == .complete ? (found?[.size] as? NSNumber)?.int64Value ?? -1 : total > 0 ? total : -1
        var item: [String: Any] = [
            "id": id, "url": url, "finalUrl": url, "referrer": "", "filename": file, "incognito": false,
            "danger": "safe", "mime": "", "startTime": Self.stamp(started), "state": state.rawValue,
            "paused": paused, "canResume": canResume, "bytesReceived": state == .complete ? max(0, size) : received,
            "totalBytes": size, "fileSize": size, "exists": found != nil,
        ]
        if let ended { item["endTime"] = Self.stamp(ended) }
        if let error { item["error"] = error }
        return item
    }

    /// Chrome's DownloadDelta: what is no longer as it was, with what it was
    /// and is. Nil when an extension would see nothing new.
    func changes(since was: ExtensionDownload) -> [String: Any]? {
        var delta: [String: Any] = [:]
        func note(_ key: String, _ previous: Any?, _ current: Any?) {
            var change: [String: Any] = [:]
            if let previous { change["previous"] = previous }
            if let current { change["current"] = current }
            delta[key] = change
        }
        if state != was.state { note("state", was.state.rawValue, state.rawValue) }
        if file != was.file { note("filename", was.file, file) }
        if paused != was.paused { note("paused", was.paused, paused) }
        if canResume != was.canResume { note("canResume", was.canResume, canResume) }
        if error != was.error { note("error", was.error, error) }
        if ended != was.ended { note("endTime", was.ended.map(Self.stamp), ended.map(Self.stamp)) }
        guard !delta.isEmpty else { return nil }
        delta["id"] = id
        return delta
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// Those a DownloadQuery asks for, in the order given. The rest of
    /// Chrome's query (orderBy, the expressions, the times and sizes) isn't
    /// followed: everything else about it would come back, as it always has.
    static func matching(_ query: [String: Any], in downloads: [ExtensionDownload]) -> [ExtensionDownload] {
        let id = query["id"] as? Int, state = query["state"] as? String
        let url = query["url"] as? String, file = query["filename"] as? String
        let words = (query["query"] as? [String] ?? (query["query"] as? String).map { [$0] } ?? []).map { $0.lowercased() }
        let found = downloads.filter { download in
            if let id, download.id != id { return false }
            if let state, download.state.rawValue != state { return false }
            if let url, download.url != url { return false }
            if let file, download.file != file { return false }
            let text = (download.url + "\n" + download.file).lowercased()
            // A word with a dash before it is one to leave out.
            return words.allSatisfy { $0.count > 1 && $0.hasPrefix("-") ? !text.contains($0.dropFirst()) : text.contains($0) }
        }
        // None, as in Chrome, is no limit.
        guard let limit = query["limit"] as? Int, limit > 0 else { return found }
        return Array(found.prefix(limit))
    }

    /// A file in the Downloads list, by its number.
    @MainActor static func kept(_ id: Int) -> ExtensionDownload? {
        Shared.loot.kept.first { $0.number == id }.flatMap { ExtensionDownload($0) }
    }
}

@available(macOS 15.4, *)
@MainActor
extension ExtensionDownload {
    /// What downloads.search looks in, newest first: what is under way, then
    /// the Downloads list, which has always been shown whole to an extension
    /// with the permission, as in Chrome. A private tab's are in neither.
    static func all(for owner: Extensions) -> [ExtensionDownload] {
        going(for: owner).reversed() + Shared.loot.kept.compactMap { ExtensionDownload($0) }
    }

    /// The rows of the Downloads panel that this profile's windows asked for.
    static func going(for owner: Extensions) -> [ExtensionDownload] {
        Shared.fetches.entries
            .filter { !Extensions.separate || $0.profile == owner.profile }
            .compactMap { ExtensionDownload($0) }
    }
}

/// Tells each listening context when a download starts, changes and ends
/// (chrome.downloads.onCreated and onChanged). As with groups, what is there
/// is read once a change has been made and held against what was last told;
/// with nobody listening, nothing is watched.
@MainActor
final class DownloadWatch {
    private let read: () -> [ExtensionDownload]
    private let kept: (Int) -> ExtensionDownload?
    private let soon: (@escaping () -> Void) -> Void
    private let signals: (@escaping () -> Void) -> () -> Void
    private var ears: [ExtensionEar] = []
    private var last: [Int: ExtensionDownload] = [:]
    private var stopSignals: (() -> Void)?
    private var settling = false

    /// `read` gives the downloads not done yet, `kept` a finished one;
    /// `signals` calls its closure whenever either may have changed, and
    /// gives back a way to stop.
    init(read: @escaping () -> [ExtensionDownload], kept: @escaping (Int) -> ExtensionDownload?,
         soon: @escaping (@escaping () -> Void) -> Void, signals: @escaping (@escaping () -> Void) -> () -> Void) {
        self.read = read
        self.kept = kept
        self.soon = soon
        self.signals = signals
    }

    var isListened: Bool { !ears.isEmpty }

    /// `waitingFor`: the downloads this context asked for itself and hasn't
    /// heard the end of. An end that came before it listened is said to it,
    /// marked "again": the hello this answers may be one of several.
    func add(_ ear: ExtensionEar, waitingFor own: [Int]) {
        if ears.isEmpty {
            last = Dictionary(read().map { ($0.id, $0) }) { $1 }
            stopSignals = signals { [weak self] in self?.changed() }
        } else {
            // What the others are about to be told isn't news to this one.
            settle()
        }
        if !ears.contains(where: { $0 === ear }) { ears.append(ear) }
        for id in own {
            let now = last[id] ?? kept(id) ?? ExtensionDownload(id: id).calledOff
            guard now.state != .going,
                  let end = now.changes(since: ExtensionDownload(id: id, file: now.file)) else { continue }
            ear.say(["changed": end, "again": true])
        }
    }

    func remove(_ ear: ExtensionEar) {
        ears.removeAll { $0 === ear }
        if ears.isEmpty { stop() }
    }

    private func stop() {
        stopSignals?()
        stopSignals = nil
        last = [:]
    }

    /// Several changes at once are one look, once they have been made: a
    /// finished download leaves the panel a moment before it is in the list.
    func changed() {
        guard !ears.isEmpty, !settling else { return }
        settling = true
        soon { [weak self] in
            self?.settling = false
            self?.settle()
        }
    }

    private func settle() {
        ears.removeAll { !$0.hears() }
        guard !ears.isEmpty else { stop(); return }
        let now = Dictionary(read().map { ($0.id, $0) }) { $1 }
        for (id, download) in now.sorted(by: { $0.key < $1.key }) {
            if let was = last[id] {
                if let delta = download.changes(since: was) { say(["changed": delta]) }
            } else {
                say(["created": download.described])
            }
        }
        // Off the panel: done, or called off. One that had failed already
        // has nothing more to tell.
        for (id, was) in last.sorted(by: { $0.key < $1.key }) where now[id] == nil {
            if let done = kept(id) {
                if let delta = done.changes(since: was) { say(["changed": delta]) }
            } else if was.state != .interrupted, let delta = was.calledOff.changes(since: was) {
                say(["changed": delta])
            }
        }
        last = now
    }

    private func say(_ news: [String: Any]) {
        for ear in ears { ear.say(news) }
    }

    /// A row coming or going, and what an extension sees of one. Not its
    /// progress, which Chrome doesn't tell either.
    static func signals(_ work: @escaping () -> Void) -> () -> Void {
        let entries = Shared.fetches.$entries
        let rows = entries.map { entries in
            Publishers.MergeMany(entries.map { entry in
                Publishers.Merge3(entry.$state.map { _ in () }, entry.$name.map { _ in () }, entry.$goesOn.map { _ in () })
            })
        }
        let watching = Publishers.Merge(entries.map { _ in () }, rows.switchToLatest()).sink { work() }
        return { watching.cancel() }
    }
}
