import SwiftUI

// The question before a coding agent submits a form in a tab of yours
// (AgentAsk), as a card: who asks, what would be sent as the page has it
// now, and the two answers. It stands beside the button it is about, which
// is outlined (AgentMarks), and goes along as the page scrolls. With the
// button out of sight, or nothing to stand beside, the same card comes up
// at the window's foot and names the button instead.
//
// What would be sent is read from the form as you'd see it: each field by
// its label, an empty one said to be, and never what a secret field holds.
// Lun's own drawing, over the page: nothing the page can see or press.

/// What a form would send, field by field.
struct AgentAskForm: Equatable {
    struct Field: Equatable {
        let label: String
        let value: Value
    }

    enum Value: Equatable {
        case text(String)
        case empty
        /// Filled in, and not to be shown: a password, a card, a code.
        case secret

        var said: String {
            switch self {
            case .text(let text): return text
            case .empty: return "Empty"
            case .secret: return "Filled in, hidden"
            }
        }
    }

    /// The most fields said one by one; the rest are counted.
    static let most = 6

    var fields: [Field]
    /// Every field there is, those past the ones read among them.
    var count: Int
    var more: Int { max(0, count - min(fields.count, Self.most)) }

    init(fields: [Field], count: Int? = nil) {
        self.fields = fields
        self.count = max(count ?? fields.count, fields.count)
    }

    /// As the page says it (PageScripts.asked); nil with no form there.
    /// `typing` is what the agent would type in its own field first, in the
    /// place of what it holds or after it.
    init?(_ page: [String: Any], typing: (text: String, replace: Bool)? = nil) {
        guard let list = page["fields"] as? [[String: Any]] else { return nil }
        let own = page["own"] as? Int
        let fields = list.enumerated().map { index, field in
            var text = field["value"] as? String ?? ""
            var filled = field["filled"] as? Bool == true
            if index == own, let typing {
                text = Self.clean(typing.replace ? typing.text : text + typing.text)
                filled = !(typing.replace && typing.text.isEmpty)
            }
            let label = Self.clean(field["label"] as? String ?? "")
            let value: Value = field["secret"] as? Bool == true ? (filled ? .secret : .empty) : text.isEmpty ? .empty : .text(Self.clean(text))
            return Field(label: label.isEmpty ? "No label" : label, value: value)
        }
        self.init(fields: fields, count: page["count"] as? Int)
    }

    /// The page's words on one line, without what would turn or hide them.
    private static func clean(_ text: String) -> String {
        let kept = text.unicodeScalars.filter { ![.control, .format].contains($0.properties.generalCategory) || $0 == "\n" || $0 == "\t" }
        return String(String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
    }
}

extension PageScripts {
    /// Where the element under `key` is now, and what its form would send.
    static func asked(key: String, snap: Int, index: Int) -> String {
        call(askedBody, [key, snap, index])
    }

    /// What the form last made ready to go would send (Forms.swift keeps
    /// which one that is): the one held as it leaves the page (AgentAsk).
    static let sending = call(askedBody, [])

    private static let askedBody = #"""
    (function (key, snap, i) {
      // From an earlier read too, where handles outlive the next one.
      var kept = typeof keptRead === 'function' ? keptRead(key, snap) : globalThis[key];
      var el = kept && kept.snap === snap ? kept.els[i] : null;
      if (key === undefined) el = globalThis.__searchLeaving && globalThis.__searchLeaving.deref();
      if (!el || !el.isConnected) return JSON.stringify({ gone: true });
      var r = el.getBoundingClientRect(), out = { box: [r.left, r.top, r.width, r.height] };
      var form = key === undefined ? el : el.form || (el.closest && el.closest('form'));
      if (!form || !visible(el)) return JSON.stringify(out);
      out.fields = [];
      out.count = 0;
      Array.prototype.forEach.call(form.elements, function (f) {
        if (!/^(INPUT|TEXTAREA|SELECT)$/.test(f.tagName) || f.matches(':disabled')) return;
        var kind = (f.type || '').toLowerCase(), tick = kind === 'checkbox' || kind === 'radio';
        if (/^(hidden|submit|button|reset|image)$/.test(kind)) return;
        // A ticked box is often hidden under one the page draws itself.
        if (!visible(f) && !(tick && f.checked)) return;
        if (kind === 'radio' && !f.checked) return;
        out.count++;
        if (out.fields.length >= 24) return;
        var said = { label: name(f) || squash(f.getAttribute('placeholder')) || squash(f.name) };
        if (kind === 'radio') {
          var set = f.closest('fieldset'), legend = set && set.querySelector('legend');
          said.value = said.label;
          said.label = legend ? squash(legend.innerText) : squash(f.name);
        } else if (kind === 'checkbox') said.value = f.checked ? 'Yes' : 'No';
        else if (kind === 'file') said.value = Array.prototype.map.call(f.files || [], function (x) { return x.name; }).join(', ');
        else if (f.tagName === 'SELECT') said.value = Array.prototype.map.call(f.selectedOptions, function (o) { return squash(o.text); }).join(', ');
        else if (secret(f)) { said.secret = true; said.filled = f.value !== ''; }
        else said.value = String(f.value).slice(0, 300);
        if (f === el) out.own = out.fields.length;
        out.fields.push(said);
      });
      return JSON.stringify(out);
    })
    """#
}

/// The question, wherever it stands.
struct AgentAskCard: View {
    let tab: Tab
    let question: AgentAsk.Question
    /// Beside the button, which says itself which one it is.
    var beside = false
    /// Not pressed by a click already on its way to the page as it came up.
    @State private var ready = false

    static let width: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    AgentDot(lit: true)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                    Text(question.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !beside {
                    Text(question.place)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .padding(.leading, 14)
                }
            }
            if let form = question.form, !form.fields.isEmpty { fields(form) }
            if !question.waiting {
                Text(AgentAsk.Question.stopped)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Pill("Don’t Submit", large: true) { AgentAsk.shared.deny(tab) }
                Pill("Submit", filled: true, large: true) { AgentAsk.shared.allow(tab) }
            }
            .allowsHitTesting(ready)
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.float, style: .continuous))
        .task(id: ObjectIdentifier(question)) {
            ready = false
            try? await Task.sleep(for: .milliseconds(400))
            ready = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question.title)
    }

    private func fields(_ form: AgentAskForm) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(form.fields.prefix(AgentAskForm.most).enumerated()), id: \.offset) { _, field in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(field.label)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .frame(width: 92, alignment: .leading)
                    Text(field.value.said)
                        .foregroundStyle(shown(field.value) ? Palette.ink : Palette.muted)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .help("\(field.label): \(field.value.said)")
                .accessibilityElement(children: .combine)
            }
            if form.more > 0 {
                Text(form.more == 1 ? "And 1 more field" : "And \(form.more) more fields")
                    .foregroundStyle(Palette.muted)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Palette.fill))
    }

    private func shown(_ value: AgentAskForm.Value) -> Bool {
        if case .text = value { return true }
        return false
    }
}

/// The card over a page of yours, beside what it is about.
struct AgentAskLayer: View {
    @ObservedObject var tab: Tab
    let page: CGRect
    @ObservedObject private var asks = AgentAsk.shared
    @ObservedObject private var marks = AgentMarks.shared

    var body: some View {
        let mark = marks.marks[tab.id].flatMap { $0.held ? $0 : nil }
        Beside(box: mark.map { AgentMarks.shown($0.box, scale: AgentMarks.scale(tab)) } ?? .zero) {
            if mark != nil, let question = asks.question(for: tab) {
                AgentAskCard(tab: tab, question: question, beside: true)
                    .transition(.card)
            }
        }
        .frame(width: page.width, height: page.height, alignment: .topLeading)
        .offset(x: page.minX, y: page.minY)
        .animation(Motion.quick, value: mark == nil)
    }
}

/// Puts a card by a box without covering it: under it, else at its right,
/// at its left or over it, whichever has the room, and never past the edges.
struct Beside: Layout {
    let box: CGRect
    static let gap: CGFloat = 8
    static let edge: CGFloat = 8

    static func place(_ size: CGSize, by box: CGRect, in page: CGSize) -> CGPoint {
        let right = page.width - edge - size.width, foot = page.height - edge - size.height
        let x = max(edge, min(box.minX, right)), y = max(edge, min(box.minY, foot))
        if box.maxY + gap <= foot { return CGPoint(x: x, y: box.maxY + gap) }
        if box.maxX + gap <= right { return CGPoint(x: box.maxX + gap, y: y) }
        if box.minX - gap - size.width >= edge { return CGPoint(x: box.minX - gap - size.width, y: y) }
        if box.minY - gap - size.height >= edge { return CGPoint(x: x, y: box.minY - gap - size.height) }
        return CGPoint(x: x, y: max(edge, foot))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let at = Self.place(size, by: box, in: bounds.size)
            view.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), proposal: ProposedViewSize(size))
        }
    }
}
