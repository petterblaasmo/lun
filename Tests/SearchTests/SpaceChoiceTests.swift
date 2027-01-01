import XCTest
@testable import Search

/// Which space an agent's live tab is for (SpaceChoice).
final class SpaceChoiceTests: XCTestCase {
    private func signs(_ name: String, _ change: (inout SpaceSigns) -> Void = { _ in }) -> SpaceSigns {
        var signs = SpaceSigns(id: UUID(), name: name)
        change(&signs)
        return signs
    }

    private func picked(_ all: [SpaceSigns]) -> String? { SpaceChoice.pick(all)?.space.name }

    func testEachSignCountsBeforeTheNext() {
        XCTAssertNil(SpaceChoice.pick([]))
        // Nothing known: the one on screen, as it always was.
        XCTAssertEqual(picked([signs("Work"), signs("Personal") { $0.front = true }]), "Personal")
        XCTAssertEqual(picked([signs("Work") { $0.project = true }, signs("Personal") { $0.front = true }]), "Work")
        XCTAssertEqual(picked([signs("Work") { $0.visits = 9 }, signs("Personal") { $0.project = true; $0.front = true }]), "Work")
        XCTAssertEqual(picked([signs("Work") { $0.signedIn = 2 }, signs("Personal") { $0.signedIn = 1; $0.visits = 99; $0.front = true }]), "Work")
        XCTAssertEqual(picked([signs("Work") { $0.open = 2; $0.signedIn = 1 }, signs("Personal") { $0.open = 1; $0.signedIn = 2 }]), "Work")
        XCTAssertEqual(picked([signs("Work") { $0.signedIn = 2 }, signs("Personal") { $0.open = 2; $0.visits = 9; $0.front = true }]), "Work",
                       "a page open where you are signed out says nothing")
        XCTAssertEqual(picked([signs("Work") { $0.account = true }, signs("Personal") { $0.open = 2; $0.signedIn = 2 }]), "Work")
        XCTAssertEqual(picked([signs("Work") { $0.named = true }, signs("Personal") { $0.open = 2; $0.signedIn = 2 }]), "Work")
        XCTAssertEqual(picked([signs("Work") { $0.rule = true }, signs("Personal") { $0.named = true }]), "Work", "yours before the agent's")
        XCTAssertEqual(picked([signs("Work") { $0.account = true }, signs("Personal") { $0.named = true; $0.rule = true }]), "Work",
                       "the account it was told to use before anything")
    }

    func testATieGoesOnToWhatIsNext() {
        // Signed in to both: where you go more.
        XCTAssertEqual(picked([signs("Work") { $0.signedIn = 2; $0.visits = 40 },
                               signs("Personal") { $0.signedIn = 2; $0.visits = 3; $0.front = true }]), "Work")
        // About as often in both says nothing: the project's.
        XCTAssertEqual(picked([signs("Work") { $0.signedIn = 2; $0.visits = 40 },
                               signs("Personal") { $0.signedIn = 2; $0.visits = 30; $0.project = true }]), "Personal")
    }

    func testOthersItCouldBeAreNamed() throws {
        let choice = try XCTUnwrap(SpaceChoice.pick([
            signs("Work") { $0.open = 1; $0.signedIn = 2 }, signs("Personal") { $0.signedIn = 2; $0.front = true }, signs("Test"),
        ]))
        XCTAssertEqual(choice.space.name, "Work")
        XCTAssertEqual(choice.others.map(\.name), ["Personal"], "Test knows nothing of it")
        let said = choice.said
        XCTAssertEqual(said["space"] as? String, "Work")
        XCTAssertEqual(said["spaceWhy"] as? String, "the site is open or pinned here")
        XCTAssertNotNil(said["spaceHint"])
        let sure = try XCTUnwrap(SpaceChoice.pick([signs("Work") { $0.signedIn = 2 }, signs("Personal") { $0.signedIn = 1 }]))
        XCTAssertEqual(sure.others, [], "a visitor's session beside a sign-in is no rival")
        XCTAssertNil(sure.said["spaceHint"])
    }

    func testWhatASignInsCookiesLookLike() {
        func level(_ cookies: (String, Bool, Int)...) -> Int { SpaceChoice.signedIn(cookies.map { (name: $0.0, httpOnly: $0.1, length: $0.2) }) }
        XCTAssertEqual(level(), 0)
        XCTAssertEqual(level(("_ga", false, 27), ("csrftoken", true, 64), ("__cf_bm", true, 90), ("cookieconsent_status", false, 12)), 0)
        // GitHub signed out, then in.
        XCTAssertEqual(level(("_gh_sess", true, 300), ("logged_in", true, 2)), 1)
        XCTAssertEqual(level(("_gh_sess", true, 300), ("user_session", true, 48)), 2)
        XCTAssertEqual(level(("sb-abc-auth-token.0", false, 3000)), 2)
        XCTAssertEqual(level(("__Secure-1PSID", true, 150)), 2)
        XCTAssertEqual(level(("c_user", false, 15)), 2)
        XCTAssertEqual(level(("PHPSESSID", true, 26)), 1)
        XCTAssertEqual(level(("sessionStart", false, 13)), 0, "a page's own")
    }

    func testHowNearAPageIs() throws {
        func near(_ page: String, _ url: String) throws -> Int {
            SpaceChoice.near(URL(string: page), try XCTUnwrap(URL(string: url)))
        }
        XCTAssertEqual(try near("https://github.com/acme/app/pulls", "https://github.com/acme/site"), 2)
        XCTAssertEqual(try near("https://github.com/me", "https://github.com/acme/site"), 1)
        XCTAssertEqual(try near("https://www.notion.so/", "https://notion.so"), 1)
        XCTAssertEqual(try near("https://evilgithub.com/acme", "https://github.com/acme"), 0)
        XCTAssertEqual(try near("http://localhost:3000/", "http://localhost:4000/"), 0, "another server")
        XCTAssertEqual(SpaceChoice.near(nil, try XCTUnwrap(URL(string: "https://a.com"))), 0)
    }

    func testAnAccountInATitle() {
        XCTAssertTrue(SpaceChoice.shows("Inbox (3) - Ada@Example.com - Example Mail", "ada@example.com"))
        XCTAssertFalse(SpaceChoice.shows("Inbox", "ada@example.com"))
        XCTAssertFalse(SpaceChoice.shows("A page", "a"), "too little to go by")
    }

    func testWhatAnAgentNamedIsKeptPerProjectAndSite() throws {
        var memory = SpaceChoice.Memory()
        let (work, home) = (UUID(), UUID())
        memory.keep(work, project: "/p/one", site: "github.com")
        memory.keep(home, project: "/p/two", site: "github.com")
        memory.keep(home, project: "/p/one", site: nil)
        XCTAssertEqual(memory.space(project: "/p/one", site: "github.com"), work)
        XCTAssertEqual(memory.space(project: "/p/two", site: "github.com"), home)
        XCTAssertEqual(memory.space(project: "/p/one", site: nil), home)
        XCTAssertNil(memory.space(project: "/p/one", site: "notion.so"))
        memory.keep(home, project: "/p/one", site: "github.com")
        XCTAssertEqual(memory.space(project: "/p/one", site: "github.com"), home, "the newest said")
        let kept = try XCTUnwrap(String(data: JSONEncoder().encode(memory), encoding: .utf8))
        XCTAssertFalse(kept.contains("github") || kept.contains("one"), "no list of where an agent went")
        for index in 0..<400 { memory.keep(work, project: "/p/\(index)", site: nil) }
        XCTAssertEqual(memory.entries.count, SpaceChoice.Memory.most)
    }

    func testAfterASignInPageTheNextIsAnyThatMayBeSignedIn() {
        let stale = SpaceSigns(id: UUID(), name: "Personal", open: 2, signedIn: 2)
        let session = SpaceSigns(id: UUID(), name: "Work", signedIn: 1)
        let visited = SpaceSigns(id: UUID(), name: "Old", visits: 9)
        let account = SpaceSigns(id: UUID(), name: "Client", account: true)
        let all = [stale, session, visited, account]
        XCTAssertFalse(SpaceChoice.pick(all)?.space.name == "Old")
        XCTAssertEqual(SpaceChoice.next(after: stale.id, among: all).map(\.name), ["Client", "Work"])
    }
}
