import AppKit

/// A system drag as AppKit hands it to the view it is over, for the tests
/// and the bench ("hold"): a hidden run can't make a real one, which starts
/// only from a press of the mouse.
@MainActor
final class DragOver: NSObject, @preconcurrency NSDraggingInfo {
    private let board: NSPasteboard
    private let window: NSWindow
    private var point: NSPoint = .zero
    private weak var over: NSView?

    init(_ window: NSWindow, carrying: [NSPasteboardWriting]) {
        board = NSPasteboard(name: NSPasteboard.Name("drag-over-\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects(carrying)
        self.window = window
    }

    /// The hand at `point` of the window, held there; what the view under
    /// it would do with it.
    @discardableResult
    func move(to point: NSPoint) -> NSDragOperation {
        self.point = point
        let now = target
        if now !== over {
            over?.draggingExited(self)
            over = now
            return now?.draggingEntered(self) ?? []
        }
        return now?.draggingUpdated(self) ?? []
    }

    /// Let go where it is: whether it was taken.
    @discardableResult
    func drop() -> Bool {
        defer { release() }
        guard let over, over.prepareForDragOperation(self) else { return false }
        let took = over.performDragOperation(self)
        over.concludeDragOperation(self)
        self.over = nil
        return took
    }

    /// Carried off the window, or called off.
    func leave() {
        over?.draggingExited(self)
        over = nil
        release()
    }

    /// What it carries is read a little after it is let go.
    private func release() {
        let board = board
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { board.releaseGlobally() }
    }

    /// The topmost view under the hand that takes drags, as AppKit finds it.
    private var target: NSView? {
        func find(_ view: NSView) -> NSView? {
            guard !view.isHidden, view.bounds.contains(view.convert(point, from: nil)) else { return nil }
            for child in view.subviews.reversed() { if let found = find(child) { return found } }
            return view.registeredDraggedTypes.isEmpty ? nil : view
        }
        return window.contentView.flatMap(find)
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .generic, .link, .move] }
    var draggingLocation: NSPoint { point }
    var draggedImageLocation: NSPoint { point }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 4242 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

extension NSWindow {
    /// Where a tab is drawn in the window, down the column or across the
    /// top, nil while its row isn't made: a view of AppKit's own in it says
    /// whose it is (TabDropTarget).
    @MainActor
    func drawnRow(_ tab: UUID) -> NSRect? {
        func find(_ view: NSView) -> NSView? {
            if let row = view as? any TabDropTarget, row.kind == .strip, row.tab?.id == tab { return row }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        return contentView.flatMap(find).map { $0.convert($0.bounds, to: nil) }
    }

    /// Where the groups' headings are drawn down the column, from the top:
    /// each takes drops itself, and nothing else there is as tall.
    @MainActor
    var drawnHeadings: [NSRect] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return (contentView.map(all) ?? [])
            .filter { !$0.registeredDraggedTypes.isEmpty && $0.bounds.height == GroupHeading.height }
            .map { $0.convert($0.bounds, to: nil) }.sorted { $0.minY > $1.minY }
    }
}

extension NSRect {
    var middle: NSPoint { NSPoint(x: midX, y: midY) }
}
