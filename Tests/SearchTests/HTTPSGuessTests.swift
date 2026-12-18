import Foundation
import XCTest
@testable import Search

/// #1653: a site typed with no scheme went to https:// and, where it had no
/// working HTTPS, stopped at "The connection isn't secure." with no way on.
final class HTTPSGuessTests: XCTestCase {
    private let guess = URL(string: "https://httpforever.com/a?b=1")!

    func testABrokenHandshakeOrARefusalFallsBackToHTTP() {
        for code in [NSURLErrorSecureConnectionFailed, NSURLErrorCannotConnectToHost] {
            XCTAssertEqual(HTTPSGuess.fallback(failing: guess, guess: guess, domain: NSURLErrorDomain, code: code)?.absoluteString,
                           "http://httpforever.com/a?b=1")
        }
        // A server of your own on a port of its own keeps the port.
        let ported = URL(string: "https://myserver.example:8080/")!
        XCTAssertEqual(HTTPSGuess.fallback(failing: ported, guess: ported, domain: NSURLErrorDomain,
                                           code: NSURLErrorSecureConnectionFailed)?.absoluteString,
                       "http://myserver.example:8080/")
    }

    func testEverythingElseKeepsItsOwnPage() {
        // A certificate that can't be trusted has its own warning and Continue Anyway.
        for code in [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                     NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
                     NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired] {
            XCTAssertNil(HTTPSGuess.fallback(failing: guess, guess: guess, domain: NSURLErrorDomain, code: code), "\(code)")
        }
        XCTAssertNil(HTTPSGuess.fallback(failing: guess, guess: guess, domain: NSURLErrorDomain, code: NSURLErrorTimedOut))
        XCTAssertNil(HTTPSGuess.fallback(failing: guess, guess: guess, domain: "WebKitErrorDomain", code: NSURLErrorSecureConnectionFailed))
        // Only the site the field guessed, not one it was sent on to.
        XCTAssertNil(HTTPSGuess.fallback(failing: URL(string: "https://other.example/")!, guess: guess,
                                         domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed))
        XCTAssertNil(HTTPSGuess.fallback(failing: URL(string: "https://httpforever.com:8443/")!, guess: guess,
                                         domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed))
        XCTAssertNil(HTTPSGuess.fallback(failing: nil, guess: guess, domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed))
        // Already http: nothing to fall back to.
        let plain = URL(string: "http://httpforever.com/")!
        XCTAssertNil(HTTPSGuess.fallback(failing: plain, guess: plain, domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost))
    }

    func testOnlyTheGuessedLoadKeepsTheGuess() {
        // The typed load itself, and a redirect on the same site.
        XCTAssertTrue(HTTPSGuess.still(guess, going: guess, typed: true, method: "GET"))
        XCTAssertTrue(HTTPSGuess.still(guess, going: URL(string: "https://HttpForever.com/b")!, typed: true, method: nil))
        // A link, a form, or another site in the meantime.
        XCTAssertFalse(HTTPSGuess.still(guess, going: guess, typed: false, method: "GET"))
        XCTAssertFalse(HTTPSGuess.still(guess, going: guess, typed: true, method: "POST"))
        XCTAssertFalse(HTTPSGuess.still(guess, going: URL(string: "https://other.example/")!, typed: true, method: "GET"))
        XCTAssertFalse(HTTPSGuess.still(guess, going: URL(string: "https://httpforever.com:8443/")!, typed: true, method: "GET"))
        XCTAssertFalse(HTTPSGuess.still(guess, going: URL(string: "http://httpforever.com/")!, typed: true, method: "GET"))
    }
}
