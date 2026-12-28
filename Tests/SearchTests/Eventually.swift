import AppKit
import XCTest

// Waiting for what happens rather than for a set time. A sleep has to be as
// long as the slowest Mac needs, so every other Mac waits it out, and the
// day a Mac is slower still the test fails with nothing wrong.

/// Waits until `holds`, asked every few milliseconds, the app's run loop
/// going round between; if it never does, the test fails at the caller's
/// line, saying `what` it waited for. The limit is only how long a test that
/// is stuck takes to say so: it is generous, and measures nothing.
@MainActor
@discardableResult
func eventually(
    _ what: @autoclosure () -> String,
    within limit: TimeInterval = 15,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ holds: @MainActor () async throws -> Bool
) async rethrows -> Bool {
    let end = Date().addingTimeInterval(limit)
    while true {
        if try await holds() { return true }
        guard Date() < end, !Task.isCancelled else { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("waited \(limit) s for \(what())", file: file, line: line)
    return false
}

/// What `look` sees once it has come to rest: the same for `long`, and five
/// looks in a row. The looks count too because a Mac busy for a second with
/// the first half of a change has moved nothing in that second. The first
/// tenth of a second doesn't, so a change made just before has begun to
/// show. What never rests is taken as it is after `limit`.
@MainActor
@discardableResult
func atRest<Look>(
    for long: TimeInterval = 0.1,
    within limit: TimeInterval = 1,
    same: (Look, Look) -> Bool,
    _ look: @MainActor () throws -> Look
) async throws -> Look {
    let end = Date().addingTimeInterval(limit)
    try await Task.sleep(for: .milliseconds(100))
    var last = try look(), since = Date(), alike = 0, looks = 1
    while alike < 5 || Date().timeIntervalSince(since) < long {
        if Date() >= end, looks >= 10 { break }
        try await Task.sleep(for: .milliseconds(20))
        let next = try look()
        looks += 1
        if same(last, next) { alike += 1 } else { (alike, since) = (0, Date()) }
        last = next
    }
    return last
}

@MainActor
@discardableResult
func atRest<Look: Equatable>(
    for long: TimeInterval = 0.1,
    within limit: TimeInterval = 1,
    _ look: @MainActor () throws -> Look
) async throws -> Look {
    try await atRest(for: long, within: limit, same: ==, look)
}

/// Until all that was put off to the main queue before this has run, however
/// much else the Mac has to do first: a turn of the run loop timed at 20 ms
/// could be over before it came to it.
@MainActor
func whatWasPutOff() async {
    await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
}

/// The same for a test that isn't async.
@MainActor
func runWhatWasPutOff(file: StaticString = #filePath, line: UInt = #line) {
    final class Turn { var over = false }
    let turn = Turn()
    DispatchQueue.main.async { turn.over = true }
    let end = Date().addingTimeInterval(15)
    while !turn.over, Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    XCTAssertTrue(turn.over, "the main queue never had its turn", file: file, line: line)
}

/// `view` drawn once it has come to rest: laid out and drawn again and again
/// until it comes out the same (see atRest). One that never rests (a dot
/// that pulses) is drawn as it is after `limit`.
@MainActor
func stillPicture(of view: NSView, in rect: NSRect? = nil, within limit: TimeInterval = 1) async throws -> NSBitmapImageRep {
    func drawn() throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let rect = rect ?? view.bounds
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: rep)
        return rep
    }
    return try await atRest(within: limit, same: { $1.pixels(apartFrom: $0, by: 0) == 0 }, drawn)
}

/// Before a picture nothing is asked of but that it can be drawn: `wait`,
/// for it to look as it should, only where somebody keeps the pictures (the
/// environment variable `folder` names a place for them).
func waitToLookRight(_ wait: Duration, keptIn folder: String) async throws {
    let kept = ProcessInfo.processInfo.environment[folder] != nil
    try await Task.sleep(for: kept ? wait : .milliseconds(150))
}

extension NSBitmapImageRep {
    /// How many pixels are further apart than `least`, the difference in red,
    /// green and blue added up, in these rows of points from the top; every
    /// one of them where the sizes aren't the same. Asking each pixel for its
    /// colour took a quarter of a second a picture, so only those whose bytes
    /// differ are asked.
    func pixels(apartFrom other: NSBitmapImageRep, by least: CGFloat, rows: Range<Int>? = nil) -> Int {
        guard pixelsWide == other.pixelsWide, pixelsHigh == other.pixelsHigh else { return Int.max }
        let scale = pixelsWide / max(1, Int(size.width))
        let ys = rows.map { max(0, $0.lowerBound * scale)..<min(pixelsHigh, $0.upperBound * scale) } ?? 0..<pixelsHigh
        // Laid out alike, the same bytes are the same colour.
        var bytes: (UnsafeMutablePointer<UInt8>, UnsafeMutablePointer<UInt8>)?
        if bitsPerPixel == other.bitsPerPixel, bitsPerPixel % 8 == 0, !isPlanar, !other.isPlanar,
           bitmapFormat == other.bitmapFormat, colorSpace == other.colorSpace,
           let one = bitmapData, let two = other.bitmapData { bytes = (one, two) }
        let wide = bitsPerPixel / 8
        var count = 0
        for y in ys {
            if let (one, two) = bytes,
               memcmp(one + y * bytesPerRow, two + y * other.bytesPerRow, pixelsWide * wide) == 0 { continue }
            for x in 0..<pixelsWide {
                if let (one, two) = bytes,
                   memcmp(one + y * bytesPerRow + x * wide, two + y * other.bytesPerRow + x * wide, wide) == 0 { continue }
                guard let p = colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = other.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent)
                    + abs(p.blueComponent - q.blueComponent) > least { count += 1 }
            }
        }
        return count
    }
}
