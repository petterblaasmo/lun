import XCTest
@testable import Search

/// The addresses the field knows before there is any history: the same for
/// everyone, and a few by the country the Mac is set to (KnownSites.swift).
final class KnownSitesTests: XCTestCase {
    private func hosts(_ region: Locale.Region?) -> [String] { KnownSites.list(in: region).map(\.host) }

    func testACountrysOwnComeAfterEverybodys() {
        let all = hosts(nil)
        XCTAssertEqual(hosts(.norway), all + ["vg.no", "nrk.no", "finn.no", "yr.no"])
        XCTAssertEqual(hosts(.france), all + ["lemonde.fr", "leboncoin.fr", "amazon.fr"])
        XCTAssertEqual(hosts(Locale(identifier: "nb_NO").region), hosts(.norway), "as the Mac says it")
        XCTAssertEqual(hosts(Locale(identifier: "en_NO").region), hosts(.norway), "by country, not by language")
    }

    func testNobodyElseIsGivenThem() {
        XCTAssertEqual(hosts(.antarctica), hosts(nil))
        XCTAssertTrue(hosts(nil).contains("wikipedia.org"))
        for host in ["leboncoin.fr", "lemonde.fr", "amazon.fr", "vg.no"] {
            XCTAssertFalse(hosts(nil).contains(host), host)
            XCTAssertFalse(hosts(.unitedStates).contains(host), host)
        }
    }

    func testEveryListIsShortAndEveryAddressOne() {
        for (region, sites) in KnownSites.regional {
            XCTAssertTrue((3...5).contains(sites.count), region.identifier)
            let all = hosts(region)
            XCTAssertEqual(Set(all).count, all.count, "\(region.identifier) has one twice")
        }
        for site in KnownSites.everywhere + KnownSites.regional.values.flatMap({ $0 }) {
            // As History compares them with the hosts visited.
            XCTAssertEqual(Address.url(from: site.host)?.host(), site.host)
            XCTAssertEqual(site.host, site.host.lowercased())
            XCTAssertFalse(site.host.hasPrefix("www."), site.host)
            XCTAssertFalse(site.title.isEmpty, site.host)
        }
    }
}
