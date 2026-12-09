import AppKit

/// Lun opened for an agent that called while it wasn't running: the copy
/// this program came in, in the background — its window behind whatever
/// you are using, nothing brought forward — and waited for until it
/// listens. Only when no Lun is running at all: one that is running with
/// the setting off is left alone, and says so.
enum LunLauncher {
    /// How long a Lun just opened has to start listening.
    static let patience: TimeInterval = 30

    /// When this program last opened Lun, so a call that comes while it is
    /// still starting waits for it rather than opening another: a test
    /// world's copy, told apart only by its folder, was opened again by
    /// every call, each a second Lun.
    nonisolated(unsafe) private(set) static var opened: Date?

    /// Left by whichever helper opens Lun, for every other one to see:
    /// agents started together each opened a copy of a test world's Lun,
    /// which `open -n` starts however many are running. (Yours is opened
    /// without -n, and macOS starts it once.)
    static func marker(world: String?) -> String {
        NSTemporaryDirectory() + "lun-opening-" + (world ?? "lun")
    }

    /// When some helper last opened this Lun, from the marker.
    static func lastOpened(world: String?) -> Date? {
        let seen = (try? FileManager.default.attributesOfItem(atPath: marker(world: world)))?[.modificationDate] as? Date
        return [opened, seen].compactMap { $0 }.max()
    }

    /// The right to open Lun, which one helper at a time gets: the marker,
    /// made only where there is none, or only a stale one. Two agents
    /// started in the same moment both found no marker, and both opened.
    static func claim(world: String?) -> Bool {
        let path = marker(world: world)
        if let seen = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(seen) >= patience {
            unlink(path)
        }
        let fd = Darwin.open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// Whether this Lun, or a test world's, is running already.
    static func running(world: String?, bundleID: String) -> Bool {
        if world != nil, let last = lastOpened(world: world), Date().timeIntervalSince(last) < patience { return true }
        guard let world else { return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
        // A test world is told apart by its folder: one running there holds
        // the bench's socket, which the tests always turn on.
        return FileManager.default.fileExists(atPath: LunConnection.folder(world: world) + "/bench.sock")
    }

    /// Running, but opened only a moment ago: not listening yet, as it
    /// will be once it is up. One that has been running longer and isn't
    /// listening has the setting off, and is not waited for.
    static func starting(world: String?, bundleID: String) -> Bool {
        if let last = lastOpened(world: world), Date().timeIntervalSince(last) < patience { return true }
        guard world == nil else { return false }
        let now = Date()
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { app in
            app.launchDate.map { now.timeIntervalSince($0) < patience } ?? false
        }
    }

    /// Opened, and its socket waited for: false if it never came. Only by
    /// the helper that won the claim.
    static func open(_ app: URL, world: String?, socket: String) -> Bool {
        // In the background, nothing brought forward. A test world as the
        // tests open one: a new instance of its own, hidden.
        var arguments = ["-g"]
        if let world { arguments += ["-n", "-j", "--env", "SEARCH_PROBE=\(world)"] }
        arguments.append(app.path)
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = arguments
        open.standardOutput = FileHandle.nullDevice
        open.standardError = FileHandle.nullDevice
        opened = Date()
        do { try open.run() } catch {
            unlink(marker(world: world))
            return false
        }
        open.waitUntilExit()
        guard open.terminationStatus == 0 else {
            unlink(marker(world: world))
            return false
        }
        // Only while it starts: left behind, a Lun since quit was waited
        // for, not opened again.
        defer { unlink(marker(world: world)) }
        return wait(for: socket, world: world)
    }

    /// Its socket waited for, until `patience` after it was opened (or from
    /// now): false if it never came.
    static func wait(for socket: String, world: String? = nil) -> Bool {
        let deadline = (lastOpened(world: world) ?? Date()).addingTimeInterval(patience)
        var info = stat()
        while Date() < deadline {
            if stat(socket, &info) == 0 { return true }
            usleep(200_000)
        }
        return false
    }
}
