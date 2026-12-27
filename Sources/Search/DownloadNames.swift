import Darwin
import Foundation

// What a file that comes in is called.
//
// The name is a page's, a server's or an extension's to suggest, and every
// way it reaches the disk goes through here: a download, one tried again,
// the PDF bar's, a coding agent's. First what a file may be called at all
// (clean), then one that is free where it goes (free).

/// Something bringing a file in: a download (FetchEntry), or a coding
/// agent's (AgentDownload).
@MainActor
protocol ComingIn: AnyObject {
    /// Where its file goes, for as long as that name is its own; nil once it
    /// has come, failed or been called off.
    var claim: URL? { get }
}

enum DownloadNames {
    // MARK: a free one

    /// `name` in `folder`, with a number where it is taken: by what is there,
    /// or by a download that was given it and whose file isn't there yet.
    ///
    /// WebKit makes the file a moment after it is told where, and writes over
    /// nothing. Two downloads told the same place got one file between them:
    /// the other failed with "Cannot create file", was called cancelled, or
    /// was never heard of again, its connection to the server held for good
    /// (#1773, seen on macOS 26.6).
    @MainActor static func free(_ name: String, in folder: URL) -> URL {
        free(name, in: folder, past: Shared.fetches.claims)
    }

    static func free(_ name: String, in folder: URL, past claims: [URL]) -> URL {
        let here = Place(folder)
        let taken = Set(claims.filter { here.isSame(as: Place($0.deletingLastPathComponent())) }.map { here.key($0.lastPathComponent) })
        let (stem, ext) = parts(name)
        var next = name
        var n = 2
        while exists(folder.appendingPathComponent(next, isDirectory: false)) || taken.contains(here.key(next)) {
            next = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            n += 1
        }
        return folder.appendingPathComponent(next, isDirectory: false)
    }

    /// Whether a download under way has been given this very place.
    @MainActor static func isClaimed(_ file: URL) -> Bool {
        let here = Place(file.deletingLastPathComponent()), name = here.key(file.lastPathComponent)
        return Shared.fetches.claims.contains {
            here.key($0.lastPathComponent) == name && here.isSame(as: Place($0.deletingLastPathComponent()))
        }
    }

    /// Something is there, a link to nothing included: WebKit makes no file
    /// over that either.
    static func exists(_ file: URL) -> Bool {
        var found = stat()
        return lstat(file.path, &found) == 0
    }

    /// A folder, and which names it takes for one: "Bilde.png" and
    /// "bilde.png" on a usual Mac disk, and the two ways Unicode writes an å
    /// on every one. A disk that doesn't say is taken for a usual one, which
    /// costs a number at most.
    private struct Place {
        let path: String
        let tellsCase: Bool

        init(_ folder: URL) {
            let values = try? folder.resourceValues(forKeys: [.canonicalPathKey, .volumeSupportsCaseSensitiveNamesKey])
            path = values?.canonicalPath ?? folder.resolvingSymlinksInPath().standardizedFileURL.path
            tellsCase = values?.volumeSupportsCaseSensitiveNames == true
        }

        func key(_ text: String) -> String {
            let text = text.decomposedStringWithCanonicalMapping
            return tellsCase ? text : text.folding(options: .caseInsensitive, locale: nil)
        }

        func isSame(as other: Place) -> Bool { key(path) == key(other.path) }
    }

    private static func parts(_ name: String) -> (stem: String, ext: String) {
        ((name as NSString).deletingPathExtension, (name as NSString).pathExtension)
    }
}
