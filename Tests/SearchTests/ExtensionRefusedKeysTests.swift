import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// A key WebKit refuses never becomes an extension command's (#1390).
/// WebKit throws on ⌘; say, and Lun quit: at every launch, as the key was
/// saved. Nothing here hands WebKit such a key, which would end the run;
/// the app with one saved is Tests/extension_refused_keys.py.
@available(macOS 15.4, *)
@MainActor
final class ExtensionRefusedKeysTests: XCTestCase {
    private let id = "ext:refused-keys:panel"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Store.settings.removeObject(forKey: "shortcuts")
    }

    override func tearDown() async throws {
        Store.settings.removeObject(forKey: "shortcuts")
    }

    /// ø, æ and å are on a Norwegian keyboard, and WebKit takes them.
    func testLettersDigitsCommaAndFullStopAreTaken() {
        for key in ["a", "z", "0", "9", ",", ".", " ", "ø", "æ", "å", "é", "ж"] {
            XCTAssertTrue(KeyCombo(key).suitsExtensions, key)
        }
        for key in [";", "'", "[", "]", "/", "\\", "-", "`", "+", "<", "§", "", "e\u{301}", "😀",
                    "left", "space", "return", "tab", "escape", "delete", "f5", "\u{F710}", "\u{F72A}"] {
            XCTAssertFalse(KeyCombo(key).suitsExtensions, key)
        }
    }

    /// Every key called WebKit's is handed to it: a command holds each one
    /// after. Were the set wider than WebKit's, this would end the run.
    func testWebKitTakesEveryKeyCalledItsOwn() async throws {
        let commands = try await commands(["panel": "Alt+Shift+P"])
        let command = try XCTUnwrap(commands.first)
        let keys = (1...0xFFFF).compactMap { UnicodeScalar($0) }.map { String(Character($0)) }
            .filter { KeyCombo(activation: $0, flags: .command)?.suitsExtensions == true }
        XCTAssertGreaterThan(keys.count, 50_000)
        for key in keys {
            let taken = try XCTUnwrap(KeyCombo(activation: key, flags: .command)).key
            command.activationKey = taken
            if command.activationKey == nil { XCTFail("not taken: \(taken)") }
        }
    }

    /// A manifest's arrows and function keys, as WebKit read them, go back
    /// to it as they came.
    func testAManifestsOwnKeysAreKept() async throws {
        let asked = ["left": "Ctrl+Shift+Left", "home": "Alt+Shift+Home", "f5": "Ctrl+F5", "space": "Alt+Space",
                     "insert": "Alt+Insert", "down": "Alt+PageDown", "comma": "Ctrl+Comma"]
        // One at a time: an extension's first four suggested keys count, as in Chrome.
        for (id, key) in asked {
            let commands = try await commands([id: key])
            let command = try XCTUnwrap(commands.first, id)
            let combo = try XCTUnwrap(KeyCombo(activation: command.activationKey, flags: command.modifierFlags), command.id)
            XCTAssertTrue(combo.suitsExtensions, command.id)
            XCTAssertEqual(combo.key, command.activationKey, command.id)
        }
    }

    func testASavedOneLeavesItsCommandWithoutAKeyAndTheRestAlone() throws {
        save([id: combo(";"), "ext:refused-keys:other": combo("ø"), "view.fold": combo("y"), "edit.find": combo(";")])
        let store = ShortcutStore()
        XCTAssertNil(store.key(for: id))
        XCTAssertTrue(store.isChanged(id), "Reset to Default is there for it")
        XCTAssertEqual(store.key(for: "ext:refused-keys:other"), KeyCombo("ø", option: true))
        XCTAssertEqual(store.key(for: "view.fold"), KeyCombo("y", option: true))
        XCTAssertEqual(store.key(for: "edit.find"), KeyCombo(";", option: true), "Lun's own commands take any key")

        // Saved again with the next change, without it.
        store.clear("view.fold")
        let saved = try XCTUnwrap(Store.settings.data(forKey: "shortcuts"))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("refused-keys:panel\":{\"key\""))
        XCTAssertEqual(ShortcutStore().key(for: "edit.find"), KeyCombo(";", option: true))
    }

    func testASettingsFileBringsNoneIn() throws {
        for key in [";", "left", "\u{F710}"] {
            let store = ShortcutStore()
            let offer = try XCTUnwrap(store.offer([id: combo(key), "ext:refused-keys:other": combo("ø"), "view.fold": combo("y")]))
            offer.apply()
            XCTAssertNil(store.key(for: id), key)
            XCTAssertEqual(store.key(for: "ext:refused-keys:other"), KeyCombo("ø", option: true))
            XCTAssertEqual(store.key(for: "view.fold"), KeyCombo("y", option: true))
            store.resetAll()
        }
    }

    /// Refused, it isn't taken from the command that has it either.
    func testAssigningOneChangesNothing() {
        let store = ShortcutStore()
        store.assign(KeyCombo(";"), to: "view.fold")
        store.assign(KeyCombo(";"), to: id)
        XCTAssertNil(store.key(for: id))
        XCTAssertEqual(store.key(for: "view.fold"), KeyCombo(";"))
    }

    /// The box in Settings › Shortcuts, clicked and typed into in a window
    /// off every screen: a key that types ; or the like is refused and it
    /// goes on listening; one that types a letter is taken.
    func testTheBoxInSettingsRefusesOneAndGoesOnListening() async throws {
        let store = ShortcutStore()
        // Which key types what is the keyboard's layout's: ; on an American
        // one is ø on a Norwegian.
        let refused = try XCTUnwrap(key { $0.key.utf16.count == 1 && ";'-/[]\\".contains($0.key) })
        let taken = try XCTUnwrap(key { $0.key.first?.isLetter == true && $0.key.count == 1 })
        let browser = Browser(record: WindowRecord())
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 200, height: 60),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: KeyBox(browser: browser, store: store, id: id).frame(width: 200, height: 60))
        window.orderBack(nil)
        defer {
            window.contentView = nil
            window.close()
            browser.closeAll()
        }
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 100, y: 30), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.sendEvent(click)
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(store.recording, "the box is listening")

        try press(refused, in: window)
        XCTAssertNil(store.key(for: id), "refused")
        XCTAssertTrue(store.recording, "still listening")
        try press(taken, in: window)
        XCTAssertEqual(store.key(for: id), KeyCombo(event: taken))
        XCTAssertFalse(store.recording)
    }

    // MARK: -

    /// The first key of the keyboard's that, with ⌥⌘, is one `fits` wants.
    private func key(_ fits: (KeyCombo) -> Bool) -> NSEvent? {
        (0...50).lazy.compactMap { code in
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option],
                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                             characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)
        }
        .first { event in KeyCombo(event: event).map { fits($0) && !KeyCombo.isReserved($0) } ?? false }
    }

    private func press(_ event: NSEvent, in window: NSWindow) throws {
        NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: event.modifierFlags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: event.keyCode)))
    }

    /// A saved entry: ⌥⌘ and the key.
    private func combo(_ key: String) -> [String: Any] {
        ["key": ["key": key, "command": true, "option": true, "control": false, "shift": false] as [String: Any]]
    }

    private func save(_ entries: [String: Any]) {
        Store.settings.set(try? JSONSerialization.data(withJSONObject: entries), forKey: "shortcuts")
    }

    private func commands(_ keys: [String: String]) async throws -> [WKWebExtension.Command] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("refused-keys-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let manifest: [String: Any] = [
            "manifest_version": 3, "name": "Refused keys", "version": "1.0",
            "background": ["service_worker": "bg.js"],
            "commands": keys.mapValues { ["suggested_key": ["default": $0], "description": "Test"] as [String: Any] },
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        try Data().write(to: folder.appendingPathComponent("bg.js"))
        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
        return context.commands
    }
}
