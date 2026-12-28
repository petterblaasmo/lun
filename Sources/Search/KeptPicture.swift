import Darwin
import Foundation

// A sleeping tab's picture lives in a file, not in memory.
//
// A tab asleep keeps a picture of its page at the screen's pixels, to cover
// the stage while the page is rebuilt and for the tab switcher: a JPEG of
// 350 KB for a plain article and 2 MB for a page of photos. Held in memory,
// the hundreds a week of use leaves asleep added up to a good part of Lun's
// own footprint. A file costs it none of that, and is read back only for the
// moment the tab wakes or the switcher draws it.
//
// It is a picture of somebody's page, though, and more careful than a cache
// for that:
//
// - A folder of its own in Lun's cache folder, which only its owner may open,
//   and each file only theirs to read. In no backup.
// - A private tab's picture stays in memory: nothing of one is written down.
// - Its file goes with it, as the tab wakes, is sent elsewhere or closes.
// - All of them go as Lun quits, at every launch (what a crash left), and
//   with the history, the cookies or the cache when those are cleared. A tab
//   whose picture went wakes without one, as after a launch.
//
// One that can't be written stays in memory, as they all did before.
final class KeptPicture: @unchecked Sendable {
    private let lock = NSLock()
    /// The picture, until it is in its file.
    private var data: Data?
    private var file: URL?

    init(_ jpeg: Data, inMemory: Bool) {
        data = jpeg
        guard !inMemory else { return }
        // Not on the main thread: tabs sleep in the very moment memory is
        // short, and a disk busy with swap would hold up the page on screen.
        KeptPicture.disk.async { [weak self] in
            // Nil when it was let go of before its turn: nothing to write.
            guard let self, let written = KeptPicture.write(jpeg) else { return }
            self.lock.withLock {
                self.file = written
                self.data = nil
            }
        }
    }

    deinit {
        guard let file else { return }
        KeptPicture.disk.async { try? FileManager.default.removeItem(at: file) }
    }

    /// The picture, read from its file once it is in one; nil when that was
    /// cleared.
    var bytes: Data? {
        let (data, file) = lock.withLock { (self.data, self.file) }
        return data ?? file.flatMap { try? Data(contentsOf: $0) }
    }

    /// Where it is, for the tests: nil while it is in memory.
    var path: String? { lock.withLock { file?.path } }

    // MARK: - the folder

    /// One at a time, in the order asked for: a clear never comes between a
    /// write asked for before it and its file.
    private static let disk = DispatchQueue(label: "lun.kept-pictures", qos: .utility)

    /// In Lun's own cache folder, which macOS names for the app; a test
    /// world's, or a dev build's, under a name of its own, as its other
    /// folders have (Store.folder). With a folder named on purpose
    /// (--user-data-dir) it is in there: two Luns side by side would empty
    /// each other's, and everything of that one's goes with its folder.
    static let folder: URL = {
        let name = "Sleeping Pages" + (Store.world.map { " (\($0))" } ?? "")
        if let own = Store.userDataDirectory { return own.appendingPathComponent(name, isDirectory: true) }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? Store.ownIdentifier, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }()

    /// Every picture's file gone, whoever's it was. `now`: before this
    /// returns, for quitting, when nothing on a queue is waited for.
    static func clear(now: Bool = false) {
        let go: @Sendable () -> Void = { try? FileManager.default.removeItem(at: folder) }
        if now { disk.sync(execute: go) } else { disk.async(execute: go) }
    }

    /// At launch: what a run that didn't end well left behind.
    static func clearLeft() {
        // Asked for first: another Lun that has this one's folder open stops
        // this launch there (InstanceLock), before that one's are touched.
        _ = Store.folder
        clear()
    }

    /// Until every write and removal asked for so far is done, for the tests.
    static func settle() { disk.sync {} }

    private static func write(_ jpeg: Data) -> URL? {
        let files = FileManager.default
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // Said here rather than as it is made, which wouldn't change one
            // that was there already.
            guard chmod(folder.path, 0o700) == 0 else { return nil }
            var place = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? place.setResourceValues(values)
        } catch {
            return nil
        }
        let file = folder.appendingPathComponent(UUID().uuidString + ".jpg")
        // Its owner's from the first byte, not once it is written.
        let descriptor = open(file.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: jpeg)
            try handle.close()
            return file
        } catch {
            // Half a picture, on a disk that is full.
            try? files.removeItem(at: file)
            return nil
        }
    }
}
