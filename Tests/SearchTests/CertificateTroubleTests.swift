import Security
import XCTest
@testable import Search

/// What is wrong with a certificate, told apart by this Mac's own check of
/// made-up ones (FakeCertificate) on days picked for it.
final class CertificateTroubleTests: XCTestCase {
    private func trouble(_ trust: SecTrust) -> CertificateTrouble? {
        guard case .untrusted(let trouble) = CertificateCheck.system(trust) else { return nil }
        return trouble
    }

    private func day(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text + "T00:00:00Z")!
    }

    func testAGoodOneIsTrusted() {
        XCTAssertEqual(CertificateCheck.system(FakeCertificate.staging.trust(vouched: true)), .trusted)
    }

    func testRunOutAndNotYetValid() {
        XCTAssertEqual(trouble(FakeCertificate.staging.trust(vouched: true, on: "2027-08-01")), .expired(day("2027-06-01")))
        XCTAssertEqual(trouble(FakeCertificate.staging.trust(vouched: true, on: "2026-02-01")), .notYetValid(day("2026-06-01")))
    }

    func testAnotherSites() {
        XCTAssertEqual(trouble(FakeCertificate.other.trust(vouched: true)), .otherName)
    }

    func testItsOwnWordAndAnUnknownIssuers() {
        XCTAssertEqual(trouble(FakeCertificate.selfMade.trust()), .selfMade)
        XCTAssertEqual(trouble(FakeCertificate.staging.trust()), .unknownIssuer)
    }

    /// Someone in the middle can let their certificate run out, or put
    /// another name on it: the graver problem is still the one named.
    func testTheGravestOfSeveralIsNamed() {
        XCTAssertEqual(trouble(FakeCertificate.staging.trust(on: "2027-08-01")), .unknownIssuer)
        XCTAssertEqual(trouble(FakeCertificate.selfMade.trust(on: "2027-08-01")), .selfMade)
        XCTAssertEqual(trouble(FakeCertificate.selfMade.trust(for: "bank.example", on: "2027-08-01")), .selfMade)
        XCTAssertEqual(trouble(FakeCertificate.other.trust(on: "2027-08-01")), .unknownIssuer)
        XCTAssertEqual(trouble(FakeCertificate.other.trust(vouched: true, on: "2027-08-01")), .otherName)
    }

    func testAnythingElseIsSaidPlainly() {
        let trust = FakeCertificate.staging.trust()
        let revoked = CFErrorCreate(nil, NSOSStatusErrorDomain as CFString, CFIndex(errSecCertificateRevoked), nil)
        XCTAssertEqual(CertificateTrouble(revoked, trust), .other)
        XCTAssertEqual(CertificateTrouble(nil, trust), .other)
        XCTAssertEqual(CertificateTrouble.other.says, "Its certificate isn't trusted by this Mac.")
    }

    func testTheDayIsWrittenOut() throws {
        // Noon, so that every time zone but the far edges has the same day.
        let noon = day("2027-06-01").addingTimeInterval(12 * 3600)
        XCTAssertEqual(CertificateTrouble.expired(noon).says, "Its certificate ran out on 1 June 2027, or this Mac's clock is wrong.")
        XCTAssertEqual(CertificateTrouble.notYetValid(noon).says, "Its certificate isn't valid until 1 June 2027, or this Mac's clock is wrong.")
    }

    func testOnlyADateBlamesTheClock() {
        for trouble in [CertificateTrouble.expired(day("2027-06-01")), .expired(nil), .notYetValid(day("2026-06-01"))] {
            XCTAssertTrue(trouble.says.hasSuffix("or this Mac's clock is wrong."), trouble.says)
        }
        for trouble in [CertificateTrouble.otherName, .selfMade, .unknownIssuer, .other] {
            XCTAssertFalse(trouble.says.contains("clock"), trouble.says)
        }
    }
}
