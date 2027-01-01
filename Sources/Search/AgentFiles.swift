import Foundation
import WebKit

// Files for a coding agent (AgentControl), in one folder.
//
// "Lun Agents" in your downloads, with a folder in it for each agent, made
// with its first file; or one you pick, in the question, with a click of
// yours: "Save and attach files in a folder", for that connection. Without
// one of its own an agent let in without asking (AgentTrust) had nowhere to
// save, and asked you to download for it. Only in tabs of its own:
// a download its page starts is saved there, under a name of its own that
// never replaces a file, marked as downloaded from the web as yours are,
// and named beside Stop; and a file chooser its click opens is answered
// with files from that folder it named (attach), never one outside it, a
// hidden one or a link. Nothing else changes: your tabs it still never
// drives, and every step is logged.
//
// A folder that holds what Lun or the Mac keeps for you is refused: your
// home folder itself, anything above it, ~/Library, a hidden folder, and
// Lun's own folder or any folder around it.

/// A file a connection saved, as the column names it.
struct AgentFile: Equatable, Identifiable {
    let id = UUID()
    var name: String
    var bytes: Int64 = 0
    var done = false
    var failed = false
}

enum AgentFiles {
    /// Downloads one connection may start.
    static let most = 20
    /// Past this, a download is stopped and what came of it removed.
    static let largest: Int64 = 2 << 30
    /// Files one attach gives at most.
    static let attachMost = 10
    /// A file larger isn't given to a page.
    static let attachLargest: Int64 = 200 << 20

    /// An agent's own folder in your downloads: "Lun Agents/Claude Code".
    /// Nil where your downloads can't hold one, or if it can't be made.
    static func own(_ client: String, in downloads: URL, make: Bool) -> URL? {
        let folder = downloads.appendingPathComponent("Lun Agents", isDirectory: true).appendingPathComponent(name(client), isDirectory: true)
        guard Store.testing || refusal(folder) == nil else { return nil }
        if make {
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
            // A link put in its place leads elsewhere.
            guard Store.testing || refusal(folder) == nil else { return nil }
        }
        return folder
    }

    /// An agent's own word for itself, as a folder's name.
    static func name(_ client: String) -> String {
        let kept = client.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || " -_".unicodeScalars.contains(scalar) ? Character(scalar) : " "
        }
        let name = String(kept).split(separator: " ").joined(separator: " ").prefix(60)
        return name.isEmpty ? "Agent" : String(name)
    }

    /// Why a folder can't be an agent's, or nil when it can.
    static func refusal(_ folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                        data: URL = Store.folder) -> String? {
        let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let home = home.resolvingSymlinksInPath().standardizedFileURL.path
        let data = data.resolvingSymlinksInPath().standardizedFileURL.path
        func inside(_ child: String, _ parent: String) -> Bool { child.hasPrefix(parent + "/") }
        let volume = inside(path, "/Volumes") && path.split(separator: "/").count > 2
        guard inside(path, home) || volume else {
            return path == home ? "your home folder is too much to give" : "pick a folder in your home folder or on a drive"
        }
        if inside(path, home + "/Library") || path == home + "/Library" { return "Library holds what your apps keep" }
        if path == data || inside(path, data) || inside(data, path) { return "it holds Lun's own data" }
        let below = path.dropFirst(volume ? "/Volumes".count : home.count).split(separator: "/")
        if below.contains(where: { $0.hasPrefix(".") }) { return "hidden folders hold settings and keys" }
        return nil
    }

    /// The files named, each straight in the folder: a plain name, not
    /// hidden, a file rather than a link or a folder, not too large.
    static func pick(_ names: [String], in folder: URL) throws -> [URL] {
        guard !names.isEmpty, names.count <= attachMost else {
            throw AgentRefusal(code: "bad_request", message: "files names 1 to \(attachMost) files in the folder", hint: "list_files names them.")
        }
        return try names.map { name in
            guard !name.isEmpty, !name.contains("/"), !name.hasPrefix("."), !name.contains("\0") else {
                throw AgentRefusal(code: "not_in_folder", message: "\(name.prefix(80)) isn't a file's name in the folder",
                                   hint: "A name from list_files, without a path.")
            }
            let file = folder.appendingPathComponent(name, isDirectory: false)
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard let values, values.isRegularFile == true, values.isSymbolicLink != true else {
                throw AgentRefusal(code: "not_in_folder", message: "No file called \(name.prefix(80)) in the folder",
                                   hint: "list_files names what is there.")
            }
            guard Int64(values.fileSize ?? 0) <= attachLargest else {
                throw AgentRefusal(code: "too_large", message: "\(name.prefix(80)) is over \(attachLargest >> 20) MB")
            }
            return file
        }
    }

    /// What is in the folder: its visible files, newest first.
    static func list(_ folder: URL, max: Int = 200) -> [[String: Any]] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])) ?? []
        return found.compactMap { file -> (String, Int, Date)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  values.isSymbolicLink != true else { return nil }
            return (file.lastPathComponent, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.2 > $1.2 }
        .prefix(max)
        .map { ["name": $0.0, "bytes": $0.1] }
    }

    /// "1.2 MB", for the column.
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// One download in an agent's tab, saved into its folder.
@MainActor
final class AgentDownload: NSObject, WKDownloadDelegate, ComingIn {
    let download: WKDownload
    private let folder: URL
    private let page: URL?
    private let changed: (AgentFile) -> Void
    private(set) var file: AgentFile
    private var saved: URL?
    /// The folder can be your Downloads: its names and yours are one row.
    var claim: URL? { file.done || file.failed ? nil : saved }
    private var watch: NSKeyValueObservation?

    init(_ download: WKDownload, into folder: URL, page: URL?, changed: @escaping (AgentFile) -> Void) {
        self.download = download
        self.folder = folder
        self.page = page
        self.changed = changed
        file = AgentFile(name: DownloadNames.clean(download.originalRequest?.url?.lastPathComponent))
        super.init()
        download.delegate = self
        // Too large is stopped as it goes: a page's word for its size is
        // only a word.
        watch = download.progress.observe(\.completedUnitCount) { [weak self] progress, _ in
            let count = progress.completedUnitCount
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.file.done, !self.file.failed else { return }
                if count > AgentFiles.largest { self.cancel() }
            }
        }
    }

    /// Stopped: what came of it removed.
    func cancel() {
        download.cancel { _ in }
        fail()
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard response.expectedContentLength <= AgentFiles.largest else {
            fail()
            return completionHandler(nil)
        }
        let place = DownloadNames.free(DownloadNames.clean(suggestedFilename), in: folder)
        saved = place
        Shared.fetches.follow(self)
        file.name = place.lastPathComponent
        changed(file)
        AgentControl.log.notice("an agent's download is going into its folder")
        completionHandler(place)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let saved else { return }
        Browser.markDownloaded(saved, from: download.originalRequest?.url, on: page)
        file.bytes = Int64((try? saved.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        file.done = true
        watch = nil
        changed(file)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        // What stands there is somebody else's, and stays.
        if let saved, DownloadNames.wasTaken(saved, received: download.progress.completedUnitCount, error) { self.saved = nil }
        fail()
    }

    private func fail() {
        guard !file.done, !file.failed else { return }
        if let saved { try? FileManager.default.removeItem(at: saved) }
        file.failed = true
        watch = nil
        changed(file)
    }
}
