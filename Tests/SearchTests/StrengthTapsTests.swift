import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The strength's track under the hand (SpaceField.swift): a tap at each
/// strength with a name as the knob comes to it, a heavier one at the top,
/// and nothing for what the hand didn't pull it through.
@MainActor
final class StrengthTapsTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        Touch.listener = nil
        for window in windows { window.contentView = nil; window.close() }
        windows = []
    }

    func testWhatThePullSays() {
        for (was, now, told) in [
            (0.1, 0.3, nil), (0.3, 0.48, nil), (0.48, 0.49, .notch), (0.49, 0.51, nil), (0.51, 0.53, nil),
            (0.53, 0.5, .notch), (0.5, 0.47, nil), (0.6, 0.4, .notch), (0.3, 0.9, .notch), (0.7, 0.75, .notch),
            (0.75, 0.75, nil), (0.75, 0.8, nil), (0.8, 0.99, nil), (0.99, 1, .latch), (0.2, 1, .latch),
            (1, 1, nil), (1, 0.9, nil), (1, 0.6, .notch), (0.1, 0, .notch), (0, 0.1, nil), (0.01, 0, nil),
        ] as [(Double, Double, Touch?)] {
            XCTAssertEqual(SpaceStrength.felt(from: was, to: now), told, "\(was) to \(now)")
        }
        // Turned slowly from end to end and back: each name once a way, the
        // top once.
        var taps: [Touch] = []
        let way = stride(from: 0.0, through: 1, by: 0.004).map { min($0, 1) } + [1]
        for (was, now) in zip(way, way.dropFirst()) {
            if let touch = SpaceStrength.felt(from: was, to: now) { taps.append(touch) }
        }
        XCTAssertEqual(taps, [.notch, .notch, .latch])
        taps = []
        for (now, was) in zip(way, way.dropFirst()).reversed() {
            if let touch = SpaceStrength.felt(from: was, to: now) { taps.append(touch) }
        }
        XCTAssertEqual(taps, [.notch, .notch, .notch], "Vivid, Rich and Subtle")
    }

    private final class Dial: ObservableObject {
        @Published var level = 0.3
    }

    private struct Track: View {
        @ObservedObject var dial: Dial
        var body: some View {
            TrackSlide(value: $dial.level, felt: SpaceStrength.felt) { _ in Color.gray }
                .frame(width: TrackSlides.knob + 200)
        }
    }

    /// Pulled by the hand: a press says nothing wherever it puts the knob,
    /// nor does a strength set while nobody holds it.
    func testOnlyThePullIsFelt() async throws {
        let dial = Dial()
        let width = TrackSlides.knob + 200, height = TrackSlides.knob + 4
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Track(dial: dial))
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(200))
        var taps: [Touch] = []
        Touch.listener = { taps.append($0) }

        func send(_ type: NSEvent.EventType, to level: Double) async throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: TrackSlides.knob / 2 + 200 * level, y: height / 2), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(20))
        }

        try await send(.leftMouseDown, to: 0.9)
        XCTAssertEqual(dial.level, 0.9, accuracy: 0.01, "the press puts the knob there")
        try await send(.leftMouseUp, to: 0.9)
        try await send(.leftMouseDown, to: 0.2)
        XCTAssertEqual(taps, [], "past two names and back past them, by presses")
        for (level, told) in [(0.3, []), (0.5, [.notch]), (0.52, []), (0.6, []), (0.8, [.notch]), (1.1, [.latch]), (1.2, []),
                              (0.9, []), (0.4, [.notch]), (-0.1, [.notch])] as [(Double, [Touch])] {
            taps = []
            try await send(.leftMouseDragged, to: level)
            XCTAssertEqual(taps, told, "to \(level)")
        }
        taps = []
        try await send(.leftMouseUp, to: -0.1)
        dial.level = 1
        try await Task.sleep(for: .milliseconds(50))
        dial.level = 0.1
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(taps, [], "let go, and set from outside")
    }
}
