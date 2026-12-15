import AppKit
import CryptoKit
import Darwin
import Foundation

// One Lun per folder (#697). Two Luns writing the same session, history and
// bookmarks each overwrite the other's: the one that quits last wins, and
// the tabs of the other are gone. So the first Lun to open a folder holds a
// lock on it for as long as it runs, taken before any file in the folder is
// read, and a later one for the same folder brings that one forward and
// stops, having read and written nothing. Luns with folders of their own
// (--user-data-dir) run side by side.
//
// The lock is the kernel's (flock): it goes when its process does, however
// that ends, so a crash never leaves a folder that won't open.

final class InstanceLock {
    enum Claim {
        case owner(InstanceLock)
        /// Held by another Lun: its process, when it could be read.
        case alreadyRunning(pid_t?)
    }

    private let descriptor: Int32
    private init(descriptor: Int32) { self.descriptor = descriptor }
    deinit { close(descriptor) }

    /// Where the locks are: one place for every folder, so two spellings of
    /// one folder, or a --user-data-dir naming the usual one, meet at the
    /// same lock. The per-user temporary folder: nothing in it needs keeping.
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Lun instances", isDirectory: true)
    }

    static func file(for root: URL, in directory: URL) -> URL {
        let path = root.resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).lock")
    }

    static func claim(root: URL, in directory: URL = directory) throws -> Claim {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = file(for: root, in: directory).path
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return try owner(descriptor) }
        let code = errno
        guard code == EWOULDBLOCK else {
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        let pid = ownerPID(descriptor)
        // The owner may have gone between the two looks: the folder is free.
        if pid == nil, flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return try owner(descriptor) }
        close(descriptor)
        return .alreadyRunning(pid)
    }

    private static func owner(_ descriptor: Int32) throws -> Claim {
        let text = "\(getpid())\n"
        guard ftruncate(descriptor, 0) == 0,
              text.withCString({ pwrite(descriptor, $0, strlen($0), 0) }) == text.utf8.count else {
            let code = errno
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return .owner(InstanceLock(descriptor: descriptor))
    }

    /// The owner writes its process id just after taking the lock; a launch
    /// a moment behind it may look before that, so it waits up to 2 s.
    private static func ownerPID(_ descriptor: Int32) -> pid_t? {
        for _ in 0..<200 {
            var bytes = [UInt8](repeating: 0, count: 32)
            let count = pread(descriptor, &bytes, bytes.count, 0)
            if count > 0, let pid = pid_t(String(decoding: bytes[..<count], as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 {
                return pid
            }
            usleep(10_000)
        }
        return nil
    }

    /// The lock this run holds, for as long as it runs.
    nonisolated(unsafe) private static var held: InstanceLock?

    /// Called once, as the folder is first asked for (Store.folder). Another
    /// Lun has it: that one comes forward, with any links or files this
    /// launch was given, and this one stops here. A lock
    /// that can't be made at all doesn't stop Lun from opening; it says so.
    static func hold(_ root: URL) {
        do {
            switch try claim(root: root) {
            case .owner(let lock):
                held = lock
            case .alreadyRunning(let pid):
                let running = pid.flatMap(NSRunningApplication.init(processIdentifier:))
                // Links for a profile, from a script: passed on quietly,
                // and nothing brought forward (#1479).
                if let status = Handover.toProfile(arguments: CommandLine.arguments, folder: root, running: running) {
                    exit(status)
                }
                // What this launch was asked to open goes to that Lun too
                // (Handover), without anything here being read or written.
                Handover.forward(to: running)
                fputs("Lun: another Lun\(pid.map { " (process \($0))" } ?? "") has \(root.path) open; brought it forward.\n", stderr)
                exit(EXIT_SUCCESS)
            }
        } catch {
            fputs("Lun: couldn't make sure no other Lun has \(root.path) open: \(error)\n", stderr)
        }
    }
}
