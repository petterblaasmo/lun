import PDFKit
import SwiftUI
import WebKit

// A PDF's pages and contents, beside the PDF WebKit draws (#650).
//
// WebKit's own viewer is kept: it reads, finds, zooms, prints and fills in
// forms. What it lacks is a way round a long document, so this adds one: a
// column of the pages, small, and the document's contents where it has
// them, opened from a quiet button in the page's corner. Choosing one goes
// there through the address, `#page=N`, which WebKit's viewer follows; the
// address is replaced, not added to, so Back still leaves the PDF.
//
// The column reads its own copy of the document with PDFKit. A PDF on this
// Mac is read from its file; one from the web is asked for again by the
// page, with its cookies, as reading mode asks for a twin, so a PDF behind a
// sign-in comes the same; WebKit has it at hand and answers from its cache.

@MainActor
final class PDFPages: ObservableObject {
    enum State: Equatable {
        case reading
        case read(count: Int)
        /// Not read: too big, gone, or not a PDF after all.
        case failed
    }

    struct Entry: Identifiable, Equatable {
        let id: Int
        let title: String
        /// The page it goes to, from 0.
        let page: Int
        let depth: Int
    }

    @Published private(set) var state = State.reading
    /// The document's contents, flattened, in order; none for a PDF that
    /// has no outline.
    @Published private(set) var contents: [Entry] = []
    private(set) var document: PDFDocument?
    private var drawn: [Int: NSImage] = [:]

    /// Larger than this, the column isn't worth reading the PDF a second time.
    static let largest = 150 * 1024 * 1024

    init() {}

    /// A document already in hand, for the tests and the pictures.
    init(document: PDFDocument) { take(document) }

    func read(from web: WKWebView, address: URL) {
        state = .reading
        if address.isFileURL {
            Task.detached(priority: .userInitiated) {
                let data = try? Data(contentsOf: address, options: .mappedIfSafe)
                await MainActor.run { self.take(data.flatMap(PDFDocument.init(data:))) }
            }
            return
        }
        web.callAsyncJavaScript(PDFPages.fetch, arguments: ["largest": PDFPages.largest], in: nil, in: .defaultClient) { [weak self] result in
            let data = ((try? result.get()) as? String).flatMap { Data(base64Encoded: $0) }
            self?.take(data.flatMap(PDFDocument.init(data:)))
        }
    }

    private func take(_ document: PDFDocument?) {
        guard let document, document.pageCount > 0 else {
            state = .failed
            return
        }
        self.document = document
        contents = PDFPages.contents(of: document)
        state = .read(count: document.pageCount)
    }

    /// A page, small: drawn once, then kept while the column is open.
    func picture(_ index: Int, width: CGFloat) -> NSImage? {
        if let made = drawn[index] { return made }
        guard let page = document?.page(at: index) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let height = bounds.width > 0 ? width * bounds.height / bounds.width : width * 1.3
        // Twice over, for a Retina screen.
        let made = page.thumbnail(of: CGSize(width: width * 2, height: height * 2), for: .cropBox)
        drawn[index] = made
        return made
    }

    /// The outline, depth first: each entry with the page it goes to. One
    /// that goes nowhere in this document is left out, its children kept.
    static func contents(of document: PDFDocument) -> [Entry] {
        var out: [Entry] = []
        func walk(_ item: PDFOutline, depth: Int) {
            for index in 0..<item.numberOfChildren {
                guard let child = item.child(at: index) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty, let page = child.destination?.page, case let at = document.index(for: page),
                   at >= 0, at < document.pageCount {
                    out.append(Entry(id: out.count, title: label, page: at, depth: depth))
                }
                walk(child, depth: depth + 1)
            }
        }
        if let root = document.outlineRoot { walk(root, depth: 0) }
        return out
    }

    /// The PDF as the page has it, in base64, or null when it is larger
    /// than `largest` or isn't one. The page's own address, from the page:
    /// the request any reload of it would make.
    static let fetch = """
    var answer = await fetch(location.href.split('#')[0], { credentials: 'include', cache: 'force-cache' });
    if (!answer.ok) return null;
    var length = Number(answer.headers.get('content-length') || 0);
    if (length > largest) { if (answer.body) answer.body.cancel(); return null; }
    var bytes = new Uint8Array(await answer.arrayBuffer());
    if (bytes.length > largest || bytes.length < 5) return null;
    if (String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3], bytes[4]) !== '%PDF-') return null;
    var text = '';
    for (var i = 0; i < bytes.length; i += 32768) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
    return btoa(text);
    """

    /// Where the address goes for page `number`, from 1: the PDF's own
    /// address with `#page=` on the end, in place of the one it has.
    static func jump(_ number: Int) -> String {
        """
        var base = location.href.split('#')[0];
        var to = base + '#page=\(number)';
        // The same address again moves nothing: away and back.
        if (location.href === to) location.replace(base + '#');
        location.replace(to);
        """
    }
}

extension Tab {
    /// WebKit's viewer to page `index`, from 0.
    func showPDFPage(_ index: Int) {
        built?.evaluateJavaScript(PDFPages.jump(index + 1), in: nil, in: .defaultClient) { _ in }
    }
}

/// The button in the PDF's corner, and the column it opens.
struct PDFColumn: View {
    @ObservedObject var tab: Tab
    @State private var open: Bool
    @State private var pages: PDFPages?
    @State private var hovering = false

    /// `pages`: already read, and open on them (the drawn tests).
    init(tab: Tab, pages: PDFPages? = nil) {
        self.tab = tab
        _pages = State(initialValue: pages)
        _open = State(initialValue: pages != nil)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if open, let pages {
                PDFPagesList(pages: pages) { tab.showPDFPage($0) }
                    .frame(width: PDFPagesList.width)
                    .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                    .padding(10)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            Button {
                if pages == nil, let web = tab.built, let address = tab.address {
                    let made = PDFPages()
                    made.read(from: web, address: address)
                    pages = made
                }
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 30, height: 30)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives())
            .help(open ? "Hide Pages" : "Show Pages")
            .accessibilityLabel(open ? "Hide Pages" : "Show Pages")
            .opacity(open || hovering ? 1 : 0.55)
            .hovers($hovering)
            .padding(.top, 14)
            .padding(.leading, open ? 0 : 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Another PDF in the tab: its own pages, read when asked for.
        .onChange(of: tab.address?.absoluteString.split(separator: "#").first) { _, _ in
            pages = nil
            open = false
        }
    }
}

/// The pages, small, or the contents, in a column.
struct PDFPagesList: View {
    @ObservedObject var pages: PDFPages
    let go: (Int) -> Void
    @State private var showing = Showing.pages

    enum Showing: Hashable { case pages, contents }

    static let width: CGFloat = 188
    private static let picture: CGFloat = 120

    var body: some View {
        VStack(spacing: 0) {
            if !pages.contents.isEmpty {
                Segmented(options: [(Showing.pages, "Pages"), (Showing.contents, "Contents")], selection: $showing, wide: true)
                    .padding(10)
                Rectangle().fill(Palette.hairline).frame(height: 1)
            }
            switch pages.state {
            case .reading:
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed:
                Text("This PDF's pages can't be shown here.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .read(let count):
                ScrollView {
                    if showing == .contents && !pages.contents.isEmpty {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(pages.contents) { entry in
                                ContentsRow(entry: entry) { go(entry.page) }
                            }
                        }
                        .padding(6)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(0..<count, id: \.self) { index in
                                PageRow(pages: pages, index: index, width: PDFPagesList.picture) { go(index) }
                            }
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private struct PageRow: View {
        let pages: PDFPages
        let index: Int
        let width: CGFloat
        let go: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: go) {
                VStack(spacing: 6) {
                    Group {
                        if let picture = pages.picture(index, width: width) {
                            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit)
                        } else {
                            Palette.fill.aspectRatio(0.77, contentMode: .fit)
                        }
                    }
                    .frame(width: width)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(hovering ? Palette.ring : Palette.hairline,
                                                                            lineWidth: 1))
                    Text("\(index + 1)")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives())
            .hovers($hovering)
            .accessibilityLabel("Page \(index + 1)")
        }
    }

    private struct ContentsRow: View {
        let entry: PDFPages.Entry
        let go: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: go) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.title)
                        .font(.system(size: 12, weight: entry.depth == 0 ? .medium : .regular))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text("\(entry.page + 1)")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
                .padding(.leading, 8 + CGFloat(min(entry.depth, 4)) * Metrics.nestStep)
                .padding(.trailing, 8)
                .padding(.vertical, 5)
                .background(hovering ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives())
            .hovers($hovering)
        }
    }
}
