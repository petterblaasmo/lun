import AppKit
import SwiftUI

// What an agent did, once it is done, from its steps (LabSteps): a short
// summary written for people, a sentence a site ("Signed in on
// fjord.example, filled in 3 fields and pressed “Book”."), the sites it
// only looked at, what didn't work, and what it left open; and under it,
// folded, the detail: the pages it went to, the fields it changed (what
// each held before → after, a secret field only as bullets), and what it
// pressed. From its Done row (AgentDone), with Copy, so what it did can be
// checked, or pasted to someone, without reading every step.

struct AgentSummary: Equatable {
    struct Field: Equatable {
        let element: String
        let before: String
        var after: String
    }

    /// What it did on one site, in the order it came to them.
    struct Site: Equatable {
        let host: String
        var signedIn = false
        /// The fields it filled in, by name: not the ones it signed in with.
        var filled: [String] = []
        /// What it pressed, by name: not the button it signed in with.
        var pressed: [String] = []
        var did: Bool { signedIn || !filled.isEmpty || !pressed.isEmpty }
    }

    private(set) var pages: [String] = []
    private(set) var fields: [Field] = []
    private(set) var pressed: [String] = []
    private(set) var sites: [Site] = []
    /// Steps that failed and weren't done after all.
    private(set) var failed = 0

    /// Only the steps that worked count, but for `failed`. `host` names the
    /// site of a tab it worked in without going anywhere (a tab of yours).
    init(_ steps: LabSteps, host: (Tab.ID) -> String? = { _ in nil }) {
        var tabs: [Tab.ID: String] = [:]
        var opened: String?
        /// The site it was on last, for a step that names no page.
        var current: String?
        // Per site: the fields filled since the last press, and whether one
        // was a secret, so the press after them may be a sign-in.
        var since: [String: [String]] = [:]
        var secret: Set<String> = []
        func site(_ name: String) -> Int {
            if let at = sites.firstIndex(where: { $0.host == name }) { return at }
            sites.append(Site(host: name))
            return sites.count - 1
        }
        let all = steps.all
        for (index, step) in all.enumerated() {
            let tool = AgentPhrases.name(step.verb)
            if let error = step.error {
                // Done after all, a step later: not worth saying.
                let redone = all[(index + 1)...].contains {
                    $0.error == nil && $0.verb == step.verb && $0.target == step.target && $0.name == step.name
                }
                if !redone, error != "stopped" { failed += 1 }
                continue
            }
            guard step.done else { continue }
            let place: String? = {
                if tool == "open_tab" || tool == "navigate" {
                    let name = LabSteps.host(step.target)
                    guard !name.isEmpty else { return nil }
                    if let tab = step.tab { tabs[tab] = name } else { opened = name }
                    return name
                }
                guard let tab = step.tab else { return current }
                if let known = tabs[tab] { return known }
                // A tab first heard of after open_tab: the page it opened.
                let name = opened ?? host(tab)
                opened = nil
                if let name { tabs[tab] = name }
                return name
            }()
            if let place {
                _ = site(place)
                current = place
            }
            switch tool {
            case "open_tab", "navigate":
                if !step.target.isEmpty, !pages.contains(step.target) { pages.append(step.target) }
            case "click":
                // The same thing pressed again and again, once.
                if let element = step.element, pressed.last != element { pressed.append(element) }
                if let place {
                    let at = site(place)
                    if secret.contains(place), Self.signsIn(step.name, fields: since[place, default: []]) {
                        sites[at].signedIn = true
                        sites[at].filled.removeAll { since[place, default: []].contains($0) }
                    } else if let name = step.name, sites[at].pressed.last != name {
                        sites[at].pressed.append(name)
                    }
                    since[place] = []
                    secret.remove(place)
                }
            case "type", "select_option":
                let secretly = step.after == LabSteps.bullets
                if let place, let name = step.name, secretly || step.before != step.after {
                    let at = site(place)
                    if secretly { secret.insert(place) }
                    if !sites[at].filled.contains(name) { sites[at].filled.append(name) }
                    since[place, default: []].append(name)
                }
            default:
                break
            }
            if let element = step.element, let before = step.before, let after = step.after {
                // A field changed twice: what it held first, what it holds last.
                if let at = fields.firstIndex(where: { $0.element == element }) {
                    fields[at].after = after
                } else {
                    fields.append(Field(element: element, before: before, after: after))
                }
            }
        }
        fields.removeAll { $0.before == $0.after && $0.before != LabSteps.bullets }
    }

    /// Nothing opened, changed or pressed: no Done for it (AgentDone).
    var isEmpty: Bool { pages.isEmpty && fields.isEmpty && pressed.isEmpty && sites.isEmpty }

    /// A press after a secret was typed is a sign-in when the button says
    /// so, or the form held one other field at most (a name or an email).
    static func signsIn(_ button: String?, fields: [String]) -> Bool {
        let words = (button ?? "").lowercased()
        if ["sign in", "sign-in", "signin", "log in", "login", "log on", "continue", "next", "verify"].contains(where: words.contains) {
            return true
        }
        return Set(fields).count <= 2
    }

    /// One or two plain sentences, never more: what it did, on two sites
    /// at most and how many more, or where it looked when it did nothing
    /// there; then what didn't work and what it left open. The rest is in
    /// the detail.
    func sentence(left: Int = 0) -> String {
        let worked = sites.filter(\.did)
        let looked = sites.filter { !$0.did }.map(\.host)
        let first: String
        if !worked.isEmpty {
            var clauses = worked.prefix(2).map(Self.clause)
            if worked.count > 2 {
                let more = worked.count - 2
                clauses.append("worked on \(more == 1 ? "1 more site" : "\(more) more sites")")
            }
            first = clauses.joined(separator: ", then ")
        } else if !looked.isEmpty {
            first = "looked at " + Self.list(looked, most: 3)
        } else {
            // Nothing tied to a site: what it changed, if anything.
            var parts: [String] = []
            if !fields.isEmpty { parts.append(fields.count == 1 ? "changed 1 field" : "changed \(fields.count) fields") }
            if !pressed.isEmpty { parts.append("pressed " + Self.list(pressed, most: 2)) }
            first = parts.isEmpty ? "it didn't open or change anything" : Self.list(parts, most: 2)
        }
        var then: [String] = []
        if failed > 0 { then.append(failed == 1 ? "1 step didn't work" : "\(failed) steps didn't work") }
        if left > 0 { then.append(left == 1 ? "it left 1 page open" : "it left \(left) pages open") }
        let second = then.isEmpty ? "" : " " + Self.capitalized(then.joined(separator: ", and ")) + "."
        return Self.capitalized(first) + "." + second
    }

    /// "signed in on fjord.example, filled in 3 fields and pressed “Book”"
    private static func clause(_ site: Site) -> String {
        var parts: [String] = []
        if site.signedIn { parts.append("signed in on \(site.host)") }
        if !site.filled.isEmpty {
            parts.append(site.filled.count == 1 ? "filled in \(LabSteps.quoted(site.filled[0]))"
                                                : "filled in \(site.filled.count) fields")
        }
        if !site.pressed.isEmpty { parts.append("pressed " + list(site.pressed.map(LabSteps.quoted), most: 2)) }
        // Said where it did it, once: "on fjord.example" unless signing in said so.
        if !site.signedIn { parts[0] += " on \(site.host)" }
        return list(parts, most: parts.count)
    }

    /// "a", "a and b", "a, b and c", "a, b and 2 more".
    static func list(_ items: [String], most: Int) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        if items.count > most {
            let more = items.count - most
            return items.prefix(most).joined(separator: ", ") + " and \(more) more"
        }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// As Copy gives it: the summary, then the detail.
    func text(client: String, left: Int = 0) -> String {
        var lines = ["\(client): \(sentence(left: left))"]
        if !pages.isEmpty {
            lines.append("Pages (\(pages.count)):")
            lines += pages.map { "- \($0)" }
        }
        if !fields.isEmpty {
            lines.append("Fields changed (\(fields.count)):")
            lines += fields.map { "- \($0.element): \($0.before) → \($0.after)" }
        }
        if !pressed.isEmpty {
            lines.append("Pressed (\(pressed.count)):")
            lines += pressed.map { "- \($0)" }
        }
        return lines.joined(separator: "\n")
    }
}

/// What it did, from its Done: the summary in a sentence or two, its pages
/// where they aren't listed under it already, the detail folded under
/// "Details", Copy, and the way to put it away, in every style.
struct AgentSummaryPanel: View {
    let done: AgentDone.Done
    /// Its pages listed here too: from the pill or the mark, where nothing
    /// lists them.
    var pages = false
    @ObservedObject private var dones = AgentDone.shared
    @State private var detail = false

    var body: some View {
        let summary = done.summary
        let left = done.left
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                Text("\(done.name) is done")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                CardButton(title: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary.text(client: done.name, left: left.count), forType: .string)
                }
                .help("Copy what it did, with the detail")
            }
            Text(summary.sentence(left: left.count))
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if pages, !left.isEmpty {
                VStack(spacing: 0) {
                    ForEach(left) { tab in
                        AgentPageRow(tab: tab, client: done.name, need: nil) { [done] in
                            if let browser = done.browser { AgentLab.shared.watch(tab, client: done.name, in: browser) }
                            dones.showSummary(false, for: done)
                        }
                    }
                }
                // A row's own inset, out of the panel's: its icon under the check.
                .padding(.horizontal, -10)
            }
            if !summary.pages.isEmpty || !summary.fields.isEmpty || !summary.pressed.isEmpty {
                DisclosureGroup(isExpanded: $detail) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            section("Pages", summary.pages.map { Text($0) })
                            section("Fields changed", summary.fields.map { field in
                                Text("\(field.element)  ").foregroundColor(Palette.muted)
                                    + Text("\(field.before) → \(field.after)").foregroundColor(Palette.ink)
                            })
                            section("Pressed", summary.pressed.map { Text($0) })
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                    }
                    .frame(maxHeight: 180)
                } label: {
                    Text("Details")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
            }
            HStack {
                Spacer(minLength: 0)
                CardButton(title: left.isEmpty ? "Put Away" : left.count == 1 ? "Close Its Page" : "Close Its \(left.count) Pages") {
                    dones.close(done)
                }
            }
        }
        .padding(14)
        .animation(Motion.quick, value: detail)
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [Text]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(title) (\(rows.count))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                ForEach(rows.indices, id: \.self) { index in
                    rows[index].lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }
}
