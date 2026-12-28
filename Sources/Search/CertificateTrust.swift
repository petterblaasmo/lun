import Foundation
import Security

// Whether a site's certificate holds up: worked out away from the main
// thread, and what was said about one that doesn't. The question itself, and
// who is asked it, are in Dialogs.swift.

/// WebKit's handler for a challenge, called exactly once whatever becomes of
/// what is holding it. Called twice, or let go without a call, it raises and
/// takes Lun with it. Let go unanswered (the tab, its view or its window
/// went while a check or a question was under way), it is a no: the
/// connection is dropped.
@MainActor
final class ChallengeReply {
    typealias Handler = (URLSession.AuthChallengeDisposition, URLCredential?) -> Void

    private var handler: Handler?

    init(_ handler: @escaping Handler) { self.handler = handler }

    func answer(_ disposition: URLSession.AuthChallengeDisposition, _ credential: URLCredential? = nil) {
        let handler = handler
        self.handler = nil
        handler?(disposition, credential)
    }

    deinit { handler?(.cancelAuthenticationChallenge, nil) }
}

/// Asks this Mac whether it trusts a certificate, never on the main thread:
/// the check waits on trustd, and can wait on the network too (a missing
/// intermediate, whether it was withdrawn), and a page like Gmail or YouTube
/// opens dozens of connections as it loads, each one asking. On the main
/// thread every wait was the window's.
@MainActor
final class CertificateCheck {
    static let shared = CertificateCheck()

    enum Verdict: Equatable, Sendable { case trusted, untrusted(CertificateTrouble) }

    /// Eight at a time. One at a time, a single site whose issuer doesn't
    /// answer held up every other connection in every tab until it had timed
    /// out; without a limit, a page full of such sites would have taken the
    /// threads everything else in Lun shares. Eight is more than the six
    /// connections WebKit opens to one site, so one site never fills it.
    private static let lanes: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Lun.certificates"
        queue.maxConcurrentOperationCount = 8
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// The check itself. A test puts its own here, to hold it.
    var look: @Sendable (SecTrust) -> Verdict = CertificateCheck.system

    /// Who is waiting, kept here rather than carried along to the check's
    /// thread: what waits holds on to a page's view, and a view let go of
    /// for the last time on another thread is a crash.
    private var waiting: [UUID: (Verdict) -> Void] = [:]

    /// `then` is called once, on the main thread, always after this returns:
    /// whoever asks has no answer to go on until then.
    func ask(_ trust: SecTrust, then: @escaping (Verdict) -> Void) {
        let id = UUID()
        waiting[id] = then
        let look = look
        nonisolated(unsafe) let trust = trust
        Self.lanes.addOperation {
            let verdict = look(trust)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.waiting.removeValue(forKey: id)?(verdict) }
            }
        }
    }

    /// Only a plain yes is trusted; an error is a no.
    nonisolated static func system(_ trust: SecTrust) -> Verdict {
        var error: CFError?
        return SecTrustEvaluateWithError(trust, &error) ? .trusted : .untrusted(CertificateTrouble(error, trust))
    }
}

/// What is wrong with a certificate, in a sentence for the question about
/// it: one that ran out last week, one for another site and a router's own
/// are very different risks, and all of them read the same.
///
/// SecTrust names the gravest of several problems: an issuer it doesn't know
/// before a wrong name, and a wrong name before a date. So a date is blamed
/// only where nothing else is wrong. Were it the other way round, someone in
/// the middle could have their own certificate pass for one merely out of
/// date by letting it run out. CertificateTroubleTests holds it to that.
enum CertificateTrouble: Equatable, Sendable {
    /// The day it ran out; nil when it is one it relies on that did.
    case expired(Date?)
    case notYetValid(Date)
    case otherName
    case selfMade
    case unknownIssuer
    /// Anything else, said as every bad certificate was before: withdrawn,
    /// too weak, set never to be trusted.
    case other

    init(_ error: CFError?, _ trust: SecTrust) {
        let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
        switch error.map({ OSStatus(CFErrorGetCode($0)) }) {
        case errSecCertificateExpired, errSecCertificateNotValidYet:
            // One not valid yet comes back as expired as well: its own days
            // say which.
            let now = Date(timeIntervalSinceReferenceDate: SecTrustGetVerifyTime(trust))
            let days = leaf.flatMap(Self.days)
            if let days, now < days.from { self = .notYetValid(days.from) }
            else { self = .expired(days.flatMap { now > $0.to ? $0.to : nil }) }
        case errSecHostNameMismatch:
            self = .otherName
        case errSecNotTrusted, errSecCreateChainFailed:
            self = leaf.map(ClientCertificates.selfSigned) == true ? .selfMade : .unknownIssuer
        default:
            self = .other
        }
    }

    /// Follows the site's name in the question. A certificate says whatever
    /// whoever made it wrote, so none of its own words are repeated here.
    var says: String {
        // In English like the words round it, whatever the Mac speaks (Recall).
        func day(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.wide).year())
        }
        switch self {
        case .expired(let date?): return "Its certificate ran out on \(day(date)), or this Mac's clock is wrong."
        case .expired(nil): return "Its certificate has run out, or this Mac's clock is wrong."
        case .notYetValid(let date): return "Its certificate isn't valid until \(day(date)), or this Mac's clock is wrong."
        case .otherName: return "Its certificate was made for another site."
        case .selfMade: return "It made its own certificate, so nobody else vouches for it."
        case .unknownIssuer: return "Its certificate comes from an issuer this Mac doesn't know."
        case .other: return "Its certificate isn't trusted by this Mac."
        }
    }

    /// The first and the last day it is valid.
    private static func days(_ certificate: SecCertificate) -> (from: Date, to: Date)? {
        let keys = [kSecOIDX509V1ValidityNotBefore, kSecOIDX509V1ValidityNotAfter]
        guard let values = SecCertificateCopyValues(certificate, keys as CFArray, nil) as? [CFString: Any] else { return nil }
        let dates = keys.compactMap { key in
            ((values[key] as? [CFString: Any])?[kSecPropertyKeyValue] as? NSNumber)
                .map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) }
        }
        return dates.count == 2 ? (dates[0], dates[1]) : nil
    }
}

/// One question for each bad certificate at a time, in each tab. A page
/// opens several connections to its own site at once, and each one that
/// meets a certificate this Mac doesn't trust asked for itself: "can't prove
/// who it is" came back right after Go Back, once for every connection still
/// waiting. Now the first one asks and the others wait for its answer.
///
/// By tab, so a page never waits on a question held for a tab behind it (see
/// Browser.ask), with nothing on the screen to answer.
///
/// Continue Anyway is the answer only for the exact certificate shown
/// (Dialogs.excuse), and is remembered there. Go Back is the answer for the
/// whole site in that tab, and stands a moment for the connections of the
/// same load still to come. Refusing more never lets anything through.
@MainActor
final class TrustAnswers {
    static let shared = TrustAnswers()

    enum Answer {
        /// Continue Anyway, the person's own.
        case goOn
        /// Go Back, the person's own.
        case goBack
        /// The question went with its page or its tab, unanswered.
        case dropped
        /// Not asked about after all: WebKit's own check fails the load.
        case leftToWebKit
    }

    /// How long Go Back stands, unless the tab goes somewhere before that
    /// (see `forget`): long enough for the connections already under way.
    static let lingers: TimeInterval = 5

    private struct Place: Hashable { let tab: UUID, site: String }
    private struct Asked: Hashable { let place: Place, excuse: String }

    private var waiting: [Asked: [(Answer) -> Void]] = [:]
    private var refused: [Place: Date] = [:]

    /// Whether the caller is the one to ask. If not, `then` has the answer
    /// just given in this tab, or gets it when the question already up is
    /// answered. `excuse` is Dialogs.excuse's, for a certificate of `site`.
    func join(_ excuse: String, site: String, tab: UUID, now: Date = Date(), then: @escaping (Answer) -> Void) -> Bool {
        let place = Place(tab: tab, site: site)
        if let at = refused[place], now.timeIntervalSince(at) < Self.lingers {
            then(.goBack)
            return false
        }
        let asked = Asked(place: place, excuse: excuse)
        let first = waiting[asked] == nil
        waiting[asked, default: []].append(then)
        return first
    }

    /// The one that asked has its answer, and everyone waiting on it with it.
    /// Go Back answers the site's other certificates waiting in that tab too.
    func answer(_ excuse: String, site: String, tab: UUID, _ answer: Answer, now: Date = Date()) {
        let place = Place(tab: tab, site: site)
        var handlers = waiting.removeValue(forKey: Asked(place: place, excuse: excuse)) ?? []
        if answer == .goBack {
            refused = refused.filter { now.timeIntervalSince($0.value) < Self.lingers }
            refused[place] = now
            for other in Array(waiting.keys) where other.place == place {
                handlers += waiting.removeValue(forKey: other) ?? []
            }
        }
        handlers.forEach { $0(answer) }
    }

    /// The tab is going somewhere: a Go Back was for the load before, and the
    /// same address typed or clicked again is asked about again.
    func forget(tab: UUID) {
        refused = refused.filter { $0.key.tab != tab }
    }
}
