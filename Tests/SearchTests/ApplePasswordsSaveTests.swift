import CryptoKit
import Foundation
@testable import Search
import XCTest

/// Saving to Apple Passwords (#242), held to the shapes Apple's own extension
/// (3.4.0) sends, as recorded in the issue. Made-up accounts and keys only:
/// nothing here talks to Apple's helper.
final class ApplePasswordsSaveTests: XCTestCase {
    private struct Vectors: Decodable {
        struct SRP: Decodable { let base64: Bool; let TID, a, I, channel, requestIV: String }
        let srp: [SRP]
    }

    private var vectors: [Vectors.SRP] {
        try! JSONDecoder().decode(Vectors.self, from: Data(ApplePasswordsVectors.json.utf8)).srp
    }

    private func bytes(_ hex: String) -> [UInt8] { [UInt8](Data(hexString: hex)!) }

    private func client(for vector: Vectors.SRP) -> SRPClient {
        var draws = [bytes(vector.I), bytes(vector.a)]
        return SRPClient(base64: vector.base64) { _ in draws.removeFirst() }
    }

    private func decode(_ text: Any?) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data((text as? String ?? "").utf8))) as? [String: Any] ?? [:]
    }

    /// The sealed body as the helper would open it, as written.
    private func opened(_ message: [String: Any], _ client: SRPClient, key: SymmetricKey) throws -> String {
        let smsg = decode(decode(message["payload"])["SMSG"])
        let sealed = try XCTUnwrap(client.deserialize(smsg["SDATA"] as? String ?? ""))
        let iv = Array(sealed.suffix(16)), body = sealed.dropLast(16)
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: body.dropLast(16), tag: body.suffix(16))
        return String(decoding: try AES.GCM.open(box, using: key), as: UTF8.self)
    }

    private let newAccount = AppleSave(kind: .new, site: "accounts.example.test", user: "ada@example.test",
                                       password: "made-up-new-one")

    // MARK: - the message

    func testANewAccountIsSentAsApplesExtensionSendsIt() throws {
        for vector in vectors {
            let client = client(for: vector)
            let key = SymmetricKey(data: bytes(vector.channel))
            let message = try AppleMessages.save(newAccount, tab: 3, client: client, key: key, iv: bytes(vector.requestIV))
            // {cmd: 6, tabId, frameId, payload: {QID, SMSG}}, and no url.
            XCTAssertEqual(message.keys.sorted(), ["cmd", "frameId", "payload", "tabId"])
            XCTAssertEqual(message["cmd"] as? Int, 6)
            XCTAssertEqual(message["tabId"] as? Int, 3)
            XCTAssertEqual(message["frameId"] as? Int, 0)
            let payload = decode(message["payload"])
            XCTAssertEqual(payload.keys.sorted(), ["QID", "SMSG"])
            XCTAssertEqual(payload["QID"] as? String, "CmdNewAccount4URL")
            let smsg = decode(payload["SMSG"])
            XCTAssertEqual(smsg.keys.sorted(), ["SDATA", "TID"])
            XCTAssertEqual(smsg["TID"] as? String, vector.TID)
            // Ours: ciphertext and tag, then the IV, as every question.
            let sealed = try XCTUnwrap(client.deserialize(smsg["SDATA"] as? String ?? ""))
            XCTAssertEqual(Array(sealed.suffix(16)), bytes(vector.requestIV))
            XCTAssertEqual(try opened(message, client, key: key),
                           #"{"ACT":4,"NPWD":"made-up-new-one","NURL":"accounts.example.test","NUSR":"ada@example.test","PWD":"","URL":"","USR":""}"#)
        }
    }

    func testAChangeNamesTheAccountItChanges() throws {
        let client = SRPClient(base64: false)
        let key = SymmetricKey(size: .bits128)
        let change = AppleSave(kind: .change(site: "www.example.test"), site: "www.example.test", user: "ada@example.test",
                               password: "made-up-new-one")
        let message = try AppleMessages.save(change, tab: 1, client: client, key: key)
        XCTAssertEqual(message["cmd"] as? Int, 6, "the one command for every save")
        XCTAssertNil(message["url"])
        XCTAssertEqual(decode(message["payload"])["QID"] as? String, "CmdChangePasswordForLoginName_URL")
        XCTAssertEqual(try opened(message, client, key: key),
                       #"{"ACT":4,"NPWD":"made-up-new-one","NURL":"www.example.test","NUSR":"ada@example.test","PWD":"","URL":"www.example.test","USR":"ada@example.test"}"#)
    }

    func testOtherQuestionsStillNameTheirSite() throws {
        let message = try AppleMessages.loginNames(host: "example.test", tab: 1, client: SRPClient(base64: false),
                                                   key: SymmetricKey(size: .bits128))
        XCTAssertEqual(message["url"] as? String, "example.test")
    }

    // MARK: - the answer

    func testOnlyAZeroIsSaved() {
        XCTAssertNoThrow(try AppleMessages.readSave(["STATUS": 0]))
        XCTAssertNoThrow(try AppleMessages.readSave(["STATUS": "0"]))
        for (answer, status) in [(["STATUS": 3], 3), (["STATUS": 1], 1), ([:], -1)] as [([String: Any], Int)] {
            XCTAssertThrowsError(try AppleMessages.readSave(answer)) {
                XCTAssertEqual($0 as? ApplePasswordsError, .status(status))
            }
        }
    }

    func testWhyASaveDidntTakeIsSaidPlainly() {
        XCTAssertEqual(AppleSave.words(for: ApplePasswordsError.status(3)), "Apple Passwords didn’t save this")
        XCTAssertEqual(AppleSave.words(for: ApplePasswordsError.status(9)), "Apple Passwords was disconnected")
        XCTAssertEqual(AppleSave.words(for: ApplePasswordsError.gone), "Apple Passwords was disconnected")
        XCTAssertEqual(AppleSave.words(for: ApplePasswordsError.timedOut), "Apple Passwords didn’t say whether it saved this")
        XCTAssertEqual(AppleSave.words(for: ApplePasswordsError.malformed("no SMSG")),
                       "Apple Passwords answered in a way Lun doesn’t know")
    }

    // MARK: - what is offered

    func testTheSiteIsTheHostWithItsOwnPort() {
        XCTAssertEqual(AppleSave.site(of: URL(string: "https://Accounts.Example.test/sign-up"), privateTab: false),
                       "accounts.example.test")
        XCTAssertEqual(AppleSave.site(of: URL(string: "https://www.example.test:8443/new"), privateTab: false),
                       "www.example.test:8443")
        XCTAssertNil(AppleSave.site(of: URL(string: "http://example.test/"), privateTab: false))
        XCTAssertNil(AppleSave.site(of: URL(string: "https://example.test/"), privateTab: true))
        XCTAssertNil(AppleSave.site(of: nil, privateTab: false))
    }

    func testANewAccountIsOfferedOnlyWhilePaired() {
        func offered(site: String? = "www.example.test", user: String = "ada", paired: Bool = true,
                     fill: AppleFill? = nil, kept: Bool = false) -> AppleSave? {
            AppleSave.offered(site: site, host: "example.test", user: user, password: "made-up", paired: paired,
                              fill: fill, keptByLun: kept)
        }
        XCTAssertEqual(offered(), AppleSave(kind: .new, site: "www.example.test", user: "ada", password: "made-up"))
        XCTAssertNil(offered(paired: false), "unpaired, the card is what it always was")
        XCTAssertNil(offered(site: nil), "plain http or a private tab")
        XCTAssertNil(offered(kept: true), "an account Lun keeps is changed in Lun")
        XCTAssertNil(AppleSave.offered(site: "example.test", host: "example.test", user: "ada", password: "",
                                       paired: true, fill: nil, keptByLun: false))
    }

    func testANewPasswordForTheirAccountGoesBackToThePasswordsApp() {
        let fill = AppleFill(host: "www.example.test", user: "ada", password: "made-up-old-one")
        let change = AppleSave(kind: .change(site: "www.example.test"), site: "www.example.test", user: "ada",
                               password: "made-up-new-one")
        XCTAssertEqual(AppleSave.offered(site: "www.example.test", host: "example.test", user: "ada", password: "made-up-new-one",
                                         paired: true, fill: fill, keptByLun: true), change)
        // A form for a new password with no name in it: the name filled.
        XCTAssertEqual(AppleSave.offered(site: "www.example.test", host: "example.test", user: "", password: "made-up-new-one",
                                         paired: true, fill: fill, keptByLun: false), change)
        // Another name is another account: a new one.
        XCTAssertEqual(AppleSave.offered(site: "www.example.test", host: "example.test", user: "bob", password: "made-up-new-one",
                                         paired: true, fill: fill, keptByLun: false)?.kind, .new)
        // Another site's fill changes nothing here.
        let elsewhere = AppleFill(host: "example.net", user: "ada", password: "made-up-old-one")
        XCTAssertEqual(AppleSave.offered(site: "www.example.test", host: "example.test", user: "ada", password: "made-up-new-one",
                                         paired: true, fill: elsewhere, keptByLun: false)?.kind, .new)
        XCTAssertNil(AppleSave.offered(site: "www.example.test", host: "example.test", user: "ada", password: "made-up-new-one",
                                       paired: false, fill: fill, keptByLun: false))
    }

    func testAFillIsTheSameAccountWhateverThePassword() {
        let fill = AppleFill(host: "www.example.test", user: "ada", password: "made-up")
        XCTAssertTrue(fill.isAccount(host: "example.test", user: "ada"))
        XCTAssertTrue(fill.isAccount(host: "accounts.example.test", user: ""))
        XCTAssertFalse(fill.isAccount(host: "example.test", user: "bob"))
        XCTAssertFalse(fill.isAccount(host: "example.net", user: "ada"))
    }
}
