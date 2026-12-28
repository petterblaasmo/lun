import Foundation
import Security
import XCTest
@testable import Search

/// Certificates and challenges made up for the tests. No site has these
/// certificates, no Mac trusts them, and their keys were thrown away.
enum FakeCertificate: String {
    /// The authority the two below were issued by, itself trusted by nobody.
    case authority = "MIIBeTCCAR6gAwIBAgIUT52Ac66L9mSX8tBgS3rmOiKyawMwCgYIKoZIzj0EAwIwGjEYMBYGA1UEAwwPTWFkZS11cCBUZXN0IENBMB4XDTI2MDEwMTAwMDAwMFoXDTQ2MDEwMTAwMDAwMFowGjEYMBYGA1UEAwwPTWFkZS11cCBUZXN0IENBMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE+pSSiB8p9/q63iEX5Kk9gL3OgExsElf4EjNWapaPEYEc/h2RCWtteJR8qoMgO8jhf3+uJtmoLQLrZgvsFANaaKNCMEAwHQYDVR0OBBYEFHqjWf+zziuPu73J8lBg+z7EABV9MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMCA0kAMEYCIQDgtMBvPGOBkIr0HWm7tW6/IgptVCDYO7pXPqIq7bCEFwIhANh0Y1eRcWw6Y4ok7PjXx9FMm5/ciYinv+G8Qa1prpS6"
    /// staging.example's, good from 1 June 2026 to 1 June 2027.
    case staging = "MIIBpjCCAUugAwIBAgIUYmYL9pJg7yZv6mO0wjl45kYRpY8wCgYIKoZIzj0EAwIwGjEYMBYGA1UEAwwPTWFkZS11cCBUZXN0IENBMB4XDTI2MDYwMTAwMDAwMFoXDTI3MDYwMTAwMDAwMFowGjEYMBYGA1UEAwwPc3RhZ2luZy5leGFtcGxlMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEdCA9LX36yXuX93L/9C033SLnYTvjX4PJiv46N32+0CKTWGC7KhHQgGBHRr2zr3INe9xXlEMIARVjJqb0wNHvc6NvMG0wHwYDVR0jBBgwFoAUeqNZ/7POK4+7vcnyUGD7PsQAFX0wDAYDVR0TAQH/BAIwADATBgNVHSUEDDAKBggrBgEFBQcDATALBgNVHQ8EBAMCBaAwGgYDVR0RBBMwEYIPc3RhZ2luZy5leGFtcGxlMAoGCCqGSM49BAMCA0kAMEYCIQCpmwgym8raJb8eRflkDpW7RIefUwjWKjYuuD902FfsQAIhAMPRHATTk6o7k3DUNYwaNqDzAipghHDRAr9/aTtab7+T"
    /// other.example's, the same days.
    case other = "MIIBoDCCAUegAwIBAgIUYmYL9pJg7yZv6mO0wjl45kYRpZAwCgYIKoZIzj0EAwIwGjEYMBYGA1UEAwwPTWFkZS11cCBUZXN0IENBMB4XDTI2MDYwMTAwMDAwMFoXDTI3MDYwMTAwMDAwMFowGDEWMBQGA1UEAwwNb3RoZXIuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABPWf8DVj129ctTZQpL92loO99BDz9EJ6H6NODbRDCAwGUqx0mICANLUYv0GOkCpiyjgkRncdzw+cV4ZmaYY9+WajbTBrMB8GA1UdIwQYMBaAFHqjWf+zziuPu73J8lBg+z7EABV9MAwGA1UdEwEB/wQCMAAwEwYDVR0lBAwwCgYIKwYBBQUHAwEwCwYDVR0PBAQDAgWgMBgGA1UdEQQRMA+CDW90aGVyLmV4YW1wbGUwCgYIKoZIzj0EAwIDRwAwRAIgRZVoLB+W0NVP4zpnaqBJOlwE79UJmX1ZwNWnTjZgFfkCIF1wPaW9KGp27XvVc6ElMLVrUTUq9/bo8l7BkyL0hjMN"
    /// staging.example's own word for itself, the same days.
    case selfMade = "MIIBmjCCAT+gAwIBAgIUF9vXLeuHYVT4A/HKjMshzsIey5EwCgYIKoZIzj0EAwIwGjEYMBYGA1UEAwwPc3RhZ2luZy5leGFtcGxlMB4XDTI2MDYwMTAwMDAwMFoXDTI3MDYwMTAwMDAwMFowGjEYMBYGA1UEAwwPc3RhZ2luZy5leGFtcGxlMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEW5g/Vz+QEpjTGF1xphLUPbmKZpm5vxgxpcE/bXzflQzcOeNiZ9qgBTaLEbu8bamkwRxJyj8a/hqRIdtXfxVrzqNjMGEwHQYDVR0OBBYEFH27gJe65mt1xC9RjsZYpkQ50tMgMA8GA1UdEwEB/wQFMAMBAf8wGgYDVR0RBBMwEYIPc3RhZ2luZy5leGFtcGxlMBMGA1UdJQQMMAoGCCsGAQUFBwMBMAoGCCqGSM49BAMCA0kAMEYCIQDeicxYICfaLFevfrui0SYlmwKtp9p5L4NU2GDgJPb38gIhAO3/73BTS/ENX3xck++XqUQzfEc39H11bafK3vaKkxlL"

    var certificate: SecCertificate {
        SecCertificateCreateWithData(nil, Data(base64Encoded: rawValue)! as CFData)!
    }

    /// As a site called `host` shows it, on the day given: `vouched`, on a
    /// Mac that trusts the made-up authority.
    func trust(for host: String = "staging.example", vouched: Bool = false, on day: String = "2026-12-01") -> SecTrust {
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, host as CFString), &trust)
        if vouched { SecTrustSetAnchorCertificates(trust!, [Self.authority.certificate] as CFArray) }
        SecTrustSetVerifyDate(trust!, ISO8601DateFormatter().date(from: day + "T12:00:00Z")! as CFDate)
        return trust!
    }
}

/// A site asking, with a certificate of the test's.
final class FakeSpace: URLProtectionSpace, @unchecked Sendable {
    nonisolated(unsafe) private var shown: SecTrust?
    override var serverTrust: SecTrust? { shown }

    static func certificate(_ trust: SecTrust, host: String = "staging.example") -> FakeSpace {
        let space = FakeSpace(host: host, port: 443, protocol: "https", realm: nil,
                              authenticationMethod: NSURLAuthenticationMethodServerTrust)
        space.shown = trust
        return space
    }
}

extension URLProtectionSpace {
    func challenge(failures: Int = 0) -> URLAuthenticationChallenge {
        URLAuthenticationChallenge(protectionSpace: self, proposedCredential: nil, previousFailureCount: failures,
                                   failureResponse: nil, error: nil, sender: Unasked())
    }

    private final class Unasked: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }
}

/// What WebKit was told, each time it was.
@MainActor
final class ToldWebKit {
    private(set) var answers: [URLSession.AuthChallengeDisposition] = []
    private(set) var credentials: [URLCredential?] = []

    func handler(_ disposition: URLSession.AuthChallengeDisposition, _ credential: URLCredential?) {
        XCTAssertTrue(Thread.isMainThread, "WebKit is answered on the main thread")
        answers.append(disposition)
        credentials.append(credential)
    }

    /// Waits for the first answer, then a moment more for one too many.
    func settled(_ count: Int = 1, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 where answers.count < count { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(answers.count, count, "answered exactly once each", file: file, line: line)
    }
}
