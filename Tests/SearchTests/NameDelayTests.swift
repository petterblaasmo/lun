import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A name comes up after half a second: the key SearchApp registers is the
/// one AppKit's tooltips and SwiftUI's `.help` read.
///
/// Both read it once a process, so each case is a process of its own: this
/// bundle's `testAsTheMacReadsIt`, started with the defaults to register.
@MainActor
final class NameDelayTests: XCTestCase {
    /// How long each waits, in seconds. Nil: a macOS that keeps it elsewhere.
    private struct Waits: Codable, Equatable {
        var appKit: Double?
        var swiftUI: Double?
    }

    func testNamesComeUpAfterHalfASecond() throws {
        let waits = try run(SearchApp.nameDelay)
        guard waits.appKit != nil || waits.swiftUI != nil else { throw XCTSkip("This macOS keeps the wait elsewhere") }
        if let wait = waits.appKit { XCTAssertEqual(wait, 0.5, accuracy: 0.001) }
        if let wait = waits.swiftUI { XCTAssertEqual(wait, 0.5, accuracy: 0.001, "SwiftUI's .help has a wait of its own") }
    }

    private func run(_ defaults: [String: Int]) throws -> Waits {
        let runner = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        try XCTSkipUnless(runner.lastPathComponent == "xctest", "Needs the xctest runner to start a second process")
        let answer = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: answer) }
        let given = String(decoding: try JSONEncoder().encode(defaults), as: UTF8.self)
        let child = Process()
        child.executableURL = runner
        child.arguments = ["-XCTest", "SearchTests.NameDelayTests/testAsTheMacReadsIt", Bundle(for: Self.self).bundlePath]
        child.environment = ProcessInfo.processInfo.environment.merging(
            ["NAME_DELAY_DEFAULTS": given, "NAME_DELAY_ANSWER": answer.path]) { $1 }
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        child.waitUntilExit()
        return try JSONDecoder().decode(Waits.self, from: Data(contentsOf: answer))
    }

    /// Not a test of its own: the process `run` starts.
    func testAsTheMacReadsIt() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let given = environment["NAME_DELAY_DEFAULTS"], let answer = environment["NAME_DELAY_ANSWER"] else {
            throw XCTSkip("Only as the process NameDelayTests starts")
        }
        UserDefaults.standard.register(defaults: try JSONDecoder().decode([String: Int].self, from: Data(given.utf8)))
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let manager = (NSClassFromString("NSToolTipManager") as? NSObject.Type)?.init()
        // Never ordered in: a name on a view is enough for SwiftUI to watch it.
        let host = NSHostingView(rootView: Text("A").frame(width: 100, height: 40).help("A name"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let watcher = host.trackingAreas.lazy.compactMap { $0.owner as? NSObject }
            .first { Self.seconds("_displayToolTipDelay", of: $0) != nil }

        let waits = Waits(appKit: manager.flatMap { Self.seconds("_toolTipDelay", of: $0) },
                          swiftUI: watcher.flatMap { Self.seconds("_displayToolTipDelay", of: $0) })
        try JSONEncoder().encode(waits).write(to: URL(fileURLWithPath: answer))
    }

    /// One of its own Doubles, by name; nil when it has none of that name.
    private static func seconds(_ name: String, of object: NSObject) -> Double? {
        guard let variable = class_getInstanceVariable(type(of: object), name),
              let kind = ivar_getTypeEncoding(variable), String(cString: kind) == "d" else { return nil }
        return Unmanaged.passUnretained(object).toOpaque().advanced(by: ivar_getOffset(variable))
            .assumingMemoryBound(to: Double.self).pointee
    }
}
