import SwiftUI
import XCTest
@testable import Search

/// The tests' settings in memory (MemoryDefaults) beside a suite of macOS's
/// own: the same things done to both, and the same answers. What a test says
/// of a setting holds in the app only as far as this does.
///
/// The one real suite of the run, named by a path in the run's own folder:
/// its file is there and not in ~/Library/Preferences, and goes with it.
@MainActor
final class MemoryDefaultsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let real = TestWorld.home.appendingPathComponent("a-real-suite").path
    private let memory = MemoryDefaults()
    private var suite: UserDefaults!

    override func setUpWithError() throws {
        suite = try XCTUnwrap(UserDefaults(suiteName: Self.real))
        suite.removePersistentDomain(forName: Self.real)
    }

    override func tearDown() { suite.removePersistentDomain(forName: Self.real) }

    private var both: [UserDefaults] { [suite, memory] }

    /// Every typed answer about one key, as text.
    private func answers(_ store: UserDefaults, _ key: String) -> [String] {
        func say(_ value: Any?) -> String { value.map { "\($0 as AnyObject)" } ?? "nil" }
        return ["object \(say(store.object(forKey: key)))", "string \(say(store.string(forKey: key)))",
                "bool \(store.bool(forKey: key))", "integer \(store.integer(forKey: key))",
                "float \(store.float(forKey: key))", "double \(store.double(forKey: key))",
                "data \(say(store.data(forKey: key)))", "array \(say(store.array(forKey: key)))",
                "strings \(say(store.stringArray(forKey: key)))", "dictionary \(say(store.dictionary(forKey: key)))",
                "url \(say(store.url(forKey: key)))", "value \(say(store.value(forKey: key)))"]
    }

    private func assertAlike(_ keys: [String], _ message: String = "", line: UInt = #line) {
        for key in keys { XCTAssertEqual(answers(memory, key), answers(suite, key), "\(key) \(message)", line: line) }
    }

    func testEveryKindOfValueReadsTheSameEveryWay() {
        let kinds: [String: Any] = [
            "true": true, "false": false, "zero": 0, "seven": 7, "half": 0.5, "third": Swift.Float(0.3), "big": Int.max,
            "word": "hei", "number in words": "12", "decimals in words": "1.75", "YES": "YES", "nothing": "",
            "path": "/tmp/x", "home": "~/x", "address": "https://a.example/b",
            "data": Data([1, 2, 3]), "date": Date(timeIntervalSince1970: 1_000), "words": ["a", "b"], "mixed": ["a", 1] as [Any],
            "empty": [String](), "dictionary": ["a": 1, "b": ["c": true]] as [String: Any],
        ]
        for store in both { for (key, value) in kinds { store.set(value, forKey: key) } }
        assertAlike(Array(kinds.keys) + ["never set"])

        // Words that are numbers, or yes and no, or nearly.
        for word in ["1", "0", "2", "-3", "+4", "01", " 7", "7 ", "7x", "1e3", "true", "TRUE", "Yes", "y", "t", "no", "false", "on", " YES"] {
            for store in both { store.set(word, forKey: "a word") }
            assertAlike(["a word"], "“\(word)”")
        }

        // And through the setters that say what they take.
        for store in both {
            store.set(true, forKey: "bool"); store.set(3, forKey: "int")
            store.set(Swift.Float(0.1), forKey: "float"); store.set(0.1 as Double, forKey: "double")
            store.set(URL(string: "https://a.example/b?c=d"), forKey: "url")
            store.set(URL(fileURLWithPath: "/tmp/file"), forKey: "file")
            store.set(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("file"), forKey: "file at home")
            store.setValue(4, forKey: "value")
        }
        let typed = ["bool", "int", "float", "double", "url", "file", "file at home", "value"]
        assertAlike(typed)
        for store in both { for key in typed + ["YES"] { store.set(nil, forKey: key) }; store.removeObject(forKey: "word") }
        assertAlike(typed + ["YES", "word"], "taken away")
    }

    func testWhatIsKeptIsACopyAndOnlyWhatAFileCanHold() {
        for store in both {
            let list = NSMutableArray(array: ["a"])
            store.set(list, forKey: "list")
            list.add("b")
            XCTAssertEqual(store.stringArray(forKey: "list"), ["a"])
        }
        // A suite throws at these, which no test can catch: only asked here.
        for odd in [NSNull(), ["a": NSNull()], [1: "a"], URL(fileURLWithPath: "/"), Set(["a"]), NSObject()] as [Any] {
            XCTAssertNil(MemoryDefaults.copy(odd), "\(odd)")
            XCTAssertFalse(PropertyListSerialization.propertyList(odd, isValidFor: .binary), "\(odd)")
        }
    }

    /// Under what is kept: what the app registered, then nothing of the test
    /// program's own; and the Mac's own settings, for either.
    func testWhatIsBeneathIt() {
        let key = "memory-registered-\(getpid())", mine = "memory-mine-\(getpid())"
        UserDefaults.standard.register(defaults: [key: "registered", mine: "registered"])
        assertAlike([key, mine, "AppleLocale", "AppleLanguages"])
        XCTAssertEqual(memory.string(forKey: key), "registered")
        memory.register(defaults: [key: "registered since"])
        assertAlike([key])

        for store in both { store.set("chosen", forKey: key) }
        assertAlike([key])
        for store in both {
            let all = store.dictionaryRepresentation()
            XCTAssertEqual(all[key] as? String, "chosen")
            XCTAssertEqual(all[mine] as? String, "registered")
            XCTAssertNotNil(all["AppleLanguages"])
            store.removeObject(forKey: key)
            XCTAssertEqual(store.string(forKey: key), "registered since")
        }
    }

    func testADomainIsReadSetAndRemovedWhole() {
        for (store, name) in [(suite!, Self.real), (memory, memory.name)] {
            store.set(1, forKey: "one")
            store.set(["a"], forKey: "two")
            XCTAssertEqual(store.persistentDomain(forName: name) as NSDictionary?, ["one": 1, "two": ["a"]])
            store.setPersistentDomain(["three": 3], forName: name)
            XCTAssertNil(store.object(forKey: "one"))
            XCTAssertEqual(store.persistentDomain(forName: name) as NSDictionary?, ["three": 3])
            store.removePersistentDomain(forName: name)
            XCTAssertNil(store.object(forKey: "three"))
            XCTAssertTrue((store.persistentDomain(forName: name) ?? [:]).isEmpty)
        }
    }

    func testOneNameIsOneStoreAndNoNameIsApart() {
        let name = "memory-tests-\(getpid())"
        MemoryDefaults.named(name).set(1, forKey: "one")
        XCTAssertEqual(MemoryDefaults.named(name).integer(forKey: "one"), 1)
        XCTAssertNil(MemoryDefaults.named(name + "-other").object(forKey: "one"))
        XCTAssertNil(MemoryDefaults().object(forKey: "one"))
        // Removed through another store, as the app does with a suite's.
        memory.removePersistentDomain(forName: name)
        XCTAssertNil(MemoryDefaults.named(name).object(forKey: "one"))
    }

    /// Who watches: a key by its observers, only when it changed, and every
    /// store by the notification, each time.
    func testWhoWatchesIsToldAlike() {
        final class Watch: NSObject, @unchecked Sendable {
            var heard: [String] = []
            override func observeValue(forKeyPath key: String?, of _: Any?, change: [NSKeyValueChangeKey: Any]?, context _: UnsafeMutableRawPointer?) {
                heard.append("\(change?[.oldKey] ?? "-") to \(change?[.newKey] ?? "-")")
            }
        }
        var told: [[String]] = []
        for (store, name) in [(suite!, Self.real), (memory, memory.name)] {
            let watch = Watch()
            store.addObserver(watch, forKeyPath: "watched", options: [.old, .new], context: nil)
            let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: store, queue: nil) { _ in
                MainActor.assumeIsolated { watch.heard.append("told") }
            }
            store.set(1, forKey: "watched")
            store.set(1, forKey: "watched")
            store.set("two", forKey: "watched")
            store.set(true, forKey: "another")
            store.removeObject(forKey: "watched")
            store.removeObject(forKey: "watched")
            store.set(3, forKey: "watched")
            store.removePersistentDomain(forName: name)
            NotificationCenter.default.removeObserver(token)
            store.removeObserver(watch, forKeyPath: "watched")
            told.append(watch.heard)
        }
        XCTAssertEqual(told[1], told[0])
        XCTAssertEqual(told[1].filter { $0 != "told" }.count, 4, "\(told[1])")
    }

    private struct Shown: View {
        @AppStorage var word: String
        let saw: (String) -> Void
        init(_ store: UserDefaults, saw: @escaping (String) -> Void) {
            _word = AppStorage(wrappedValue: "first", "shown", store: store)
            self.saw = saw
        }
        var body: some View {
            let _ = saw(word)
            Text(word)
        }
    }

    /// The app's views read some settings with @AppStorage (Store.settings).
    func testAViewFollowsItsSetting() {
        for store in both {
            var saw: [String] = []
            let host = NSHostingView(rootView: Shown(store) { saw.append($0) })
            host.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
            host.layoutSubtreeIfNeeded()
            for word in ["second", nil] {
                store.set(word, forKey: "shown")
                let end = Date().addingTimeInterval(5)
                while saw.last != word ?? "first", Date() < end {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                    host.layoutSubtreeIfNeeded()
                }
                XCTAssertEqual(saw.last, word ?? "first")
            }
        }
    }

    /// The run's own settings, and every other the app opens by name.
    func testTheRunsSettingsAreInMemory() throws {
        XCTAssertTrue(Store.settings is MemoryDefaults)
        XCTAssertTrue(DevToolsHostBridge(id: "memory").defaults is MemoryDefaults)
        XCTAssertTrue(try XCTUnwrap(Store.suite("com.lunbrowser.lun.extensions.any")) is MemoryDefaults)
    }
}
