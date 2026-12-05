import AppKit
import WebKit
import XCTest
@testable import Search

/// What a tab in Developer Mode emulates (DevEmulation): a device's size,
/// kept by the stage, and light or dark and the network, kept by its
/// recorder's inspector.
@MainActor
final class DevEmulationTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        DevMode.shared.localOverride = nil
        try await super.tearDown()
    }

    func testEachDeviceOfferedHasItsSize() {
        for name in DevEmulation.devices {
            XCTAssertNotNil(DevEmulation(device: name).size, name)
        }
        XCTAssertEqual(DevEmulation(device: "iPhone").size, CGSize(width: 393, height: 852))
        XCTAssertNil(DevEmulation().size, "responsive: the stage's own size")
        XCTAssertNil(DevEmulation(device: "Toaster").size)
    }

    func testNetworkHoldsRequestsBack() {
        XCTAssertEqual(DevEmulation.Network.normal.latency, 0)
        XCTAssertGreaterThan(DevEmulation.Network.verySlow.latency, DevEmulation.Network.slow.latency)
        XCTAssertEqual(DevEmulation.Network.offline.latency, 0, "offline holds nothing back: it lets nothing through")
    }

    func testTheStageSizesOnlyATabInDeveloperMode() throws {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        defer { browser.closeAll() }
        let tab = Tab()
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        Browsers.register(browser)
        defer { Browsers.discard(browser) }
        tab.setAddressOptimistically(try XCTUnwrap(URL(string: "http://localhost:3000/")))
        DevMode.shared.localOverride = true
        defer { DevMode.shared.emulate(DevEmulation(), for: tab) }

        XCTAssertNil(DevMode.shared.device(for: tab.web), "nothing picked: the page fills the stage")
        DevMode.shared.emulate(DevEmulation(device: "iPad"), for: tab)
        XCTAssertEqual(DevMode.shared.device(for: tab.web), CGSize(width: 820, height: 1180))
        XCTAssertEqual(DevMode.shared.emulation(for: tab).device, "iPad")

        DevMode.shared.localOverride = false
        XCTAssertNil(DevMode.shared.device(for: tab.web), "out of Developer Mode, the page has the stage again")

        DevMode.shared.localOverride = true
        DevMode.shared.emulate(DevEmulation(), for: tab)
        XCTAssertNil(DevMode.shared.emulations[tab.id], "nothing kept for a tab emulating nothing")
    }
}
