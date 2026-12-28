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
// that ends, so a crash never leaves a folder that won't open. What it is on
// is a file, though, and two Luns meet only at the same one: with its name
// gone, the next Lun made a new file there and ran beside the first. macOS
// clears the temporary folder, where the locks were, of files older than
// three days, every night. So they are in Application Support, and looked
// at every hour besides (recheck).

/// Its descriptors are only changed by `recheck`, which one queue runs.
final class InstanceLock: @unchecked Sendable {
    enum Claim {
        case owner(InstanceLock)
        /// Held by another Lun: its process, when it could be read.
        case alreadyRunning(pid_t?)
    }

    /// A lock file, open and locked by this run.
    private struct Place {
        let path: String
        var descriptor: Int32
        /// Another Lun has the file now at the path (recheck).
        var lost = false
    }

    private var places: [Place]
    private init(_ places: [Place]) { self.places = places }
    deinit { places.forEach { close($0.descriptor) } }

    /// Where the locks are: one place for every folder, so two spellings of
    /// one folder, or a --user-data-dir naming the usual one, meet at the
    /// same lock. In the home folder even when the data is on a network
    /// volume, which may know no flock. Beside Lun's own folder and its test
    /// worlds' ("Lun (…)"), not in one: nothing here is anyone's data, and
    /// what lists or clears those never comes by it.
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lun Locks", isDirectory: true)
    }

    /// Where Luns up to 0.6.14 have theirs, and the only place they look:
    /// held as well, so that one of those and this one still see each other,
    /// whichever came first. It can go, with `earlier` in `claim`, two
    /// releases after the first with this in it: a Lun from before that
    /// would then have been left open through two updates.
    static var earlierDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Lun instances", isDirectory: true)
    }

    static func file(for root: URL, in directory: URL) -> URL {
        let path = root.resolvingSymlinksInPath().standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).lock")
    }

    /// The folder's lock taken in `directory`, and in `earlier` when given.
    /// Always in that order, so of two Luns starting at once one gets both.
    /// Held in either by another Lun, neither is kept.
    static func claim(root: URL, in directory: URL = directory, earlier: URL? = nil) throws -> Claim {
        var places: [Place] = []
        var problem: Error?
        for folder in [directory, earlier].compactMap({ $0 }) {
            let path = file(for: root, in: folder).path
            do {
                switch try take(path) {
                case .mine(let descriptor):
                    places.append(Place(path: path, descriptor: descriptor))
                case .theirs(let pid):
                    // This run's own, from before: not another Lun.
                    if folder == earlier, pid == getpid() { continue }
                    places.forEach { close($0.descriptor) }
                    return .alreadyRunning(pid)
                }
            } catch {
                // One place that can't be locked leaves the other to do it.
                problem = problem ?? error
            }
        }
        if places.isEmpty, let problem { throw problem }
        return .owner(InstanceLock(places))
    }

    private enum Taken {
        case mine(Int32)
        case theirs(pid_t?)
    }

    /// The lock on the file at `path`, made if it isn't there.
    private static func take(_ path: String) throws -> Taken {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return signed(descriptor) }
        let code = errno
        guard code == EWOULDBLOCK else {
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        let pid = ownerPID(descriptor)
        // The owner may have gone between the two looks: the folder is free.
        if pid == nil, flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return signed(descriptor) }
        close(descriptor)
        return .theirs(pid)
    }

    /// The file just locked, with this process's id in it. On a full disk
    /// the id may not fit; the lock holds without it, and a later Lun still
    /// stops, only with nobody to bring forward.
    private static func signed(_ descriptor: Int32) -> Taken {
        let text = "\(getpid())\n"
        if ftruncate(descriptor, 0) != 0 || text.withCString({ pwrite(descriptor, $0, strlen($0), 0) }) != text.utf8.count {
            NSLog("Lun: couldn't write its process id into its lock (%d)", errno)
        }
        return .mine(descriptor)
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

    // MARK: - while it runs

    enum Found: Equatable {
        /// The files at the paths are the ones held.
        case kept
        /// One had gone, or another file was in its place: that one is held
        /// now.
        case takenAgain
        /// Another Lun has the file in its place.
        case lost(pid_t?)
    }

    /// Whether the lock is still where the next Lun will look for it. The
    /// file held can lose its name (a cleaner, a folder put back from a
    /// backup), and is then a lock nobody meets: the one at the path is taken
    /// again. Another Lun may have it by then. This one goes on all the
    /// same: it has pages open that somebody is reading, and which of the
    /// two should stop isn't for either to say. It takes nothing back by
    /// force; it looks again the next time, and has the lock once the
    /// other has quit, for the Lun after that.
    func recheck() -> Found {
        var found = Found.kept
        for index in places.indices {
            let place = places[index]
            var mine = stat(), there = stat()
            if fstat(place.descriptor, &mine) == 0, stat(place.path, &there) == 0,
               mine.st_dev == there.st_dev, mine.st_ino == there.st_ino { continue }
            do {
                switch try Self.take(place.path) {
                case .mine(let descriptor):
                    close(place.descriptor)
                    places[index].descriptor = descriptor
                    places[index].lost = false
                    NSLog("Lun: its lock on the folder had gone; taken again")
                    if found == .kept { found = .takenAgain }
                case .theirs(let pid):
                    if !place.lost {
                        NSLog("Lun: another Lun%@ has the same folder open; both go on, and the last to save wins",
                              pid.map { " (process \($0))" } ?? "")
                    }
                    places[index].lost = true
                    found = .lost(pid)
                }
            } catch {
                // As at launch: no lock to be had, and Lun goes on.
                NSLog("Lun: couldn't take its lock on the folder again: %@", "\(error)")
            }
        }
        return found
    }

    /// Every hour, by the clock on the wall, so that a Mac that slept through
    /// the night's cleaning looks soon after it wakes. A quarter of an hour
    /// late is as good, which lets macOS do it when it is up for something
    /// else.
    private func watch() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "lun.instance", qos: .background))
        timer.schedule(wallDeadline: .now() + 3600, repeating: 3600, leeway: .seconds(900))
        timer.setEventHandler { [weak self] in _ = self?.recheck() }
        timer.resume()
        clock = timer
    }
    private var clock: DispatchSourceTimer?

    /// The lock this run holds, for as long as it runs.
    nonisolated(unsafe) private static var held: InstanceLock?

    /// Called once, as the folder is first asked for (Store.folder). Another
    /// Lun has it: that one comes forward, with any links or files this
    /// launch was given, and this one stops here. A lock
    /// that can't be made at all doesn't stop Lun from opening; it says so.
    static func hold(_ root: URL) {
        do {
            switch try claim(root: root, earlier: earlierDirectory) {
            case .owner(let lock):
                held = lock
                lock.watch()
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
