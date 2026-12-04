import AppKit
import XCTest
@testable import Search

/// The devices an agent can name for a headless page (AgentDevices): their
/// sizes, what a width, height or user agent given too does, and the user
/// agents they send, from the Safari and Chrome Lun says it is.
@MainActor
final class AgentDevicesTests: XCTestCase {
    private let laptop = NSSize(width: 1280, height: 800)

    func testEveryDeviceHasItsSize() {
        let sizes = Dictionary(uniqueKeysWithValues: AgentDevices.all.map { ($0.name, "\($0.width)x\($0.height)") })
        XCTAssertEqual(sizes, [
            "iPhone": "393x852", "iPhone SE": "375x667", "Android phone": "412x915",
            "iPad": "820x1180", "iPad landscape": "1180x820",
            "laptop": "1280x800", "desktop": "1440x900", "1080p": "1920x1080", "1440p": "2560x1440", "4K": "3840x2160",
        ])
        // Each within what a headless page can be laid out at.
        for device in AgentDevices.all {
            XCTAssertEqual(AgentRules.viewport(width: device.width, height: device.height),
                           NSSize(width: device.width, height: device.height), device.name)
        }
    }

    func testANameIsFoundHoweverItIsWritten() {
        XCTAssertEqual(AgentDevices.named("iphone")?.name, "iPhone")
        XCTAssertEqual(AgentDevices.named("iPhone-SE")?.name, "iPhone SE")
        XCTAssertEqual(AgentDevices.named("android_phone")?.name, "Android phone")
        XCTAssertEqual(AgentDevices.named("IPAD LANDSCAPE")?.name, "iPad landscape")
        XCTAssertEqual(AgentDevices.named("4k")?.name, "4K")
        XCTAssertNil(AgentDevices.named("iPhone 99"))
        XCTAssertNil(AgentDevices.named("phone"))
    }

    func testADeviceSetsSizeUserAgentAndName() throws {
        let shown = try AgentDevices.shown(["device": "iPhone"], now: laptop)
        XCTAssertEqual(shown.size, NSSize(width: 393, height: 852))
        XCTAssertEqual(shown.device, .some("iPhone"))
        XCTAssertEqual(shown.userAgent, .some(AgentDevices.userAgent(.iPhone)))
        // A computer sends Lun's own.
        let desk = try AgentDevices.shown(["device": "desktop"], now: laptop)
        XCTAssertEqual(desk.size, NSSize(width: 1440, height: 900))
        XCTAssertEqual(desk.userAgent, .some(nil))
        XCTAssertEqual(desk.device, .some("desktop"))
    }

    func testWhatIsGivenTooWinsOverTheDevice() throws {
        let shown = try AgentDevices.shown(["device": "iPad", "height": 700, "user_agent": "Probe/1"], now: laptop)
        XCTAssertEqual(shown.size, NSSize(width: 820, height: 700))
        XCTAssertEqual(shown.userAgent, .some("Probe/1"))
        XCTAssertEqual(shown.device, .some("iPad"))
        // Clamped as any size is.
        let tiny = try AgentDevices.shown(["device": "iPhone SE", "width": 10, "height": 99_999], now: laptop)
        XCTAssertEqual(tiny.size, NSSize(width: 320, height: 2160))
    }

    func testNoDeviceLeavesItAsItIsOrEndsIt() throws {
        let nothing = try AgentDevices.shown(["color_scheme": "dark"], now: laptop)
        XCTAssertEqual(nothing, AgentDevices.Shown())
        // A size of its own is no device any more, and keeps the other side.
        let wider = try AgentDevices.shown(["width": 500], now: NSSize(width: 393, height: 852))
        XCTAssertEqual(wider.size, NSSize(width: 500, height: 852))
        XCTAssertEqual(wider.device, .some(nil))
        XCTAssertNil(wider.userAgent)
        let agent = try AgentDevices.shown(["user_agent": ""], now: laptop)
        XCTAssertEqual(agent.userAgent, .some(nil))
        XCTAssertEqual(agent.device, .some(nil))
        // none: Lun's own user agent at a laptop's size.
        for none in ["none", "", "None"] {
            let back = try AgentDevices.shown(["device": none], now: NSSize(width: 393, height: 852))
            XCTAssertEqual(back.size, laptop)
            XCTAssertEqual(back.userAgent, .some(nil))
            XCTAssertEqual(back.device, .some(nil))
        }
    }

    func testAnUnknownDeviceOrUserAgentIsRefused() {
        for bad: [String: Any] in [["device": "Nokia"], ["device": 393], ["user_agent": "a\nb"],
                                   ["user_agent": String(repeating: "x", count: 1001)], ["user_agent": 3]] {
            XCTAssertThrowsError(try AgentDevices.shown(bad, now: laptop)) { error in
                XCTAssertEqual((error as? AgentRefusal)?.code, "bad_request", "\(bad)")
            }
        }
        XCTAssertThrowsError(try AgentDevices.shown(["device": "Nokia"], now: laptop)) { error in
            XCTAssertTrue((error as? AgentRefusal)?.message.contains("iPhone SE") == true)
        }
    }

    func testUserAgentsFollowTheSafariAndChromeLunIs() {
        XCTAssertEqual(AgentDevices.userAgent(.iPhone, safari: "26.1", chrome: "156.0.0.0"),
                       "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                           + "Version/26.1 Mobile/15E148 Safari/604.1")
        XCTAssertEqual(AgentDevices.userAgent(.iPad, safari: "18.6", chrome: "156.0.0.0"),
                       "Mozilla/5.0 (iPad; CPU OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                           + "Version/18.6 Mobile/15E148 Safari/604.1")
        XCTAssertEqual(AgentDevices.userAgent(.android, safari: "26.1", chrome: "156.0.0.0"),
                       "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) "
                           + "Chrome/156.0.0.0 Mobile Safari/537.36")
        XCTAssertNil(AgentDevices.userAgent(.own))
        XCTAssertEqual(AgentDevices.release("26.0.1"), "26.0")
        XCTAssertEqual(AgentDevices.release("27"), "27.0")
        XCTAssertEqual(AgentDevices.iOSToken("17.5"), "17_5")
        XCTAssertEqual(AgentDevices.iOSToken("27.2"), "18_6")
        // By default, this Mac's Safari, as Lun's own user agent says.
        let version = AgentDevices.release(Web.safariVersion)
        XCTAssertTrue(Web.userAgentName.hasPrefix("Version/\(version)"), Web.userAgentName)
        XCTAssertTrue(AgentDevices.userAgent(.iPhone)?.contains("Version/\(version) Mobile/") == true)
        XCTAssertTrue(AgentDevices.userAgent(.android)?.contains("Chrome/\(Crx.chromeVersion) ") == true)
    }

    /// The helper's tool descriptions name the same devices (it can't see
    /// this table: it is a separate program).
    func testTheToolsNameEveryDevice() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let server = try String(contentsOf: root.appendingPathComponent("Sources/LunAgent/Server.swift"), encoding: .utf8)
        XCTAssertTrue(server.contains("static let devices = \"\(AgentDevices.names); \""), "Server.swift's devices")
    }
}
