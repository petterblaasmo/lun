import Foundation
import WebKit

// What an extension was given later, through permissions.request, kept as
// Chrome keeps it: until it is given back or the extension is removed.
//
// At load Lun grants what the manifest asked for at install; WebKit keeps
// nothing of what was granted afterwards from one launch to the next. So an
// optional permission someone agreed to was gone at the next launch: Trellus
// asks for "scripting" and every website when you set it up, and after a
// relaunch found neither, said "Missing scripting permission" and its dialer
// stopped (idea 1601).
//
// Only what the manifest names as optional and doesn't require is written
// down (a required one is granted at every load anyway), and only what it
// still names is granted again. Sites are written down, and come back, only
// while "Runs on" is every site: a narrower choice is never widened by a yes,
// and what a click on the button gave a tab (Extensions.clickGrants), which
// only a narrower choice has, is never taken for one that lasts. Given back
// (permissions.remove) or taken by a narrower "Runs on", it is struck off.
//
// The permissions Lun answers itself (history, bookmarks…) aren't WebKit's to
// grant, and are kept apart: "extensions.granted.<id>".

@available(macOS 15.4, *)
@MainActor
enum ExtensionOptionalGrants {
    nonisolated static func key(_ id: String) -> String { "extensions.optional.\(id)" }

    struct Kept: Equatable {
        var permissions: [String] = []
        var origins: [String] = []
    }

    static func kept(_ id: String, in defaults: UserDefaults) -> Kept {
        let saved = defaults.dictionary(forKey: key(id)) ?? [:]
        return Kept(permissions: saved["permissions"] as? [String] ?? [], origins: saved["origins"] as? [String] ?? [])
    }

    /// Written only when it changed: every load looks, and few change anything.
    private static func save(_ new: Kept, for id: String, in defaults: UserDefaults) {
        let new = Kept(permissions: Set(new.permissions).sorted(), origins: Set(new.origins).sorted())
        guard new != kept(id, in: defaults) else { return }
        if new == Kept() { return forget(id, in: defaults) }
        defaults.set(["permissions": new.permissions, "origins": new.origins], forKey: key(id))
    }

    static func forget(_ id: String, in defaults: UserDefaults) {
        defaults.removeObject(forKey: key(id))
    }

    /// "Runs on" narrowed: the sites it was given are struck off, loaded or
    /// not, so going back to All sites doesn't bring an older yes back.
    static func forgetSites(_ id: String, in defaults: UserDefaults) {
        var saved = kept(id, in: defaults)
        saved.origins = []
        save(saved, for: id, in: defaults)
    }

    // MARK: what may be kept

    /// Those the manifest names as optional and doesn't require.
    static func optional(_ names: [String], of found: WKWebExtension) -> [String] {
        let optional = Set(found.optionalPermissions.map(\.rawValue)), required = Set(found.requestedPermissions.map(\.rawValue))
        return names.filter { optional.contains($0) && !required.contains($0) }
    }

    /// Sites an optional pattern of the manifest covers and no required one
    /// does; never extension pages or files (see Extensions.withheld). A
    /// manifest's paths count for nothing in what may be asked for, as in
    /// permissions.request, but do in what it holds already.
    static func optional(_ sites: [WKWebExtension.MatchPattern], of found: WKWebExtension) -> [WKWebExtension.MatchPattern] {
        let optional = found.optionalPermissionMatchPatterns.map(whole), required = found.allRequestedMatchPatterns
        return sites.filter { site in
            !Extensions.withheld(site) && optional.contains { Extensions.covers($0, whole(site)) }
                && !required.contains { Extensions.covers($0, site) }
        }
    }

    /// The same site with every path.
    private nonisolated static func whole(_ pattern: WKWebExtension.MatchPattern) -> WKWebExtension.MatchPattern {
        guard !pattern.matchesAllURLs, let scheme = pattern.scheme, let host = pattern.host else { return pattern }
        return (try? WKWebExtension.MatchPattern(scheme: scheme, host: host, path: "/*")) ?? pattern
    }

    // MARK: as it loads

    /// The sites it was given that its manifest still names as optional.
    static func sites(_ context: WKWebExtensionContext, in defaults: UserDefaults) -> [WKWebExtension.MatchPattern] {
        optional(kept(context.uniqueIdentifier, in: defaults).origins.compactMap { try? WKWebExtension.MatchPattern(string: $0) },
                 of: context.webExtension)
    }

    /// Its sites as "Runs on" has them, and what it was given since, before
    /// `fence`. What this version no longer names as optional is struck off,
    /// so a later one naming it again asks again rather than finding an old
    /// yes.
    static func restore(_ context: WKWebExtensionContext, access: SiteAccess, in defaults: UserDefaults) {
        let id = context.uniqueIdentifier
        let names = optional(kept(id, in: defaults).permissions, of: context.webExtension)
        let places = sites(context, in: defaults)
        save(Kept(permissions: names, origins: places.map(\.string)), for: id, in: defaults)
        for name in names {
            context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: name))
        }
        Extensions.grantSites(context, as: access, given: places)
    }

    // MARK: while it runs

    /// Written down: what it was just given, as far as that may be kept.
    static func given(permissions: [String], sites: [WKWebExtension.MatchPattern], to context: WKWebExtensionContext,
                      in defaults: UserDefaults) {
        let id = context.uniqueIdentifier
        var saved = kept(id, in: defaults)
        saved.permissions += optional(permissions, of: context.webExtension)
        if !SiteAccess.of(id, in: defaults).restricted {
            saved.origins += optional(sites, of: context.webExtension).map(\.string)
        }
        save(saved, for: id, in: defaults)
    }

    /// Struck off: what it no longer has. A site it reaches through another
    /// it holds counts as had: <all_urls> is held as *://*/* once `fence` has
    /// run, and of two overlapping ones only the wider is granted again.
    static func strike(_ context: WKWebExtensionContext, in defaults: UserDefaults) {
        let id = context.uniqueIdentifier
        var saved = kept(id, in: defaults)
        let permissions = Set(context.grantedPermissions.keys.map(\.rawValue))
        let sites = Array(context.grantedPermissionMatchPatterns.keys)
        saved.permissions.removeAll { !permissions.contains($0) }
        saved.origins.removeAll { text in
            guard let site = try? WKWebExtension.MatchPattern(string: text.replacingOccurrences(of: "<all_urls>", with: "*://*/*")) else { return true }
            return !sites.contains { Extensions.covers($0, site) }
        }
        save(saved, for: id, in: defaults)
    }

    /// Writes down what is granted or given back from now on. What it holds
    /// as this starts came with loading it, and nobody said yes to that: its
    /// own sign-in address, *://*/* in place of <all_urls>. WebKit tells of
    /// those only a turn later, when this is already listening, so what is
    /// new is told by looking at what it holds, not by what it is told.
    @MainActor
    final class Watch: NSObject {
        private weak var context: WKWebExtensionContext?
        private weak var owner: Extensions?
        private var permissions: Set<String> = []
        private var sites: Set<String> = []

        init(_ context: WKWebExtensionContext, owner: Extensions) {
            self.context = context
            self.owner = owner
            super.init()
            _ = news(of: context)
            for name in [WKWebExtensionContext.permissionsWereGrantedNotification,
                         WKWebExtensionContext.grantedPermissionsWereRemovedNotification,
                         WKWebExtensionContext.permissionMatchPatternsWereGrantedNotification,
                         WKWebExtensionContext.grantedPermissionMatchPatternsWereRemovedNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(changed), name: name, object: context)
            }
        }

        /// What it holds now that it didn't when last looked at.
        private func news(of context: WKWebExtensionContext) -> (permissions: [String], sites: [WKWebExtension.MatchPattern]) {
            let permissions = Set(context.grantedPermissions.keys.map(\.rawValue))
            let sites = Array(context.grantedPermissionMatchPatterns.keys)
            defer { self.permissions = permissions; self.sites = Set(sites.map(\.string)) }
            return (permissions.filter { !self.permissions.contains($0) }, sites.filter { !self.sites.contains($0.string) })
        }

        @objc private func changed() {
            // Unloaded, or another context in its place: what this one
            // still says is nobody's answer.
            guard let context, let owner, owner.contexts[context.uniqueIdentifier] === context else { return }
            let new = news(of: context)
            ExtensionOptionalGrants.given(permissions: new.permissions, sites: new.sites, to: context, in: owner.defaults)
            ExtensionOptionalGrants.strike(context, in: owner.defaults)
        }
    }
}
