import Foundation
import XCTest
@testable import Search

/// Which frames the password filling hears from (FormRelay): only a frame
/// of the page's own scheme, host and port.
final class FormRelayOriginTests: XCTestCase {
    private func same(_ scheme: String, _ host: String, _ port: Int, _ page: String) -> Bool {
        FormRelay.sameOrigin(scheme: scheme, host: host, port: port, as: URL(string: page))
    }

    func testTheSameOriginIsHeard() {
        XCTAssertTrue(same("https", "example.com", 0, "https://example.com/login"))
        XCTAssertTrue(same("https", "Example.COM", 443, "https://example.com:443/"))
        XCTAssertTrue(same("http", "127.0.0.1", 8843, "http://127.0.0.1:8843/victim"))
        XCTAssertTrue(same("http", "::1", 8080, "http://[::1]:8080/"))
    }

    func testAnotherOriginIsNot() {
        XCTAssertFalse(same("http", "localhost", 8843, "http://127.0.0.1:8843/victim"))
        XCTAssertFalse(same("http", "example.com", 0, "https://example.com/"))
        XCTAssertFalse(same("https", "evil.example.com", 0, "https://example.com/"))
        XCTAssertFalse(same("https", "example.com", 8443, "https://example.com/"))
        XCTAssertFalse(same("https", "example.com", 0, "https://example.com:8443/"))
        XCTAssertFalse(same("", "", 0, "https://example.com/"))
        XCTAssertFalse(FormRelay.sameOrigin(scheme: "https", host: "example.com", port: 0, as: nil))
        XCTAssertFalse(same("about", "", 0, "about:blank"))
    }

    /// A sign-in frame of another origin is heard when it is the page's own
    /// site, both over https: App Store Connect's sign-in from idmsa (#1364).
    private func site(_ scheme: String, _ host: String, _ page: String) -> Bool {
        FormRelay.sameSite(scheme: scheme, host: host, as: URL(string: page)) { ["com", "co.uk"].contains($0) }
    }

    func testASignInFrameOfThePagesSiteIsHeard() {
        XCTAssertTrue(site("https", "idmsa.apple.com", "https://appstoreconnect.apple.com/login"))
        XCTAssertTrue(site("https", "IDMSA.Apple.com", "https://apple.com/"))
        XCTAssertTrue(site("https", "login.example.co.uk", "https://www.example.co.uk/"))
    }

    func testAFrameOfAnotherSiteOrPlainHTTPIsNot() {
        XCTAssertFalse(site("https", "evil.com", "https://appstoreconnect.apple.com/login"))
        XCTAssertFalse(site("https", "apple.com.evil.com", "https://appstoreconnect.apple.com/"))
        XCTAssertFalse(site("https", "other.co.uk", "https://www.example.co.uk/"))
        XCTAssertFalse(site("http", "idmsa.apple.com", "https://appstoreconnect.apple.com/"))
        XCTAssertFalse(site("https", "idmsa.apple.com", "http://appstoreconnect.apple.com/"))
        XCTAssertFalse(site("https", "", "https://appstoreconnect.apple.com/"))
        XCTAssertFalse(site("https", "10.0.0.2", "https://10.0.0.1/"))
        XCTAssertFalse(FormRelay.sameSite(scheme: "https", host: "idmsa.apple.com", as: nil))
    }
}
