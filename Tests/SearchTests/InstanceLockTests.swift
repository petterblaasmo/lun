import Darwin
import XCTest
@testable import Search

/// One Lun per folder (InstanceLock.swift). flock locks belong to an open
/// file, so two claims in this one process contend as two Luns would.
final class InstanceLockTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("lun-instance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private var locks: URL { scratch.appendingPathComponent("locks", isDirectory: true) }

    func testOneFolderHasOneOwnerUntilItGoes() throws {
        let root = scratch.appendingPathComponent("data")
        // In a scope of its own, so the first Lun's lock is let go at its end.
        try {
            guard case .owner(let first) = try InstanceLock.claim(root: root, in: locks) else {
                return XCTFail("the first Lun owns a folder nobody has")
            }
            guard case .alreadyRunning(let pid) = try InstanceLock.claim(root: root, in: locks) else {
                return XCTFail("a second Lun must not read or write a folder another has")
            }
            XCTAssertEqual(pid, getpid(), "it is told which Lun to bring forward")
            withExtendedLifetime(first) {}
        }()
        guard case .owner = try InstanceLock.claim(root: root, in: locks) else {
            return XCTFail("the folder is free once its Lun has gone")
        }
    }

    func testTwoSpellingsOfOneFolderMeet() throws {
        let root = scratch.appendingPathComponent("data", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let link = scratch.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks) else { return XCTFail() }
        guard case .alreadyRunning = try InstanceLock.claim(root: link, in: locks) else {
            return XCTFail("a link to the folder is the same folder")
        }
        guard case .alreadyRunning = try InstanceLock.claim(root: scratch.appendingPathComponent("x/../data"), in: locks) else {
            return XCTFail("a path with .. in it is the same folder")
        }
        withExtendedLifetime(lock) {}
    }

    func testDifferentFoldersRunSideBySide() throws {
        guard case .owner(let one) = try InstanceLock.claim(root: scratch.appendingPathComponent("one"), in: locks),
              case .owner(let two) = try InstanceLock.claim(root: scratch.appendingPathComponent("two"), in: locks) else {
            return XCTFail("folders of their own don't wait for each other")
        }
        withExtendedLifetime((one, two)) {}
    }

    func testALockLeftByAGoneLunIsTaken() throws {
        let root = scratch.appendingPathComponent("data")
        // As a Lun that crashed leaves it: the file, with a process id in it,
        // and no lock on it (the kernel let go of that with the process).
        try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
        try Data("99999999\n".utf8).write(to: InstanceLock.file(for: root, in: locks))
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks) else {
            return XCTFail("a crash never leaves a folder that won't open")
        }
        withExtendedLifetime(lock) {}
    }

    func testTheOwnerIsFoundWhenItWritesItsIdLate() throws {
        let root = scratch.appendingPathComponent("data")
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks) else { return XCTFail() }
        // The owner's id not written yet, as just after it took the lock.
        let descriptor = open(InstanceLock.file(for: root, in: locks).path, O_RDWR)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }
        XCTAssertEqual(ftruncate(descriptor, 0), 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(300)) {
            let text = "\(getpid())\n"
            _ = text.withCString { pwrite(descriptor, $0, strlen($0), 0) }
        }
        guard case .alreadyRunning(let pid) = try InstanceLock.claim(root: root, in: locks) else {
            return XCTFail("a held lock stays held while its owner's id comes")
        }
        XCTAssertEqual(pid, getpid())
        withExtendedLifetime(lock) {}
    }

    // MARK: - another process

    /// Another Lun, as far as the lock goes: a process that takes the lock
    /// on `file` and writes its id in it, as Lun does, until it is told to
    /// go. Real, because a lock of this process's own can't show what one
    /// Lun sees of another. Nil when somebody else has the lock.
    private final class Other {
        let process = Process()
        private let stop = Pipe()
        var pid: pid_t { process.processIdentifier }

        init?(holding file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let said = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = ["-e", """
            use Fcntl qw(:DEFAULT :flock);
            $| = 1;
            sysopen(my $f, $ARGV[0], O_RDWR | O_CREAT) or exit 2;
            unless (flock($f, LOCK_EX | LOCK_NB)) { print "taken\\n"; exit 1; }
            truncate($f, 0);
            syswrite($f, "$$\\n");
            print "held\\n";
            <STDIN>;
            """, file.path]
            process.standardInput = stop
            process.standardOutput = said
            try process.run()
            let answer = String(decoding: said.fileHandleForReading.availableData, as: UTF8.self)
            guard answer == "held\n" else {
                process.waitUntilExit()
                return nil
            }
        }

        func go() {
            guard process.isRunning else { return }
            try? stop.fileHandleForWriting.close()
            process.waitUntilExit()
        }
        deinit { go() }
    }

    /// Where Luns up to 0.6.14 have their locks (earlierDirectory).
    private var old: URL { scratch.appendingPathComponent("old", isDirectory: true) }

    func testALunFromBeforeTheLocksMovedIsSeen() throws {
        let root = scratch.appendingPathComponent("data")
        let other = try XCTUnwrap(Other(holding: InstanceLock.file(for: root, in: old)))
        guard case .alreadyRunning(let pid) = try InstanceLock.claim(root: root, in: locks, earlier: old) else {
            return XCTFail("an old Lun has the folder, though only at the old path")
        }
        XCTAssertEqual(pid, other.pid, "it is told which Lun to bring forward")
        // And the new path was let go again: the Lun that stops holds nothing.
        // Not named: a name keeps it until this test ends, ahead of the last claim.
        guard case .owner = try InstanceLock.claim(root: root, in: locks) else {
            return XCTFail("a Lun that didn't get the folder leaves no lock behind")
        }
        other.go()
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks, earlier: old) else {
            return XCTFail("the folder is free once the old Lun has quit")
        }
        withExtendedLifetime(lock) {}
    }

    func testALunFromBeforeTheLocksMovedSeesThisOne() throws {
        let root = scratch.appendingPathComponent("data")
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks, earlier: old) else {
            return XCTFail("nobody has either path")
        }
        let file = InstanceLock.file(for: root, in: old)
        XCTAssertNil(try Other(holding: file), "an old Lun, which looks at the old path only, finds it held")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "\(getpid())\n", "and by whom")
        XCTAssertNil(try Other(holding: InstanceLock.file(for: root, in: locks)), "and so does a new one")
        withExtendedLifetime(lock) {}
    }

    /// The old path held by this very run, and the old path being the new
    /// one by another name: neither is another Lun.
    func testItsOwnLockAtTheOldPathIsNotAnotherLun() throws {
        let root = scratch.appendingPathComponent("data")
        guard case .owner(let before) = try InstanceLock.claim(root: root, in: old) else { return XCTFail() }
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks, earlier: old) else {
            return XCTFail("its own lock at the old path must not stop it")
        }
        withExtendedLifetime((before, lock)) {}

        let other = scratch.appendingPathComponent("other")
        let link = scratch.appendingPathComponent("locks by another name")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: locks)
        guard case .owner(let both) = try InstanceLock.claim(root: other, in: locks, earlier: link) else {
            return XCTFail("one file by two paths is one lock")
        }
        XCTAssertEqual(both.recheck(), .kept)
    }

    /// A place that can't be locked at all (a volume with no flock, a file
    /// where the folder should be) leaves the other to do it; with neither,
    /// it says so, and Lun opens anyway (hold).
    func testAPlaceThatCantBeLockedLeavesTheOther() throws {
        let root = scratch.appendingPathComponent("data")
        let blocked = scratch.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: blocked, earlier: old) else { return XCTFail() }
        XCTAssertNil(try Other(holding: InstanceLock.file(for: root, in: old)))
        withExtendedLifetime(lock) {}
        XCTAssertThrowsError(try InstanceLock.claim(root: root, in: blocked, earlier: blocked))
    }

    // MARK: - looked at every hour

    func testALockWhoseFileWasDeletedIsTakenAgain() throws {
        let root = scratch.appendingPathComponent("data")
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks, earlier: old) else { return XCTFail() }
        XCTAssertEqual(lock.recheck(), .kept, "nothing has happened to it")
        // Both, and the old one with its folder, as macOS's nightly clearing
        // of the temporary folder leaves it.
        try FileManager.default.removeItem(at: InstanceLock.file(for: root, in: locks))
        try FileManager.default.removeItem(at: old)
        XCTAssertEqual(lock.recheck(), .takenAgain)
        XCTAssertEqual(lock.recheck(), .kept, "once is enough")
        guard case .alreadyRunning(let pid) = try InstanceLock.claim(root: root, in: locks) else {
            return XCTFail("a second Lun finds the lock again")
        }
        XCTAssertEqual(pid, getpid())
        XCTAssertNil(try Other(holding: InstanceLock.file(for: root, in: old)), "and so does an old one")
    }

    /// Another file at the path that nobody holds, as a folder put back from
    /// a backup leaves it.
    func testALockWhoseFileWasReplacedIsTakenAgain() throws {
        let root = scratch.appendingPathComponent("data")
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks) else { return XCTFail() }
        let file = InstanceLock.file(for: root, in: locks)
        try Data("99999999\n".utf8).write(to: file, options: .atomic)
        XCTAssertEqual(lock.recheck(), .takenAgain)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "\(getpid())\n")
        XCTAssertNil(try Other(holding: file))
    }

    /// The file gone, and another Lun there first: this one goes on, takes
    /// nothing from it, and has the lock again once the other has quit.
    func testALockAnotherLunHasByThenIsLeftToIt() throws {
        let root = scratch.appendingPathComponent("data")
        guard case .owner(let lock) = try InstanceLock.claim(root: root, in: locks) else { return XCTFail() }
        let file = InstanceLock.file(for: root, in: locks)
        try FileManager.default.removeItem(at: file)
        let other = try XCTUnwrap(Other(holding: file), "the next Lun makes a new file, and has it")
        XCTAssertEqual(lock.recheck(), .lost(other.pid))
        XCTAssertEqual(lock.recheck(), .lost(other.pid), "an hour later too")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "\(other.pid)\n", "its file is as it left it")
        other.go()
        XCTAssertEqual(lock.recheck(), .takenAgain)
        XCTAssertNil(try Other(holding: file), "and a third finds it held")
    }

    // MARK: - where

    func testTheLocksAreWhereNothingClearsOrListsThem() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path
        let place = InstanceLock.directory.path
        XCTAssertTrue(place.hasPrefix(support + "/"), "on the home volume, whatever folder is asked for")
        XCTAssertFalse(place.hasPrefix(support + "/Lun/"), "not among what Lun keeps for its user")
        XCTAssertFalse(place.contains("/Lun ("), "nor in what the test worlds' scripts take for a world")
        XCTAssertFalse(place.hasPrefix(FileManager.default.temporaryDirectory.path))
    }

    func testWhoHoldsTheLock() {
        XCTAssertTrue(Store.holdsLock(testing: false, named: false), "the browser people use")
        XCTAssertTrue(Store.holdsLock(testing: false, named: true))
        XCTAssertTrue(Store.holdsLock(testing: true, named: true), "a folder named on purpose, even in a test")
        XCTAssertFalse(Store.holdsLock(testing: true, named: false), "a test world's probes start their own")
    }
}
