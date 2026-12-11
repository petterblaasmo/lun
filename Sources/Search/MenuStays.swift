import AppKit
import ObjectiveC

/// A click in an open menu that the menu doesn't hear of, so it stays open.
///
/// An NSMenu always closes on a pick, unless the item draws itself in a view
/// of its own, and then the menu's own highlight, keyboard and VoiceOver go
/// with it. So the menu is left as AppKit's, and the one click is taken
/// before it gets there: while a menu is open AppKit asks the app for each
/// event (NSApplication's nextEvent), and an event answered here is passed
/// over for the next. Event monitors aren't called while a menu is open.
///
/// Should a macOS run its menus some other way, nothing here is asked and
/// the click closes the menu, as any other does.
@MainActor
enum MenuStays {
    /// Asked of every ⌘-click while set, as the button goes down (false)
    /// and as it comes up (true), which is when it is to be answered: true
    /// when the click is for it and the menu is to stay.
    private static var take: ((Bool) -> Bool)?
    /// The keyboard moved in the menu last, not the pointer: what is picked
    /// out may not be what a click lands on, so the click is the menu's.
    private static var keyed = false
    private static var hooked = false

    static func begin(_ take: @escaping (Bool) -> Bool) {
        hook()
        self.take = take
        keyed = false
    }

    static func end() { take = nil }

    /// The item under the pointer, in the deepest menu open off `menu`: a
    /// folder only when nothing in it is.
    static func picked(in menu: NSMenu) -> NSMenuItem? {
        guard let item = menu.highlightedItem else { return nil }
        return item.submenu.flatMap { picked(in: $0) } ?? item
    }

    /// A click with ⌘ held. With ⌃ too it asks for the item's own menu
    /// (BookmarkMenu.asksForMenu).
    ///
    /// The button going down counts as well: a menu that heard only that
    /// half gave it to the next pick as the event it came with, and a plain
    /// click after a ⌘-click opened behind.
    static func stays(_ event: NSEvent) -> Bool {
        (event.type == .leftMouseDown || event.type == .leftMouseUp)
            && event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.control)
    }

    private static func taken(_ event: NSEvent) -> Bool {
        guard let take else { return false }
        switch event.type {
        case .keyDown: keyed = true
        case .mouseMoved, .leftMouseDragged: keyed = false
        default: break
        }
        return stays(event) && !keyed && take(event.type == .leftMouseUp)
    }

    /// nextEvent answered for the app's own class, once, and only once a
    /// menu has asked for it.
    private static func hook() {
        guard !hooked, let app = NSApp else { return }
        let cls: AnyClass = type(of: app)
        let selector = #selector(NSApplication.nextEvent(matching:until:inMode:dequeue:))
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        hooked = true
        typealias Next = @convention(c) (NSApplication, Selector, UInt64, NSDate?, NSString, Bool) -> NSEvent?
        let original = unsafeBitCast(method_getImplementation(method), to: Next.self)
        let block: @convention(block) (NSApplication, UInt64, NSDate?, NSString, Bool) -> NSEvent? = { app, mask, until, mode, dequeue in
            while true {
                let event = original(app, selector, mask, until, mode, dequeue)
                guard dequeue, let event, MainActor.assumeIsolated({ taken(event) }) else { return event }
            }
        }
        class_replaceMethod(cls, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
    }
}
