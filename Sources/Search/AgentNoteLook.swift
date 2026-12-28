import AppKit
import SwiftUI

// Pointing at a page and writing notes on it for a coding agent (AgentNotes),
// as it looks: the element under the pointer outlined with what it is; a card
// beside the one you click, to write on; each note's element with its number
// after that; and a bar at the page's foot that says when they go. Outlines
// and cards are the ones an agent's own marks and questions have
// (AgentMarks, AgentAskCard).

/// Over a page of yours, on the stage where the page is.
struct AgentNoteLayer: View {
    @ObservedObject var tab: Tab
    let page: CGRect
    @ObservedObject private var notes = AgentNotes.shared

    private var pointing: Bool { notes.pointing == tab.id }

    var body: some View {
        let mine = notes.notes.filter { $0.tab == tab.id }
        let draft = notes.draft.flatMap { $0.tab == tab.id ? $0 : nil }
        ZStack(alignment: .topLeading) {
            if pointing { AgentNotePointer(notes: notes, writing: draft != nil) }
            if !notes.moving.contains(tab.id) {
                ZStack(alignment: .topLeading) {
                    if pointing, draft == nil, let hover = notes.hover {
                        AgentNoteHover(spot: hover, box: shown(hover.box), page: page.size)
                    }
                    ForEach(mine) { note in
                        if draft?.id != note.id, let box = sight(note.id) {
                            AgentNotePin(note: note, number: (notes.notes.firstIndex { $0.id == note.id } ?? 0) + 1, box: box, page: page.size, open: pointing)
                        }
                    }
                    if let draft, let box = sight(draft.id) {
                        AgentOutline()
                            .frame(width: box.width, height: box.height)
                            .offset(x: box.minX, y: box.minY)
                            .allowsHitTesting(false)
                    }
                }
                .transition(.opacity)
            }
            Beside(box: draft.flatMap { sight($0.id) } ?? CGRect(x: page.width / 2 - AgentNoteCard.width / 2, y: page.height / 3, width: 0, height: 0)) {
                if let draft {
                    AgentNoteCard(draft: draft)
                        .id(draft.id)
                        .transition(.card)
                }
            }
            // Clear of the bar, which would lie over its buttons.
            .padding(.bottom, pointing ? AgentNoteBar.room : 0)
            if pointing {
                AgentNoteBar(page: page.size)
                    .padding(.bottom, AgentNoteBar.foot)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.bar(.bottom))
            }
        }
        .frame(width: page.width, height: page.height, alignment: .topLeading)
        .clipped()
        .offset(x: page.minX, y: page.minY)
        .animation(Motion.quick, value: draft?.id)
        .animation(Motion.quick, value: notes.moving)
        .animation(Motion.quick, value: mine.map(\.id))
        .animation(Motion.settle, value: pointing)
    }

    private func shown(_ box: CGRect) -> CGRect { AgentMarks.shown(box, scale: AgentMarks.scale(tab)) }

    /// Where a note's element is, if any of it is in sight.
    private func sight(_ id: Int) -> CGRect? {
        notes.boxes[id].map(shown).flatMap { CGRect(origin: .zero, size: page.size).intersects($0) ? $0 : nil }
    }
}

/// The element under the pointer, and what it is.
private struct AgentNoteHover: View {
    let spot: AgentNotes.Spot
    let box: CGRect
    let page: CGSize
    @Environment(\.spaceTint) private var tint

    var body: some View {
        ZStack(alignment: .topLeading) {
            AgentOutline()
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
            Tag(box: box, page: page) {
                Text(spot.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Text("\(Int(spot.box.width.rounded())) × \(Int(spot.box.height.rounded()))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Palette.muted)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A small card by an element's corner: over it, else under, else in it,
/// and never past the page's edges.
private struct Tag<Content: View>: View {
    let box: CGRect
    let page: CGSize
    @ViewBuilder let content: Content
    @State private var width: CGFloat = 0
    static var height: CGFloat { 24 }

    var body: some View {
        let over = box.minY - Self.height - 5, under = box.maxY + 5
        HStack(spacing: 7) { content }
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: Self.height)
            .fixedSize()
            .elevated(.lift, in: Capsule())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .offset(x: max(4, min(box.minX, page.width - width - 4)),
                    y: over >= 4 ? over : under + Self.height <= page.height - 4 ? under : max(4, box.minY + 5))
    }
}

/// A note's element, its number on it, and while you point the note too.
/// Clicked, it opens again.
private struct AgentNotePin: View {
    let note: AgentNotes.Note
    let number: Int
    let box: CGRect
    let page: CGSize
    let open: Bool
    @Environment(\.spaceTint) private var tint

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape.inset(by: -0.5).strokeBorder(Color.white.opacity(0.6), lineWidth: 2.5)
                .overlay(shape.strokeBorder(AgentOutline.colour(tint), lineWidth: 1.5))
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
            Tag(box: box, page: page) {
                Button { AgentNotes.shared.edit(note.id) } label: {
                    HStack(spacing: 7) {
                        Text("\(number)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Palette.ink)
                        if open {
                            Text(note.text.replacingOccurrences(of: "\n", with: " "))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.soft)
                                .truncationMode(.tail)
                                .frame(maxWidth: 280, alignment: .leading)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(Gives(to: 0.98))
                .help(note.text)
                .accessibilityLabel("Note \(number) on \(note.title): \(note.text)")
            }
        }
    }
}

/// The card a note is written on.
struct AgentNoteCard: View {
    let draft: AgentNotes.Draft
    @ObservedObject private var notes = AgentNotes.shared
    @FocusState private var typing: Bool

    static let width: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(draft.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let source = draft.source {
                    Text(source)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(-1)
                        .help("Where it is in the source, as the page says")
                }
            }
            TextField("", text: text, prompt: Text("What should change?").foregroundStyle(Palette.muted), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .lineLimit(2...6)
                .focused($typing)
                .onSubmit { notes.save() }
                .onExitCommand { notes.cancel() }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: Radius.row, style: .continuous).fill(Palette.fill))
                .accessibilityLabel("Note on \(draft.title)")
            HStack(spacing: 8) {
                if draft.again { Pill("Remove", large: true) { notes.remove(draft.id) } }
                Spacer(minLength: 0)
                Pill("Cancel", large: true) { notes.cancel() }
                Pill(draft.again ? "Save" : "Add", filled: true, large: true) { notes.save() }
                    .disabled(empty)
                    .opacity(empty ? 0.5 : 1)
            }
        }
        .padding(12)
        .frame(width: Self.width, alignment: .leading)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.float, style: .continuous))
        .onAppear { typing = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note for the agent")
    }

    private var empty: Bool { (notes.draft?.text ?? "").allSatisfy(\.isWhitespace) }

    private var text: Binding<String> {
        Binding(get: { notes.draft?.id == draft.id ? notes.draft?.text ?? "" : draft.text },
                set: { new in if notes.draft?.id == draft.id { notes.draft?.text = new } })
    }
}

/// In the line under a dev page: starts pointing, and says how many notes
/// wait for the agent.
struct AgentNoteChip: View {
    let tab: Tab
    @ObservedObject private var notes = AgentNotes.shared
    @Environment(\.greys) private var greys

    var body: some View {
        let count = notes.notes.count, on = notes.pointing == tab.id
        Button { notes.toggle(tab) } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus.bubble").font(.system(size: 11, weight: .medium))
                if count > 0 { Text(count == 1 ? "1 note" : "\(count) notes") }
            }
        }
        .buttonStyle(FootChip(on: on))
        .shortcutHelp("Notes for Agent", "view.agentNotes")
        .accessibilityLabel("Notes for Agent")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// At the page's foot while you point: what to do, then how many there are
/// and when the agent has them.
struct AgentNoteBar: View {
    /// Under it, and what it takes of the page's foot in all.
    static let foot: CGFloat = 16, room: CGFloat = 60

    let page: CGSize
    @ObservedObject private var notes = AgentNotes.shared
    @ObservedObject private var agents = AgentControl.shared
    @State private var copied = false

    var body: some View {
        let count = notes.notes.count
        let goes = notes.goes
        HStack(spacing: 14) {
            HStack(spacing: 9) {
                AgentDot(lit: true)
                Text(count == 0 ? "Click what you want changed" : count == 1 ? "1 note" : "\(count) notes")
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.ink)
                if page.width >= 560 {
                    Text(count == 0 ? "Press ↑ for the box around it" : goes ?? "Copy them into your agent’s chat")
                        .foregroundStyle(Palette.muted)
                }
            }
            .font(.system(size: 13))
            .lineLimit(1)
            HStack(spacing: 8) {
                if count > 0 {
                    Pill(copied ? "Copied" : "Copy", filled: goes == nil, large: true) {
                        notes.copy()
                        copied = true
                    }
                }
                Pill("Done", filled: count == 0 || goes != nil, large: true) { notes.done() }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .fixedSize()
        .elevated(.float, in: Capsule())
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notes for the agent")
    }
}

/// The pointer and the keys while you point: over the page, which gets
/// neither. A scroll goes on to the page.
struct AgentNotePointer: NSViewRepresentable {
    let notes: AgentNotes
    let writing: Bool

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        // The keys back from the card once it has gone.
        if view.writing, !writing { DispatchQueue.main.async { view.window?.makeFirstResponder(view) } }
        view.writing = writing
    }

    final class Surface: NSView {
        var writing = false

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !writing else { return }
            DispatchQueue.main.async { [weak self] in if let self, self.window != nil, !self.writing { window.makeFirstResponder(self) } }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                           owner: self))
        }

        override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
        override func mouseMoved(with event: NSEvent) { AgentNotes.shared.point(convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { AgentNotes.shared.point(nil) }
        override func mouseDown(with event: NSEvent) { AgentNotes.shared.choose() }
        override func scrollWheel(with event: NSEvent) { AgentNotes.shared.page?.scrollWheel(with: event) }

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 126: AgentNotes.shared.step(1)
            case 125: AgentNotes.shared.step(-1)
            case 36, 76: AgentNotes.shared.choose()
            case 53: AgentNotes.shared.done()
            default: super.keyDown(with: event)
            }
        }
    }
}
