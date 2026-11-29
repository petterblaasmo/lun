import Foundation

// Saving a sign-in to Apple Passwords (#242), for someone paired with it.
//
// Lun's card after a sign-in offered only Lun's keychain, so an account made
// in Lun never reached the Passwords app, nor the iPhone and its apps. Paired,
// the card offers the Passwords app as well, and picks it first: someone who
// paired keeps their accounts there. A new password for an account the
// Passwords app filled in this tab goes back to it, as a change.
//
// What is sent is what Apple's own extension sends (AppleMessages.save); the
// helper then asks the person itself, in its own "Save Password?". Unpaired,
// over plain http or in a private tab, nothing here comes into it and the
// card is what it always was. A save the helper doesn't confirm, for whatever
// reason, says why on the card, which comes back offering Lun's keychain.

/// One sign-in on its way to the Passwords app.
struct AppleSave: Equatable {
    enum Kind: Equatable {
        /// An account the Passwords app doesn't have yet.
        case new
        /// A new password for an account the Passwords app filled, kept for
        /// the site it was filled on.
        case change(site: String)
    }

    let kind: Kind
    /// Where it is kept, as Apple's extension names it: the page's host,
    /// with its port when it has one of its own.
    let site: String
    let user: String
    let password: String

    /// The question's name, which is how the helper tells a new account
    /// from a changed password under the one command.
    var query: String {
        switch kind {
        case .new: "CmdNewAccount4URL"
        case .change: "CmdChangePasswordForLoginName_URL"
        }
    }

    /// The site for a sign-in sent from `page`, if the Passwords app may be
    /// offered it at all: the same rule as filling from it, an https page of
    /// an ordinary tab.
    static func site(of page: URL?, privateTab: Bool) -> String? {
        guard let host = ApplePasswords.offers(on: page, privateTab: privateTab) else { return nil }
        return page?.port.map { "\(host):\($0)" } ?? host
    }

    /// What the card offers the Passwords app, if anything. `site` is the
    /// page the sign-in was sent from (nil where it may not be offered),
    /// `host` Lun's name for that site, `fill` what the Passwords app last
    /// filled in this tab, and `keptByLun` whether Lun's keychain already has
    /// this account. Nil: the card is Lun's keychain alone.
    static func offered(site: String?, host: String, user: String, password: String, paired: Bool,
                        fill: AppleFill?, keptByLun: Bool) -> AppleSave? {
        guard paired, let site, !password.isEmpty else { return nil }
        if let fill, fill.isAccount(host: host, user: user) {
            return AppleSave(kind: .change(site: fill.host), site: site, user: fill.user, password: password)
        }
        // An account Lun keeps is changed where it is kept: offering the
        // Passwords app a second copy of it would split one account in two.
        guard !keptByLun else { return nil }
        return AppleSave(kind: .new, site: site, user: user, password: password)
    }

    enum Outcome: Equatable {
        case saved
        /// Not saved, or not known to be, in words for the card.
        case notSaved(String)
    }

    /// Why a save didn't take, said on the card that offers the keychain
    /// instead.
    static func words(for error: Error) -> String {
        switch error {
        case ApplePasswordsError.timedOut: "Apple Passwords didn’t say whether it saved this"
        case ApplePasswordsError.status(9), ApplePasswordsError.gone, ApplePasswordsError.notTheHelper:
            "Apple Passwords was disconnected"
        case ApplePasswordsError.status: "Apple Passwords didn’t save this"
        case ApplePasswordsError.badHello, ApplePasswordsError.malformed:
            "Apple Passwords answered in a way Lun doesn’t know"
        default: ApplePasswords.words(for: error)
        }
    }
}
