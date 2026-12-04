import CryptoKit
import Darwin
import Foundation

// Where Lun's agent socket is. One file, compiled into Lun (AgentControl)
// and into `lun` (LunConnection), so the two never look in different places.
//
// Beside Lun's files, in Agent/, whenever that path fits a Unix socket's
// address: 104 bytes on macOS, the closing zero included. A folder deep
// enough (--user-data-dir) would put it past that, where it can be neither
// made nor reached, so its socket goes in a short folder of its own in this
// user's temporary folder instead, named after a digest of Lun's folder: one
// per Lun folder, the same one every time. Either way AgentControl makes the
// folder 0700 and checks it is this user's before listening in it.
enum AgentSocketPlace {
    static let name = "agent.sock"
    /// The most a socket's path can hold, the closing zero included.
    static let room = MemoryLayout.size(ofValue: sockaddr_un().sun_path)

    /// The folder the socket is in, for Lun's folder `root`.
    static func folder(for root: String, temporary: String = userTemporary) -> String {
        let beside = root + "/Agent"
        guard fits(beside + "/" + name) else { return short(for: root, in: temporary) }
        return beside
    }

    static func socket(for root: String, temporary: String = userTemporary) -> String {
        folder(for: root, temporary: temporary) + "/" + name
    }

    static func fits(_ path: String) -> Bool { path.utf8.count < room }

    /// 16 hex digits: plenty to keep one user's folders apart, and short
    /// enough to fit under the usual /var/folders/…/T/.
    static func short(for root: String, in temporary: String) -> String {
        let digest = SHA256.hash(data: Data(root.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let base = temporary.hasSuffix("/") ? String(temporary.dropLast()) : temporary
        return base + "/lun-agent-" + digest
    }

    /// This user's own temporary folder, as the system names it, not from
    /// TMPDIR: an agent's sandbox may point TMPDIR elsewhere, and Lun and
    /// `lun` must agree.
    static var userTemporary: String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 else { return NSTemporaryDirectory() }
        return String(cString: buffer)
    }
}
