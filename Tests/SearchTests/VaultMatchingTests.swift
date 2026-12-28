import XCTest
@testable import Search

/// Unlike VaultAndUpdaterTests, this one does touch the keychain, under the
/// label a test run keeps for itself, and forgets what it saved.
final class VaultMatchingTests: XCTestCase {
    func testTheHostsOwnAccountsComeBeforeTheSites() throws {
        let own = "admin.vault-test.example", qa = "admin-qa.vault-test.example", other = "accounts.vault-test.example"
        defer { [own, qa].forEach { _ = Vault.forget(host: $0, user: "ada") } }
        guard Vault.save(host: own, user: "ada", password: "x"), Vault.save(host: qa, user: "ada", password: "x") else {
            throw XCTSkip("no keychain here")
        }
        XCTAssertEqual(Vault.kept(matching: own).map(\.host), [own, qa], "its own first, the site's after")
        XCTAssertEqual(Vault.kept(matching: qa).map(\.host), [qa, own])
        XCTAssertEqual(Vault.kept(matching: own, wide: false).map(\.host), [own])
        XCTAssertEqual(Set(Vault.kept(matching: other).map(\.host)), [own, qa], "no account of its own: the site's")
        XCTAssertTrue(Vault.kept(matching: other, wide: false).isEmpty)
    }

    /// Marked used: the time alone, the password as it was, where it was
    /// kept from as it was unless said; and one forgotten doesn't come back.
    func testMarkingALoginUsedWritesOnlyTheTime() throws {
        let host = "used.vault-test.example"
        defer { ["ada", "bo"].forEach { _ = Vault.forget(host: host, user: $0) } }
        guard Vault.save(host: host, user: "ada", password: "made-up", used: Date(timeIntervalSince1970: 200)),
              Vault.save(host: host, user: "bo", password: "made-up-2", used: Date(timeIntervalSince1970: 100))
        else { throw XCTSkip("no keychain here") }
        XCTAssertEqual(Vault.kept(matching: host).map(\.user), ["ada", "bo"])
        let bo = try XCTUnwrap(Vault.kept(for: host).first { $0.user == "bo" })
        XCTAssertTrue(Vault.touch(bo))
        XCTAssertEqual(Vault.kept(matching: host).map(\.user), ["bo", "ada"], "the one used, first")
        XCTAssertTrue(Vault.secret(of: bo) == "made-up-2", "its password as it was")
        XCTAssertEqual(Vault.kept(for: host).first { $0.user == "bo" }?.clear, false)
        XCTAssertTrue(Vault.touch(bo, clear: true))
        XCTAssertEqual(Vault.kept(for: host).first { $0.user == "bo" }?.clear, true, "used on a page in the clear")

        XCTAssertTrue(Vault.forget(host: host, user: "bo"))
        XCTAssertFalse(Vault.touch(bo), "forgotten meanwhile: nothing to mark")
        XCTAssertEqual(Vault.kept(for: host).map(\.user), ["ada"], "and it stays forgotten")
    }
}
