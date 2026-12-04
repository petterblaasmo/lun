import Foundation
import WebKit

// Files for a coding agent (AgentControl), only when you give it a folder.
//
// Off unless you pick one, in the question, with a click of yours: "Save
// and attach files in a folder". The folder is that connection's and goes
// with it; an agent let in without asking (AgentTrust) is never given one,
// as it never sees your tabs. With a folder, and only in tabs of its own:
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

    /// A name a page suggests, as a file in the folder may be called: its
    /// last part, never hidden, never empty.
    static func name(_ suggested: String?) -> String {
        var name = ((suggested ?? "") as NSString).lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/:\0").union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.count > 200 { name = String(name.suffix(200)) }
        return name.isEmpty ? "download" : name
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
final class AgentDownload: NSObject, WKDownloadDelegate {
    /// Names taken by downloads still running, so two at once never pick
    /// the same free name.
    private static var taken: Set<String> = []

    let download: WKDownload
    private let folder: URL
    private let page: URL?
    private let changed: (AgentFile) -> Void
    private(set) var file: AgentFile
    private var saved: URL?
    private var watch: NSKeyValueObservation?

    init(_ download: WKDownload, into folder: URL, page: URL?, changed: @escaping (AgentFile) -> Void) {
        self.download = download
        self.folder = folder
        self.page = page
        self.changed = changed
        file = AgentFile(name: AgentFiles.name(download.originalRequest?.url?.lastPathComponent))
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
        let name = AgentFiles.name(suggestedFilename)
        var place = Browser.free(name, in: folder)
        var n = 2
        while Self.taken.contains(place.path) {
            let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
            place = Browser.free(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)", in: folder)
            n += 1
        }
        Self.taken.insert(place.path)
        saved = place
        file.name = place.lastPathComponent
        changed(file)
        AgentControl.log.notice("an agent's download is going into its folder")
        completionHandler(place)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let saved else { return }
        Self.taken.remove(saved.path)
        Browser.markDownloaded(saved, from: download.originalRequest?.url, on: page)
        file.bytes = Int64((try? saved.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        file.done = true
        watch = nil
        changed(file)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        fail()
    }

    private func fail() {
        guard !file.done, !file.failed else { return }
        if let saved {
            Self.taken.remove(saved.path)
            try? FileManager.default.removeItem(at: saved)
        }
        file.failed = true
        watch = nil
        changed(file)
    }
}
