import Foundation

// `--user-data-dir <path>` on the command line: Lun's own files and settings
// kept in that folder instead of Application Support (#696), so several Luns
// can each have a world of their own. Without it, nothing moves.
//
// WebKit keeps website data where it always does; each folder's stores have
// identifiers of their own (Store.webKitID), so no two folders share cookies.

enum UserDataDirectory {
    enum ArgumentError: Error, Equatable, CustomStringConvertible {
        case missingPath
        case emptyPath
        case repeated
        case notDirectory(String)

        var description: String {
            switch self {
            case .missingPath: "--user-data-dir needs a folder after it."
            case .emptyPath: "--user-data-dir needs a folder that isn't empty."
            case .repeated: "--user-data-dir can be given only once."
            case .notDirectory(let path): "--user-data-dir isn't a folder Lun can use: \(path)"
            }
        }
    }

    /// The folder asked for, nil when nobody asked. A relative path is from
    /// where Lun was started, as in any command. The first argument is the
    /// program itself.
    static func parse(_ arguments: [String], workingDirectory: URL) throws -> URL? {
        var selected: URL?
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            let path: String
            if argument == "--user-data-dir" {
                // A flag right after it is a folder forgotten, not a folder.
                guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else {
                    throw ArgumentError.missingPath
                }
                index += 1
                path = arguments[index]
            } else if argument.hasPrefix("--user-data-dir=") {
                path = String(argument.dropFirst("--user-data-dir=".count))
            } else {
                index += 1
                continue
            }
            guard selected == nil else { throw ArgumentError.repeated }
            guard !path.trimmingCharacters(in: .whitespaces).isEmpty else { throw ArgumentError.emptyPath }
            let expanded = (path as NSString).expandingTildeInPath
            let url = expanded.hasPrefix("/")
                ? URL(fileURLWithPath: expanded, isDirectory: true)
                : workingDirectory.appendingPathComponent(expanded, isDirectory: true)
            selected = url.standardizedFileURL
            index += 1
        }
        return selected
    }

    /// The folder made if it isn't there, and given back with its links
    /// followed: two spellings of one folder are one world.
    static func prepare(_ url: URL) throws -> URL {
        let files = FileManager.default
        do {
            try files.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw ArgumentError.notDirectory(url.path)
        }
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
              files.isWritableFile(atPath: url.path) else {
            throw ArgumentError.notDirectory(url.path)
        }
        return url.resolvingSymlinksInPath().standardizedFileURL
    }
}
