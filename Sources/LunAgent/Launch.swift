import AppKit

/// Lun opened for an agent that called while it wasn't running: the copy
/// this program came in, in the background — its window behind whatever
/// you are using, nothing brought forward — and waited for until it
/// listens. Only when no Lun is running at all: one that is running with
/// the setting off is left alone, and says so.
enum LunLauncher {
    /// How long a Lun just opened has to start listening.
    static let patience: TimeInterval = 30

    /// Whether this Lun, or a test world's, is running already.
    static func running(world: String?, bundleID: String) -> Bool {
        guard let world else { return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
        // A test world is told apart by its folder: one running there holds
        // the bench's socket, which the tests always turn on.
        return FileManager.default.fileExists(atPath: LunConnection.folder(world: world) + "/bench.sock")
    }

    /// Opened, and its socket waited for: false if it never came.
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
        do { try open.run() } catch { return false }
        open.waitUntilExit()
        guard open.terminationStatus == 0 else { return false }
        let deadline = Date().addingTimeInterval(patience)
        var info = stat()
        while Date() < deadline {
            if stat(socket, &info) == 0 { return true }
            usleep(200_000)
        }
        return false
    }
}
