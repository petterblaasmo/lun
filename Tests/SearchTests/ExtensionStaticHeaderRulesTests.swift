import XCTest
@testable import Search

/// The header rules a manifest's rulesets declare, handed over with the
/// extension's own fetches the browser sends (#864): iCloud Hide My Email's
/// rules.json sets Origin on its call to iCloud.
@available(macOS 15.4, *)
final class ExtensionStaticHeaderRulesTests: XCTestCase {
    private func rule(_ id: Int, _ type: String, headers: Bool = false) -> [String: Any] {
        var action: [String: Any] = ["type": type]
        if headers { action["requestHeaders"] = [["header": "Origin", "operation": "set", "value": "https://www.icloud.com"]] }
        return ["id": id, "action": action, "condition": ["urlFilter": "||icloud.com/", "resourceTypes": ["xmlhttprequest"]]]
    }

    func testEachRulesetGivesItsHeaderRulesAndTheAllowsBesideThem() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("search-static-headers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let write = { (name: String, rules: [[String: Any]]) in
            try JSONSerialization.data(withJSONObject: rules).write(to: folder.appendingPathComponent(name))
        }
        try write("rules.json", [rule(1, "modifyHeaders", headers: true), rule(2, "allow"), rule(3, "block")])
        // Allow rules alone change no header: nothing to hand over.
        try write("allow.json", [rule(1, "allow"), rule(2, "block")])
        try write("off.json", [rule(7, "modifyHeaders", headers: true)])
        let manifest: [String: Any] = ["declarative_net_request": ["rule_resources": [
            ["id": "main", "enabled": true, "path": "rules.json"],
            ["id": "allows", "enabled": true, "path": "allow.json"],
            ["id": "later", "enabled": false, "path": "/off.json"],
            ["id": "outside", "enabled": true, "path": "../outside.json"],
        ]]]

        let sets = ExtensionShims.staticHeaderRules(manifest, in: folder)
        XCTAssertEqual(Set(sets.keys), ["main", "later"], "every ruleset with header rules, enabled or not; the shim keeps the enabled ones")
        XCTAssertEqual(sets["main"]?.compactMap { $0["id"] as? Int }, [1, 2], "the header rule and the allow that can outrank it, not the block")
        XCTAssertEqual(sets["later"]?.compactMap { $0["id"] as? Int }, [7])
    }

    func testNoRulesetsNoRules() {
        XCTAssertTrue(ExtensionShims.staticHeaderRules(["manifest_version": 3], in: FileManager.default.temporaryDirectory).isEmpty)
    }
}
