import Foundation
import WebKit

/// Sites one company runs under two names, let have their cookies inside
/// each other with Prevent cross-site tracking on (#482, #514).
///
/// Teams' Shared tab is SharePoint's page in a frame on teams.cloud.microsoft.
/// Tracking prevention keeps sharepoint.com's cookies from that frame, and
/// Teams finds that out ahead of time and shows "We can't show this content
/// here" without SharePoint ever asking for them (document.requestStorageAccess),
/// so the question Lun asks for a framed site (Browser.askedForStorageAccess)
/// never came up. Safari gets out of this for Microsoft's sign-in with a list
/// Apple keeps of such companies (WebPrivacy's storage access prompt quirks):
/// on a page of one of its sites, a frame of a sister site asks for its
/// cookies the moment it is made, before it loads, and once that is allowed
/// the pair keeps them on every page, across restarts. Apple's list has only
/// Microsoft's sign-in on it; Lun adds its own groups to that list as WebKit
/// reads it, and allows them without a question (Browser's
/// forQuirkDomains answer), since nothing is learnt about you that the
/// company doesn't already have from the sign-in both sites share. Every
/// other site and frame stays as tracking prevention has it, and Apple's own
/// entries still ask.
enum SameOwnerSites {
    /// One company's sites: each site, with the sites it may have framed in
    /// it with their cookies. Both ways round, since WebKit looks a pair up
    /// in either order (StorageAccessQuirks.cpp). No site of Apple's list may
    /// be a key here: WebKit stops at the first group with the site as a key.
    struct Group {
        var name: String
        var sites: [String: [String]]
    }

    nonisolated(unsafe) static var groups: [Group] = [
        // A tenant's sharepoint.com page in Teams' Shared and Files tabs.
        // teams.microsoft.com now goes to teams.cloud.microsoft, and
        // microsoft.com is a key in Apple's Microsoft entry.
        Group(name: "Microsoft Teams", sites: ["cloud.microsoft": ["sharepoint.com"], "sharepoint.com": ["cloud.microsoft"]]),
        // YouTube checking your Google account from a google.com frame, and
        // a YouTube video framed in Google's own pages.
        Group(name: "Google", sites: ["youtube.com": ["google.com"], "google.com": ["youtube.com"]]),
    ]

    /// Whether every pair WebKit asks about belongs to one of Lun's groups:
    /// then the answer is yes without a question. An entry of Apple's list,
    /// or a pair spread over two groups, is asked about as before.
    static func covers(_ quirkDomains: [String: [String]]) -> Bool {
        guard !quirkDomains.isEmpty else { return false }
        return groups.contains { group in
            quirkDomains.allSatisfy { top, framed in
                guard let allowed = group.sites[top.lowercased()] else { return false }
                return framed.allSatisfy { allowed.contains($0.lowercased()) }
            }
        }
    }

    /// WebPrivacy's answer, with Lun's groups after Apple's entries, for
    /// WebKit (StorageAccessPromptQuirkController::updateList) to read.
    /// WebKit asks once, as its first set of pages is made, and again when
    /// WebPrivacy says its data changed: that is said here, so a list WebKit
    /// read before this ran is read again. Once; nothing happens where
    /// WebPrivacy or its names aren't there.
    @MainActor static func install() {
        guard !installed else { return }
        installed = true
        guard let framework = dlopen("/System/Library/PrivateFrameworks/WebPrivacy.framework/WebPrivacy", RTLD_NOW),
              let resources = NSClassFromString("WPResources") else { return }
        let pick = NSSelectorFromString("requestStorageAccessPromptQuirksData:completionHandler:")
        guard let method = class_getInstanceMethod(resources, pick) else { return }
        method_setImplementation(method, imp_implementationWithBlock(hooked(method_getImplementation(method), pick)))
        self.framework = framework
        refresh()
    }

    /// WebPrivacy's word that its list changed, which has WebKit read it again
    /// and hand it to every page's process and the network's.
    @MainActor static func refresh() {
        guard let framework,
              let name = dlsym(framework, "WPResourceDataChangedNotificationName")?
                .assumingMemoryBound(to: NSString?.self).pointee,
              let key = dlsym(framework, "WPNotificationUserInfoResourceTypeKey")?
                .assumingMemoryBound(to: NSString?.self).pointee else { return }
        NotificationCenter.default.post(name: Notification.Name(name as String), object: nil,
                                        userInfo: [key: storageAccessPromptQuirks])
    }

    private typealias Done = @convention(block) (AnyObject?, NSError?) -> Void
    private typealias Request = @convention(c) (AnyObject, Selector, AnyObject?, @escaping Done) -> Void

    /// WebPrivacy's own answer, passed on with Lun's groups added. Not on
    /// the main actor: WebPrivacy answers on a queue of its own.
    private static func hooked(_ imp: IMP, _ pick: Selector) -> @convention(block) (AnyObject, AnyObject?, @escaping Done) -> Void {
        let original = unsafeBitCast(imp, to: Request.self)
        return { this, options, done in
            original(this, pick, options) { data, _ in done(withGroups(data), nil) }
        }
    }

    @MainActor private static var installed = false
    @MainActor private static var framework: UnsafeMutableRawPointer?
    /// WPResourceTypeStorageAccessPromptQuirksData (WebKit's WebPrivacySPI.h).
    private static let storageAccessPromptQuirks = 7

    /// Apple's entries as they came, or none if WebPrivacy had none to give
    /// (an error, say), and Lun's after them. WebKit reads only `quirks` off
    /// what comes back, and only name, quirkDomains and triggerPages off
    /// each entry, so Lun's own objects stand in for WebPrivacy's.
    static func withGroups(_ data: AnyObject?) -> Entries {
        let theirs = ((data as? NSObject)?.value(forKey: "quirks") as? [AnyObject]) ?? []
        return Entries(quirks: theirs + groups.map { Entry(name: $0.name, quirkDomains: $0.sites) })
    }

    /// What WebKit reads off one of WebPrivacy's entries (WPStorageAccessPromptQuirk):
    /// a name, its sites and the pages that set it off, none here, which
    /// is every page of a site that is a key.
    final class Entry: NSObject {
        @objc let name: String
        @objc let quirkDomains: [String: [String]]
        @objc let triggerPages: [String] = []
        /// The older name for `quirkDomains`.
        @objc var domainPairings: [String: [String]] { quirkDomains }

        init(name: String, quirkDomains: [String: [String]]) {
            self.name = name
            self.quirkDomains = quirkDomains
        }
    }

    /// What WebKit reads off WebPrivacy's answer (WPStorageAccessPromptQuirksData).
    final class Entries: NSObject {
        @objc let quirks: [AnyObject]
        init(quirks: [AnyObject]) { self.quirks = quirks }
    }
}
