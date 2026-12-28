import Foundation

// The regression runner compiles History.swift outside the app target. These
// small stand-ins keep that compile honest while fixing storage to a fresh
// directory made by run.sh.
protocol ObservableObject {}

final class ChangePublisher {
    /// How many changes were announced, for the runner to wait on a load.
    nonisolated(unsafe) static var sent = 0
    func send() { ChangePublisher.sent += 1 }
}

extension ObservableObject {
    var objectWillChange: ChangePublisher { ChangePublisher() }
}

// History tells the icons when an address goes; this runner keeps none.
@MainActor
final class Favicons {
    static let shared = Favicons()
    func forget(_ url: URL) {}
}

enum AddressCommand {
    case settings

    var title: String { "Settings" }
}

enum Store {
    private static let testRoot: URL = {
        guard let path = ProcessInfo.processInfo.environment["SEARCH_HISTORY_TEST_ROOT"] else {
            fatalError("Run through Tests/HistoryRegression/run.sh to isolate history storage")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    /// YEAR_STORE names the one a parent uses (Year.swift).
    nonisolated(unsafe) private(set) static var folder = ProcessInfo.processInfo.environment["YEAR_STORE"]
        .map { testRoot.appendingPathComponent($0, isDirectory: true) } ?? testRoot

    static func use(_ name: String) {
        folder = testRoot.appendingPathComponent(name, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            fatalError("Could not prepare isolated history store: \(error)")
        }
    }

    static func file(_ name: String) -> URL {
        folder.appendingPathComponent(name)
    }

    static func read<T>(_ url: URL, _ decode: (Data) -> T?, from open: (URL) throws -> Data) -> T? {
        guard let data = try? open(url) else { return nil }
        if let kept = decode(data) { return kept }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
        return nil
    }
}

// History schedules its saves itself. Keep this runner's isolated write
// synchronous so savedFile() can inspect the bytes after that delay.
enum Disk {
    static func write(_ file: URL, now: Bool = false, _ encode: @escaping @Sendable () -> Data?) {
        guard let data = encode() else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }

    static func drain() {}
}

/// Address.swift names Search's own pages' scheme (see InternalPages.swift).
enum InternalPage { static let scheme = "search" }

/// AtRest.swift, for Hosts, also asks for the Mac's list of public suffixes
/// and an extension's new tab page. Neither has a part in the history.
enum Passkeys { static let publicSuffix: ((CFString) -> Bool)? = nil }

@MainActor
final class Extensions {
    static let front = Extensions()
    let newTabPage: URL? = nil
}

/// Backups.swift keeps the dated copy of history.json. Here only where and how.
struct Backups: Sendable {
    static let own = Backups()
    var folder: URL { Store.folder.appendingPathComponent("Backups", isDirectory: true) }

    func keepOnce(_ name: String) {
        let day = folder.appendingPathComponent("2026-12-28", isDirectory: true)
        try? FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: Store.file(name), to: day.appendingPathComponent(name))
    }

    func dropDays(of name: String) {
        for day in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: day.appendingPathComponent(name))
        }
    }
}
