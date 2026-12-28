import Foundation

// Two ways to tidy a space's row, in the menu of the column's empty space
// (ColumnMenu.swift): the pages open twice closed down to one each, and the
// loose tabs of a site you have many of gathered in a group. Each line is
// only there when it has something to do, and each is one step for ⌘Z.

@MainActor
enum TidyTabs {
    /// This many loose tabs of a site are worth a group.
    static let enough = 3

    /// Posted with the browser once its loose tabs have been gathered.
    static let grouped = Notification.Name("LunTabsGrouped")

    /// The menu's lines for the row as it stands. What each does is worked
    /// out again when it is chosen: the row may have moved on.
    static func lines(for browser: Browser) -> [(title: String, run: () -> Void)] {
        var lines: [(title: String, run: () -> Void)] = []
        let doubles = browser.duplicateTabs().count
        if doubles > 0 {
            lines.append((doubles == 1 ? "Close Duplicate Tab" : "Close \(doubles) Duplicate Tabs",
                          { [weak browser] in browser?.closeDuplicateTabs() }))
        }
        if !browser.tabsBySite().isEmpty {
            lines.append(("Group Tabs by Site", { [weak browser] in browser?.groupTabsBySite() }))
        }
        return lines
    }

    // MARK: - one page

    /// What makes two tabs the same page: history's identity of the address,
    /// and its fragment where that can be a page of its own. A web app keeps
    /// where you are there ("#/invoices/4", "#inbox"), and does it on its
    /// front page; "/guide#install" is a place on a page.
    static func page(_ url: URL) -> String {
        let page = History.identity(for: url)
        guard let fragment = url.fragment, !fragment.isEmpty else { return page }
        let place = url.path().last.map { $0 != "/" } ?? false
            && !fragment.contains { "/!=?&".contains($0) }
        return place ? page : page + "#" + fragment
    }

    // MARK: - one site

    /// The site a tab is on, by its host without www.: two servers on this
    /// Mac are two sites, by their ports.
    static func site(_ url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return Address.withoutWWW(host) + (url.port.map { ":\($0)" } ?? "")
    }

    /// A site's name, as the field and a Boost say it: "GitHub", "Example".
    /// A number or a server on this Mac goes by its address.
    static func name(of site: String) -> String {
        if let known = KnownSites.name(of: site) { return known }
        guard site.contains(where: \.isLetter), site.contains("."), !site.contains(":") else { return site }
        return Boost.siteName(Hosts.display(site))
    }
}

extension Browser {
    /// The tabs of this space's row whose page is open in another of its
    /// tabs, which stays: the one in front, else the one used last.
    func duplicateTabs() -> [Tab] {
        var copies: [String: [Tab]] = [:]
        // A pin at rest is a place to go, not a page that is open.
        for tab in tabs where !(tab.pin != nil && tab.asleep) {
            guard let url = tab.address, tab.isWeb, ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { continue }
            copies[TidyTabs.page(url), default: []].append(tab)
        }
        var going = Set<Tab.ID>()
        for same in copies.values where same.count > 1 {
            guard let kept = same.max(by: { usedBefore($0, $1) }) else { continue }
            for tab in same where tab !== kept && staysOpen(tab, beside: kept) == nil { going.insert(tab.id) }
        }
        return tabs.filter { going.contains($0.id) }
    }

    private func usedBefore(_ one: Tab, _ other: Tab) -> Bool {
        func rank(_ tab: Tab) -> (Int, Date) {
            (tab.id == activeID ? 3 : visibleTabIDs.contains(tab.id) ? 2 : tab.looked ? 1 : 0, tab.touched)
        }
        let (a, b) = (rank(one), rank(other))
        return a.0 == b.0 ? a.1 < b.1 : a.0 < b.0
    }

    /// Why a page open twice keeps this copy of it, nil when it can go. What
    /// you said to keep stays, and so does anything a close would cut off,
    /// or that ⌘Z could not bring back.
    private func staysOpen(_ tab: Tab, beside kept: Tab) -> String? {
        if visibleTabIDs.contains(tab.id) || twinOnScreen(tab) { return "on screen" }
        if tab.pin != nil { return "pinned" }
        if tab.name != nil { return "named" }
        if tab.shy { return "private" }
        if split(for: tab) != nil { return "in a split" }
        // Out of a group only for a copy in that same group: a group is a
        // section you made, and what is in it is there on purpose.
        if let group = group(of: tab), group != self.group(of: kept) { return "in a group" }
        if tab.bench || tab.agentWorking || AgentControl.shared.name(on: tab) != nil { return "an agent's" }
        if tab.recording { return "being recorded" }
        // A field typed in by hand (PageDrafts): asked without a wait, so
        // the line's number is the number that goes.
        if tab.holdsTyped || tab.built?.draftFrames.isEmpty == false { return Browser.typedReason }
        return busy(tab)
    }

    /// Remembered as one, so one ⌘Z or Reopen brings them all back. From the
    /// bottom up, as Close Tabs Below goes, so they come back in order.
    func closeDuplicateTabs() {
        let going = duplicateTabs()
        guard !going.isEmpty else { return }
        closingTogether(.tabs) { _ in
            for tab in going.reversed() { close(tab) }
        }
    }

    /// The loose tabs of each site with enough of them, in the row's order.
    /// None with tab groups off, nor in a private window, which has none.
    func tabsBySite() -> [(site: String, tabs: [Tab])] {
        guard prefs.usesTabGroups, !isPrivate else { return [] }
        var order: [String] = []
        var loose: [String: [Tab]] = [:]
        for tab in tabs where tab.pin == nil && !tab.shy && !tab.bench && group(of: tab) == nil && split(for: tab) == nil {
            guard let site = tab.address.flatMap(TidyTabs.site) else { continue }
            if loose[site] == nil { order.append(site) }
            loose[site, default: []].append(tab)
        }
        return order.compactMap { site in
            guard let here = loose[site], here.count >= TidyTabs.enough else { return nil }
            return (site, here)
        }
    }

    /// A group for each, by its site's name, or the group it already has
    /// from the last time.
    func groupTabsBySite() {
        let sites = tabsBySite()
        guard !sites.isEmpty else { return }
        let names = sites.map { TidyTabs.name(of: $0.site) }
        undoableMove {
            for ((site, here), name) in zip(sites, names) {
                // Two sites said the same way (docs.example.com and
                // mail.example.com), or a group of something else by that
                // name: the address tells them apart.
                let other = tabGroups.contains { group in
                    group.name == name && !tabs(in: group.id).contains { $0.address.flatMap(TidyTabs.site) == site }
                }
                let title = other || names.filter { $0 == name }.count > 1 ? Hosts.display(site) : name
                if let there = tabGroups.first(where: { $0.name == title }) {
                    move(here, toGroup: there.id)
                } else if let id = addTabGroup(containing: here) {
                    renameTabGroup(id, to: title)
                }
            }
            // Named already: not left open to be typed over.
            editingGroupID = nil
        }
        // Groups stand above the loose tabs, so the one in front may have
        // been pushed out of sight. Once its row is laid out, and again when
        // a column that had room for them all until now has begun to scroll.
        for wait in [0, 0.35] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                NotificationCenter.default.post(name: TidyTabs.grouped, object: self)
            }
        }
    }
}
