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

    func testWhoHoldsTheLock() {
        XCTAssertTrue(Store.holdsLock(testing: false, named: false), "the browser people use")
        XCTAssertTrue(Store.holdsLock(testing: false, named: true))
        XCTAssertTrue(Store.holdsLock(testing: true, named: true), "a folder named on purpose, even in a test")
        XCTAssertFalse(Store.holdsLock(testing: true, named: false), "a test world's probes start their own")
    }
}
