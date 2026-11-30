import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Settings › Send links to a space with a rule of each kind, a rule open
/// to be changed in place, and the offer a moved tab makes, drawn off any
/// screen in light and dark. LUN_PICTURES keeps the pictures.
@MainActor
final class LinkRulesDrawnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func picture(_ view: some View, dark: Bool, name: String, width: CGFloat? = 600) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: width == nil, vertical: false).padding(16).background(Palette.ground))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    func testTheRulesTheEditorAndTheOfferAreDrawn() throws {
        _ = NSApplication.shared
        let before = Spaces.read()
        defer { Spaces.write(before) }
        let work = Space(id: UUID(), name: "Work", colour: 0)
        let home = Space(id: UUID(), name: "Home", colour: 1)
        Spaces.write([work, home])
        let prefs = Shared.prefs
        prefs.usesSpaces = true
        prefs.sendsLinksToSpaces = true
        // Listed out of order: Settings shows them as they are tried.
        prefs.spaceRoutes = [
            SpaceRoute(site: "notion.so", space: home.id),
            SpaceRoute(.contains, "github", space: home.id),
            SpaceRoute(.starts, "github.com/acme", space: work.id),
            SpaceRoute(.app, "com.apple.mail", space: work.id),
        ]
        let item = try XCTUnwrap(SettingsIndex.item("spaces.links"))
        let list = Card {
            SettingRow(icon: item.icon, title: item.title, detail: item.detail) { Switch(on: .constant(true)) }
            SpaceRouteList(prefs: prefs)
        }
        let editing = Card {
            SpaceRuleEditor(choices: SpaceRoutes.choices, editing: SpaceRoute(.starts, "github.com/acme", space: work.id)) { _ in }
        }
        let offer = RuleOfferPill(offer: RuleOffer(site: "linear.app", space: work.id, name: "Work")) { _ in }
            .fixedSize()
            .padding(20)
        for dark in [false, true] {
            let rules = try picture(list, dark: dark, name: "link-rules")
            // The row, four rules, the line to add one and Everything else.
            XCTAssertGreaterThan(rules.size.height, 6 * 44, dark ? "dark" : "light")
            let edit = try picture(editing, dark: dark, name: "link-rule-edit")
            XCTAssertGreaterThan(edit.size.height, 40)
            let pill = try picture(offer, dark: dark, name: "link-rule-offer", width: nil)
            XCTAssertGreaterThan(pill.size.height, 40)
        }
        XCTAssertEqual(SpaceRoutes.title(of: prefs.spaceRoutes[3]), "Links from Mail", "the app by its name")
    }
}
