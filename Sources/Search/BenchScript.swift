#if BENCH
import AppKit

/// The bench's `applescript`, test runs only: AppleScript's side of
/// Scripting.swift without a script. The Apple event a script's `set URL of
/// tab N of window id M to …` becomes is made here and handed straight to
/// this app's own handler, so the dictionary in the app, the tab it finds
/// and the error it answers are the ones a script gets. It is never sent:
/// macOS asks nobody whether an app may control Lun, and no other Lun on
/// the Mac can be the one that hears it.
@MainActor
enum BenchScript {
    static func read(_ window: NSWindow?) -> [String: Any] {
        ["tabs": window?.scriptTabs.map(\.url) ?? [], "names": window?.scriptTabs.map(\.name) ?? [],
         "current": window?.scriptCurrentTab?.url ?? NSNull()]
    }

    /// What the script is told: the error's number, 0 for none, and its words.
    static func set(url: String, tab index: Int, of window: NSWindow) -> [String: Any] {
        // Its handlers are there once the dictionary has been read.
        _ = NSScriptSuiteRegistry.shared()
        let frame = object("cwin", by: "ID  ", NSAppleEventDescriptor(int32: Int32(window.windowNumber)), of: .null())
        let tab = object("bTab", by: "indx", NSAppleEventDescriptor(int32: Int32(index)), of: frame)
        let event = message("core", "setd"), reply = message("aevt", "ansr")
        event.setParam(object("prop", by: "prop", NSAppleEventDescriptor(typeCode: code("pURL")), of: tab), forKeyword: code("----"))
        event.setParam(NSAppleEventDescriptor(string: url), forKeyword: code("data"))
        guard let asked = event.aeDesc, let answered = reply.aeDesc, let context = UnsafeMutableRawPointer(bitPattern: 1)
        else { return ["error": "no event could be made"] }
        let status = NSAppleEventManager.shared().dispatchRawAppleEvent(
            asked, withRawReply: UnsafeMutablePointer(mutating: answered), handlerRefCon: context)
        guard status == noErr else { return ["error": "nothing handles a script's set (\(status))"] }
        return ["number": Int(reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0),
                "words": reply.paramDescriptor(forKeyword: code("errs"))?.stringValue ?? ""]
    }

    private static func message(_ suite: String, _ event: String) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: code(suite), eventID: code(event), targetDescriptor: .currentProcess(),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    /// `tab 2 of window id 5`, as an event names it: what, by which kind of
    /// name, that name, and what it is in.
    private static func object(_ kind: String, by form: String, _ name: NSAppleEventDescriptor,
                               of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(kind)), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(name, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private static func code(_ four: String) -> FourCharCode {
        four.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}
#endif
