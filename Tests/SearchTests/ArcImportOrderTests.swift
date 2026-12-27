import AppKit
import XCTest
@testable import Search

/// Arc's pinned list brought in with Pinned rows and Folders in pinned rows
/// on comes out in Arc's order: its loose pages before, between and after
/// its folders where Arc has them, not every folder first (#1152).
@MainActor
final class ArcImportOrderTests: XCTestCase {
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for browser in browsers {
            PinFolders.set(browser.spaceID, [], from: nil)
            Pins.set(browser.spaceID, [], from: browser)
            browser.pinsChanged(in: browser.spaceID)
            browser.closeAll()
            Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
        }
        restore?()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testFoldersStandAmongTheLoosePagesAsInArc() throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let previous = (prefs.usesSpaces, prefs.listsPins, prefs.pinFolders, prefs.sharesPins)
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let previousSpaces = browser.spaces
        restore = {
            (prefs.usesSpaces, prefs.listsPins, prefs.pinFolders, prefs.sharesPins) = previous
            Spaces.write(previousSpaces, profile: browser.profileID)
        }
        prefs.usesSpaces = false
        prefs.listsPins = true
        prefs.pinFolders = true
        prefs.sharesPins = false
        PinFolders.set(browser.spaceID, [], from: nil)
        Pins.set(browser.spaceID, [], from: browser)
        browser.pinsChanged(in: browser.spaceID)

        // Rows the space already had: one of them a page Arc has too.
        for name in ["Mine", "Swifty"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: try XCTUnwrap(URL(string: "https://\(name.lowercased()).example/")), title: name)
            browser.pin(tab, listed: true)
        }

        func page(_ name: String) -> ArcSidebar.Node {
            .item(.init(title: name, url: URL(string: "https://\(name.lowercased()).example/")!))
        }
        func folder(_ name: String, _ items: [ArcSidebar.Node]) -> ArcSidebar.Node {
            .folder(.init(title: name, items: items))
        }
        let pinned = [
            page("HyloNew"), page("Swifty"),
            folder("PullRequests", [page("PR1"), page("PR2"), page("PR3")]),
            page("Swift"), page("HyloOld"),
            folder("Solvers", [page("Z3"), folder("Theory", [page("SMT")])]),
            folder("Parsers", [page("Memo"), page("TreeSitter")]),
        ]
        browser.takeArc(ArcSidebar(favorites: [], spaces: [
            .init(name: "Hylo", symbol: "lightbulb", profile: "Default", pinned: pinned),
        ]))

        let rows = Pins.defs(browser.spaceID).filter { $0.listed == true }
        let folders = PinFolders.folders(browser.spaceID)
        let titles = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) })
        let drawn = PinTree.lines(pins: rows.map { ($0.id, $0.folder) }, folders: folders).map { line -> String in
            let indent = String(repeating: "  ", count: line.depth)
            switch line {
            case .folder(let folder, _): return indent + folder.name + "/"
            case .pin(let id, _): return indent + (titles[id] ?? "?")
            case .item: return "?"
            }
        }
        let arcs = [
            "Mine", "Swifty", "HyloNew",
            "PullRequests/", "  PR1", "  PR2", "  PR3",
            "Swift", "HyloOld",
            "Solvers/", "  Z3", "  Theory/", "    SMT",
            "Parsers/", "  Memo", "  TreeSitter",
        ]
        XCTAssertEqual(drawn, arcs)

        // So does the column, which has tabs for the pins: the files alone
        // had it right while every folder was drawn above the loose pages.
        func column(_ row: [Search.Tab]) -> [String] {
            Browser.pinRowLines(row.filter(\.listed), folders: folders, showing: nil).map { line in
                switch line {
                case .folder(let folder, let depth): String(repeating: "  ", count: depth) + folder.name + "/"
                case .pin(let tab, let depth): String(repeating: "  ", count: depth) + (tab.pinID.flatMap { titles[$0] } ?? "?")
                case .item: "?"
                }
            }
        }
        // (Not listedPins, which has none while the tabs are across the top.)
        XCTAssertEqual(column(browser.tabs.filter { $0.pin != nil }), arcs)
        // And at the next launch, with new tabs for the same pins.
        let next = browser.reconcilePins([], space: browser.spaceID)
        XCTAssertEqual(column(next), arcs)
        XCTAssertEqual(next.filter(\.listed).compactMap { $0.pinID.flatMap { titles[$0] } },
                       arcs.filter { !$0.hasSuffix("/") }.map { $0.trimmingCharacters(in: .whitespaces) }, "the row in the order drawn")
        for tab in next { tab.close() }
        // Arc's Swifty, already a row here, made no pin: no folder keeps it.
        let ids = Set(rows.map(\.id))
        XCTAssertTrue(folders.allSatisfy { ($0.pinsAbove ?? []).allSatisfy(ids.contains) }, "\(folders)")
    }
}
