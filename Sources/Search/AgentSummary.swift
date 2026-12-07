import AppKit
import SwiftUI

// What an agent did, once it is done, from its steps (LabSteps): the pages
// it went to, the fields it changed (what each held before → after, a
// secret field only as bullets), and what it pressed. From its Done card
// (AgentDone), with Copy, so what it did can be checked, or pasted to
// someone, without reading every step.

struct AgentSummary: Equatable {
    struct Field: Equatable {
        let element: String
        let before: String
        var after: String
    }

    private(set) var pages: [String] = []
    private(set) var fields: [Field] = []
    private(set) var pressed: [String] = []

    /// Only the steps that worked count.
    init(_ steps: LabSteps) {
        for step in steps.all where step.done && step.error == nil {
            switch step.verb {
            case "open_tab", "navigate":
                if !step.target.isEmpty, !pages.contains(step.target) { pages.append(step.target) }
            case "click":
                // The same thing pressed again and again, once.
                if let element = step.element, pressed.last != element { pressed.append(element) }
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

    var isEmpty: Bool { pages.isEmpty && fields.isEmpty && pressed.isEmpty }

    /// As Copy gives it.
    func text(client: String) -> String {
        var lines = ["\(client), done:"]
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
        if isEmpty { lines.append("Nothing changed.") }
        return lines.joined(separator: "\n")
    }
}

/// The summary from Done: Copy, ×, and its three lists.
struct AgentSummaryPanel: View {
    let done: AgentDone.Done

    var body: some View {
        let summary = done.summary
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("What \(done.client) did")
                    .foregroundStyle(LabColours.text)
                Spacer(minLength: 0)
                DevTextButton(title: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary.text(client: done.client), forType: .string)
                }
                DevIconButton(symbol: "xmark", help: "Close") { AgentDone.shared.showSummary(false, for: done) }
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay(alignment: .bottom) { LabColours.line.frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if summary.isEmpty {
                        Text("It went to no page, changed no field and pressed nothing.")
                            .foregroundStyle(LabColours.muted)
                    }
                    section("Pages", summary.pages.map { Text($0) })
                    section("Fields changed", summary.fields.map { field in
                        Text("\(field.element)  ").foregroundColor(LabColours.muted)
                            + Text("\(field.before) → \(field.after)").foregroundColor(LabColours.text)
                    })
                    section("Pressed", summary.pressed.map { Text($0) })
                }
                .font(.system(size: 12))
                .foregroundStyle(LabColours.text)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(LabColours.raised)
        .overlay(alignment: .top) { LabColours.line.frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func section(_ title: String, _ rows: [Text]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(title) (\(rows.count))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LabColours.muted)
                ForEach(rows.indices, id: \.self) { index in
                    rows[index].lineLimit(1).truncationMode(.middle)
                }
            }
        }
    }
}
