import Foundation

/// What the client sends, read on a thread of its own while a call is
/// under way: a call that waits (for a page, or for the person) can be
/// called off, where the cancellation used to sit unread behind it until
/// the wait ran out. One reader and one taker.
final class Inbox: @unchecked Sendable {
    private let lock = NSCondition()
    private var lines: [(id: String?, message: [String: Any]?)] = []
    private var closed = false
    private var running: String?
    private let interrupt: () -> Void

    /// `interrupt`: ends the call in hand, from the reader's thread.
    init(interrupt: @escaping () -> Void) {
        self.interrupt = interrupt
    }

    /// A request's id as JSON says it: 1 and "1" are two.
    static func key(_ id: Any?) -> String? {
        switch id {
        case let text as String: return "\"" + text
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    /// One line as it came: kept for its turn, or acted on at once when it
    /// calls another off.
    func put(_ raw: String) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        lock.lock()
        defer { lock.unlock() }
        if let message, message["method"] as? String == "notifications/cancelled" {
            guard let id = Self.key((message["params"] as? [String: Any])?["requestId"]) else { return }
            if running == id { interrupt() } else { lines.removeAll { $0.id == id } }
            return
        }
        lines.append((Self.key(message?["id"]), message))
        lock.signal()
    }

    func close() {
        lock.lock()
        closed = true
        lock.signal()
        lock.unlock()
    }

    /// The next message, waited for; `.some(nil)` for a line that isn't
    /// JSON, and nil once there are no more. The one before is done with.
    func next() -> [String: Any]?? {
        lock.lock()
        defer { lock.unlock() }
        running = nil
        while lines.isEmpty, !closed { lock.wait() }
        guard !lines.isEmpty else { return nil }
        let line = lines.removeFirst()
        running = line.id
        return .some(line.message)
    }
}
