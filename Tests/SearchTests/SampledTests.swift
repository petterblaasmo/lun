import XCTest
@testable import Search

/// What is read from macOS's `sample` (Sampled.swift), and what never is.
/// The samples are written here, in its form; the person, the site and the
/// add-on in them are made up.
final class SampledTests: XCTestCase {
    /// A page busy in its own code and in laying itself out, a worker beside
    /// it, and a helper somebody has installed that is loaded into it.
    static let page = """
        Analysis of sampling com.apple.WebKit.WebContent (pid 4711) every 10 milliseconds
        Process:         com.apple.WebKit.WebContent [4711]
        Path:            /System/Library/Frameworks/WebKit.framework/com.apple.WebKit.WebContent
        Load Address:    0x1002a4000
        Identifier:      com.apple.WebKit.WebContent

        Call graph:
            100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
            + 100 start  (in dyld) + 6992  [0x18eccc4e4]
            +   100 _CFRunLoopRunSpecificWithOptions  (in CoreFoundation) + 532  [0x18f226234]
            +     60 __CFRunLoopRun  (in CoreFoundation) + 1816  [0x18f153c38]
            +     ! 60 __CFRunLoopDoTimers  (in CoreFoundation) + 280  [0x18f16db88]
            +     !   60 __CFRUNLOOP_IS_CALLING_OUT_TO_A_TIMER_CALLBACK_FUNCTION__  (in CoreFoundation) + 32  [0x18f16e318]
            +     !     60 WTF::Detail::CallableWrapper<WebCore::ThreadTimers::setSharedTimer(WebCore::SharedTimer*)::$_0, void>::call()  (in WebCore) + 268  [0x1b801bb50]
            +     !       60 WebCore::DOMTimer::fired()  (in WebCore) + 72  [0x1b7729ff8]
            +     !         45 ???  (in <unknown binary>)  [0x10f808428]
            +     !         : 45 ???  (in <unknown binary>)  [0x10f8bc130]
            +     !         :   40 ???  (in <unknown binary>)  [0x10f883b84]
            +     !         :   5 WebCore::jsElement_offsetHeight(JSC::JSGlobalObject*, long long)  (in WebCore) + 20  [0x1b61e10b4]
            +     !         15 void WebCore::Document::updateLayout<true>(WTF::OptionSet<WebCore::LayoutOptions, (WTF::Tag)0>)  (in WebCore) + 580,612,...  [0x1b75b96a4,0x1b75b96c4,...]
            +     30 __CFRunLoopRun  (in CoreFoundation) + 1188  [0x18f1539c4]
            +     ! 30 __CFRunLoopServiceMachPort  (in CoreFoundation) + 160  [0x18f1550d8]
            +     !   30 mach_msg2_trap  (in libsystem_kernel.dylib) + 8  [0x18f053c34]
            +     10 ingrid_solbakken_hook  (in Tidy Helper) + 12  [0x104e8c123]
            100 Thread_2: WebCore: Worker
            + 100 thread_start  (in libsystem_pthread.dylib) + 8  [0x18f092c1c]
            +   70 ???  (in <unknown binary>)  [0x10f8a805c]
            +   30 _pthread_cond_wait  (in libsystem_pthread.dylib) + 980  [0x18f098128]
            +     30 __psynch_cvwait  (in libsystem_kernel.dylib) + 8  [0x18f05750c]
            100 Thread_3: ingrid's own thread
              100 thread_start  (in libsystem_pthread.dylib) + 8  [0x18f092c1c]
                100 secretBankName  (in Tidy Helper) + 8  [0x104e8c999]
            100 Thread_4   DispatchQueue_13: com.apple.root.default-qos  (concurrent)
              100 __workq_kernreturn  (in libsystem_kernel.dylib) + 8  [0x18f0559f0]

        Total number in stack (recursive counted multiple, when >=5):
                9       bank.example  (in Tidy Helper) + 0  [0x18f0559f0]

        Binary Images:
               0x1002a4000 -        0x1002a476b  com.apple.WebKit.WebContent (21624) <9E8089B1-C468-34BA-B327-04587760B755> /System/Library/Frameworks/WebKit.framework/com.apple.WebKit.WebContent
               0x104e8c000 -        0x104eece57 +com.example.tidy (1.0 - 1) <6ADE5770-4632-304F-93CC-5132B807476C> /Users/ingrid/Library/Tidy Helper
               0x18ecac000 -        0x18ed5f4ff  dyld (1.0.0 - 1387) <DF42DD9D-AD11-33A7-8849-9AD5DF30A274> /usr/lib/dyld
               0x18f053000 -        0x18f0902e7  libsystem_kernel.dylib (12377) <7CFB3A10-ADB2-32C4-99B5-922A111B3224> /usr/lib/system/libsystem_kernel.dylib
               0x18f091000 -        0x18f09db3b  libsystem_pthread.dylib (539) <12342372-0084-37A5-9EA6-2E4DC940C685> /usr/lib/system/libsystem_pthread.dylib
               0x18f0d7000 -        0x18f63553f  com.apple.CoreFoundation (6.9) <FDBA2243-A7AB-3524-9B94-F3034AC36E41> /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation
               0x1b5000000 -        0x1b9000000  com.apple.WebCore (21624) <FDBA2243-A7AB-3524-9B94-F3034AC36E42> /System/Volumes/Preboot/Cryptexes/OS/System/Library/Frameworks/WebCore.framework/Versions/A/WebCore
        """

    func testHowBusyAndWhereItWent() throws {
        let read = try XCTUnwrap(Sampled(Self.page))
        XCTAssertEqual(read.looks, 100)
        XCTAssertEqual(read.busy, 70, "asleep in its run loop is not busy")
        XCTAssertEqual(read.path, [
            .init(name: "WebCore::ThreadTimers::setSharedTimer", count: 60),
            .init(name: "WebCore::DOMTimer::fired", count: 60),
            .init(name: "JavaScript", count: 45),
        ], "from what the run loop called; the page's own code once, however deep")
        XCTAssertEqual(read.most, [
            .init(name: "JavaScript", count: 40),
            .init(name: "WebCore::Document::updateLayout", count: 15),
            .init(name: "Tidy Helper", count: 10),
            .init(name: "WebCore::jsElement_offsetHeight", count: 5),
        ])
        XCTAssertEqual(read.others, [.init(name: "without a name", count: 100), .init(name: "WebCore: Worker", count: 70)],
                       "a thread that slept isn't there")
    }

    /// Somebody else's code is named by its file alone, and a thread only
    /// by a name WebKit or macOS gave it.
    func testNothingInItIsAPersonsOrAPages() throws {
        let read = try XCTUnwrap(Sampled(Self.page))
        let names = (read.path + read.most + read.others).map(\.name).joined(separator: "\n").lowercased()
        for word in ["ingrid", "solbakken", "bank", "secret", "/users", "4711", "0x"] {
            XCTAssertFalse(names.contains(word), "\(word) in \(names)")
        }
    }

    /// Lun's code is places in it, from where it was loaded.
    func testLunsOwnCodeIsPlaces() throws {
        let read = try XCTUnwrap(Sampled("""
            Process:         Lun [99]
            Path:            /Users/ingrid/Applications/Lun.app/Contents/MacOS/Lun
            Load Address:    0x100000000

            Call graph:
                50 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
                + 50 main  (in Lun) + 12  [0x100001058]  App.swift:0
                +   50 -[NSApplication run]  (in AppKit) + 368  [0x19357d13c]
                +     30 -[NSApplication(NSEvent) sendEvent:]  (in AppKit) + 72  [0x19411f678]
                +     ! 30 ???  (in Lun)  load address 0x100000000 + 0x2010  [0x100002010]
                +     !   30 semaphore_wait_trap  (in libsystem_kernel.dylib) + 8  [0x18f053c34]
                +     20 __CFRunLoopServiceMachPort  (in CoreFoundation) + 160  [0x18f1550d8]

            Binary Images:
                   0x100000000 -        0x100ffffff +com.lunbrowser.lun (0.6.14) <9E8089B1-C468-34BA-B327-04587760B755> /Users/ingrid/Applications/Lun.app/Contents/MacOS/Lun
                   0x193000000 -        0x194ffffff  com.apple.AppKit (6.9) <FDBA2243-A7AB-3524-9B94-F3034AC36E41> /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit
                   0x18f053000 -        0x18f0902e7  libsystem_kernel.dylib (12377) <7CFB3A10-ADB2-32C4-99B5-922A111B3224> /usr/lib/system/libsystem_kernel.dylib
            """, own: "Lun"))
        XCTAssertEqual(read.path.map(\.name), ["-[NSApplication sendEvent:]", "Lun + 8208", "semaphore_wait_trap"])
        XCTAssertEqual(read.busy, 30, "waiting for something else with the main thread is not rest")
    }

    func testNamesWithoutWhatTheyWereGiven() {
        for (symbol, name) in [
            ("WebCore::Document::resolveStyle(WebCore::Document::ResolveStyleType)", "WebCore::Document::resolveStyle"),
            ("bool JSC::(anonymous namespace)::parse<JSC::Lexer<unsigned char>>(JSC::VM&)", "JSC::parse"),
            ("WebCore::RenderObject::isText() const", "WebCore::RenderObject::isText"),
            ("non-virtual thunk to WebCore::RenderBlock::layout()", "WebCore::RenderBlock::layout"),
            ("-[WKWebView(WKPrivate) _close]", "-[WKWebView _close]"),
            ("closure #1 () -> () in SwiftUI.ViewGraph.render(at: Swift.Double)", "closure #1 -> in SwiftUI.ViewGraph.render"),
            ("mach_msg2_trap", "mach_msg2_trap"),
            ("bølge", ""),
        ] {
            XCTAssertEqual(Sampled.tidy(symbol), name)
        }
        XCTAssertLessThanOrEqual(Sampled.tidy(String(repeating: "a", count: 4000)).count, 80)
    }

    func testAnythingElseIsNoSample() {
        XCTAssertNil(Sampled(""))
        XCTAssertNil(Sampled("sample cannot examine process 4711 for unknown reasons"))
        XCTAssertNil(Sampled("Call graph:\n\nBinary Images:"))
    }

    /// With no list of what was loaded, nothing says whose a name is.
    func testWithoutTheListOfImagesNoFunctionIsNamed() throws {
        let read = try XCTUnwrap(Sampled(Self.page.components(separatedBy: "Binary Images:")[0]))
        XCTAssertTrue((read.path + read.most).allSatisfy { !$0.name.contains("::") }, "\(read.path)")
    }
}
