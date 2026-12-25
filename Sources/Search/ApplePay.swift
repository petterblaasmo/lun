import Security
import WebKit

/// Apple Pay on a website, through WebKit's own ApplePaySession and
/// PaymentRequest: only in a copy Apple lets show the payment sheet (#1603).
///
/// WebKit keeps it off in an app's web views on the Mac, behind a switch
/// outside the public framework. The switch alone isn't enough: the sheet is
/// PassKit's, and it refuses an app that isn't signed for a website's
/// payments. A page would be told Apple Pay works, show its button, and
/// nothing would come up when it is pressed. It would also lose what works
/// today: Apple's own script for shops puts in a session of its own when the
/// page has none, with a code to scan with an iPhone.
///
/// So the switch follows the signature. No copy carries the entitlement yet,
/// and in one without it nothing here touches the page.
enum ApplePay {
    /// What PassKit looks for, on the app that asks, before a website's
    /// payment. Not in Apple's documentation: the name is read from PassKit
    /// itself. `com.apple.developer.in-app-payments`, which is documented,
    /// covers an app's own shop and not other people's websites, so it
    /// doesn't open this.
    static let entitlement = "com.apple.developer.web-payments"

    /// Whether this copy is signed with it. Asked of the running process's
    /// own signature, as Preferences.entitledToPasskeys is: a profile lying
    /// in the bundle proves nothing. It can't change while the app runs.
    static let entitled = granted { name in
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, name as CFString, nil)
    }

    /// `value`: what a signature says for an entitlement's name. The unit
    /// tests stand in for one, since macOS won't open a copy signed with an
    /// entitlement Apple hasn't granted.
    static func granted(_ value: (String) -> Any?) -> Bool {
        (value(entitlement) as? Bool) == true
    }

    /// Turns it on for the pages made with `configuration`, or does nothing
    /// at all. The name is outside the public framework, so it is asked first.
    static func apply(to configuration: WKWebViewConfiguration, entitled: Bool = ApplePay.entitled) {
        guard entitled else { return }
        set(true, on: configuration)
    }

    /// Off again, for a page nobody is looking at (a coding agent's headless
    /// one): the sheet would come up on the Mac with no page to belong to.
    static func withhold(from configuration: WKWebViewConfiguration) {
        guard isOn(configuration) else { return }
        set(false, on: configuration)
    }

    static func isOn(_ configuration: WKWebViewConfiguration) -> Bool {
        let get = NSSelectorFromString("_applePayEnabled")
        guard configuration.responds(to: get) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(configuration.method(for: get), to: Getter.self)(configuration, get)
    }

    private static func set(_ on: Bool, on configuration: WKWebViewConfiguration) {
        let set = NSSelectorFromString("_setApplePayEnabled:")
        guard configuration.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(configuration.method(for: set), to: Setter.self)(configuration, set, on)
    }
}
