import Foundation
import XCTest
@testable import Search

@available(macOS 15.4, *)
final class ExtensionWorkerLinkTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("worker-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func package(worker: String, version: Int = 3, background: [String: Any] = [:]) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["manifest_version": version, "name": "Made Up", "version": "1.0",
                                       "background": background.merging(["service_worker": worker]) { _, new in new }]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        return folder
    }

    /// A background that makes keys and opens a database runs as a page,
    /// where WebKit can store a CryptoKey (#1384); any other stays what it
    /// was written to be, and preparing again changes nothing.
    func testOnlyABackgroundThatStoresKeysRunsAsAPage() throws {
        let worker = "worker.js", keys = "indexedDB.open('made up'); crypto.subtle.generateKey({});\n"
        let shim = ExtensionShims.file, entry = ExtensionShims.backgroundEntry
        let cases: [(name: String, version: Int, background: [String: Any], source: String, scripts: [String]?)] = [
            ("classic", 3, [:], keys, [shim, worker]),
            ("module", 3, ["type": "module"], keys, [shim, entry]),
            ("a database alone", 3, [:], "indexedDB.open('made up');", nil),
            ("keys alone", 3, [:], "crypto.subtle.generateKey({});", nil),
            ("a digest isn't a key", 3, [:], "indexedDB.open('made up'); crypto.subtle.digest('SHA-256', x);", nil),
            ("a worker's own event", 3, [:], keys + "self.addEventListener('activate', () => {});", nil),
            ("a worker's own method", 3, [:], keys + "self.skipWaiting();", nil),
            ("imported scripts", 3, [:], keys + "importScripts('more.js');", nil),
            ("asks for a worker", 3, ["preferred_environment": ["service_worker"]], keys, nil),
            ("has a page", 3, ["page": "background.html"], keys, nil),
            ("has scripts of its own", 3, ["scripts": ["own.js"]], keys, [shim, "own.js"]),
            ("Manifest V2", 2, [:], keys, nil),
        ]
        for (name, version, background, source, scripts) in cases {
            let folder = try package(worker: worker, version: version, background: background)
            try source.write(to: folder.appendingPathComponent(worker), atomically: true, encoding: .utf8)
            for generation in [0, 1] {
                try ExtensionShims.prepare(folder, fresh: generation == 0, workerGeneration: generation)
                let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json"))) as? [String: Any])
                let prepared = try XCTUnwrap(manifest["background"] as? [String: Any])
                XCTAssertEqual(prepared["scripts"] as? [String], scripts, name)
                XCTAssertEqual(prepared["service_worker"] as? String, worker, name)
            }
        }
    }

    /// The module's entry checks that it is the background before any of the
    /// extension's own code, in a module nothing else on the page imports.
    func testAModuleBackgroundChecksWhereItRunsFirst() throws {
        let folder = try package(worker: "/js/worker.js", background: ["type": "module"])
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("js"), withIntermediateDirectories: true)
        try "indexedDB.open('made up'); crypto.subtle.importKey();\n".write(to: folder.appendingPathComponent("js/worker.js"), atomically: true, encoding: .utf8)
        try ExtensionShims.prepare(folder, fresh: true)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(ExtensionShims.backgroundEntry), encoding: .utf8),
                       "import \"/\(ExtensionShims.backgroundGuard)\";\nimport \"/js/worker.js\";\n")
        let check = try String(contentsOf: folder.appendingPathComponent(ExtensionShims.backgroundGuard), encoding: .utf8)
        XCTAssertTrue(check.contains("getBackgroundPage() === globalThis") && check.contains("throw"))
    }

    func testWorkerLinkInsidePackageBecomesShimmedCopy() throws {
        let folder = try package(worker: "background-143.js")
        try "console.log('made up worker');\n".write(to: folder.appendingPathComponent("background.js"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("background-143.js").path, withDestinationPath: "background.js")

        try ExtensionShims.prepare(folder, fresh: true)

        let worker = folder.appendingPathComponent("background-143.js")
        XCTAssertEqual(try worker.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink, false)
        let source = try String(contentsOf: worker, encoding: .utf8)
        XCTAssertTrue(source.hasPrefix(ExtensionShims.marker))
        XCTAssertTrue(source.hasSuffix("console.log('made up worker');\n"))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("background.js"), encoding: .utf8), "console.log('made up worker');\n")
    }

    func testWorkerUnderLinkedFolderOutsidePackageIsLeftAlone() throws {
        let outside = root.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let bystander = outside.appendingPathComponent("bg.js")
        try "made up bystander\n".write(to: bystander, atomically: true, encoding: .utf8)
        let decoy = outside.appendingPathComponent("decoy.js")
        try "made up decoy\n".write(to: decoy, atomically: true, encoding: .utf8)

        let folder = try package(worker: "sub/bg.js")
        try "made up target\n".write(to: folder.appendingPathComponent("real.js"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: bystander)
        try FileManager.default.createSymbolicLink(atPath: bystander.path, withDestinationPath: folder.appendingPathComponent("real.js").path)
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("sub").path, withDestinationPath: outside.path)

        try ExtensionShims.prepare(folder, fresh: true)

        XCTAssertEqual(try bystander.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink, true)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: bystander.path), folder.appendingPathComponent("real.js").path)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("real.js"), encoding: .utf8), "made up target\n")
        XCTAssertEqual(try String(contentsOf: decoy, encoding: .utf8), "made up decoy\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path).sorted(), ["bg.js", "decoy.js"])
    }
}
