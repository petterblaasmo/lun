import XCTest
@testable import Search

/// A coding agent past a sign-in page (AgentSignIn): which saved account,
/// where it may be filled, and that what it is answered never holds it.
@MainActor
final class AgentSignInTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTheOnlyAccount() {
        XCTAssertEqual(AgentSignIn.pick(["ada@example.com"], account: nil), .one(0))
        XCTAssertEqual(AgentSignIn.pick([], account: "ada"), .none)
    }

    func testSeveralAccountsAreAskedFor() {
        let users = ["ada@example.com", "grace@work.example", "ada@work.example"]
        XCTAssertEqual(AgentSignIn.pick(users, account: nil), .which)
        XCTAssertEqual(AgentSignIn.pick(users, account: " Grace@Work.example "), .one(1))
        XCTAssertEqual(AgentSignIn.pick(users, account: "grace"), .one(1))
        XCTAssertEqual(AgentSignIn.pick(users, account: "ada"), .which, "two are called that")
        XCTAssertEqual(AgentSignIn.pick(["ada@example.com"], account: "grace"), .which, "never another account than the one named")
    }

    func testOnlyOverHTTPSAndNotOnThisMac() {
        XCTAssertTrue(AgentSignIn.may(URL(string: "https://example.com/login")))
        XCTAssertFalse(AgentSignIn.may(URL(string: "http://example.com/login")))
        XCTAssertFalse(AgentSignIn.may(URL(string: "http://localhost:3000/login")))
        XCTAssertFalse(AgentSignIn.may(URL(string: "https://localhost:3000/login")))
        XCTAssertFalse(AgentSignIn.may(nil))
    }

    func testAddressesThatSayTheyAreASignIn() {
        for address in ["https://example.com/login?next=/", "https://login.example.com/", "https://example.com/users/sign_in",
                        "https://accounts.example.com/v3/signin/identifier", "https://example.com/wp-login.php", "https://example.com/Sign-In"] {
            XCTAssertTrue(AgentSignIn.named(URL(string: address)), address)
        }
        for address in ["https://example.com/", "https://example.com/blog/login-pages-that-work", "https://example.com/catalog/in",
                        "https://example.com/?from=login"] {
            XCTAssertFalse(AgentSignIn.named(URL(string: address)), address)
        }
    }

    func testThePasswordIsTakenOutOfAnswers() throws {
        let secret = "h&mmer time/9"
        let answer: [String: Any] = [
            "outline": "Your password is \(secret), ada", "png": secret, "n": 3,
            "tabs": [["url": "https://example.com/?p=h%26mmer%20time%2F9&q=h%26mmer+time%2F9"]],
        ]
        let out = AgentSignIn.without([secret], in: answer)
        XCTAssertEqual(out["outline"] as? String, "Your password is ••••, ada")
        XCTAssertEqual((out["tabs"] as? [[String: Any]])?.first?["url"] as? String, "https://example.com/?p=••••&q=••••")
        XCTAssertEqual(out["png"] as? String, secret, "a picture is left as it is")
        XCTAssertEqual(out["n"] as? Int, 3)
        XCTAssertEqual(AgentSignIn.without(["abc"], in: ["a": "abcd"])["a"] as? String, "abcd", "too short to take out")
    }

    func testAnAgentsOwnFolder() throws {
        let downloads = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: downloads) }
        let folder = try XCTUnwrap(AgentFiles.own("../Claude: Code", in: downloads, make: false))
        XCTAssertEqual(folder.path, downloads.path + "/Lun Agents/Claude Code")
        XCTAssertFalse(FileManager.default.fileExists(atPath: downloads.path), "not before there is a file")
        XCTAssertNotNil(AgentFiles.own("../Claude: Code", in: downloads, make: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(AgentFiles.name("///"), "Agent")
    }
}
