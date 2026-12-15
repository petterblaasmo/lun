// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Search",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Search", targets: ["Search"]),
        // What a coding agent runs to use Lun: `lun mcp`. In the app, at
        // Contents/Helpers/lun (build.sh).
        .executable(name: "lun", targets: ["LunAgent"]),
        // A developer tools package: downloaded on request, never in the
        // app (build.sh devtools, DevToolsPackages.swift).
        .library(name: "DevToolsLite", type: .dynamic, targets: ["DevToolsLite"]),
        .library(name: "DevToolsFull", type: .dynamic, targets: ["DevToolsFull"]),
        // The Dock tile plug-in, Contents/PlugIns/LunDockTile.docktileplugin
        // (build.sh): Lun's chosen icon in the Dock while Lun isn't running.
        .library(name: "LunDockTile", type: .dynamic, targets: ["LunDockTile"]),
    ],
    targets: [
        // What Search and a developer tools package say to each other.
        .target(
            name: "SearchPluginAPI",
            path: "Sources/SearchPluginAPI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "DevToolsLite",
            dependencies: ["SearchPluginAPI"],
            path: "Sources/DevToolsLite",
            // What build.sh puts in the feed for it, not code.
            exclude: ["package.json"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Developer Tools Full: the Chrome-style panels. Its Lighthouse,
        // Recorder and device toolbar are Lite's, the same sources compiled
        // into each (Sources/DevToolsShared, linked in as Shared/).
        // Lighthouse's audits and scripts are Lun's too, for an agent's
        // headless pages (Sources/AuditShared, linked into Shared/ and into
        // Lun as AuditShared/). Its link
        // to WebKit's inspector is Lun's own, compiled into both
        // (Sources/InspectorShared, linked in as InspectorShared/).
        .target(
            name: "DevToolsFull",
            dependencies: ["SearchPluginAPI"],
            path: "Sources/DevToolsFull",
            exclude: ["package.json"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The app icons, drawn: shared by the app and its Dock tile plug-in,
        // so the two draw the same icon from the same code.
        .target(
            name: "LunIcon",
            path: "Sources/LunIcon",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "LunDockTile",
            dependencies: ["LunIcon"],
            path: "Sources/LunDockTile",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The arithmetic of Apple Passwords' pairing: numbers of 3072 bits
        // and powers modulo one. Optimised in a debug build too, where it
        // is otherwise 120 times slower: a second for each power, and the
        // tests that pair took five and a half minutes of every CI run.
        .target(
            name: "SRPMath",
            path: "Sources/SRPMath",
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-O"])]
        ),
        .executableTarget(
            name: "Search",
            dependencies: ["SearchPluginAPI", "LunIcon", "SRPMath"],
            path: "Sources/Search",
            // Same reasoning as the canvas app next door: the whole interface is
            // main-thread by nature, and Swift 6's strict isolation buys nothing
            // here but ceremony.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The agent's side of AgentControl: an MCP server over stdio that
        // speaks to the Lun that's open. Foundation only.
        .executableTarget(
            name: "LunAgent",
            path: "Sources/LunAgent",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Test-only: keeps every window the unit tests make off the screen.
        .target(
            name: "NoWindows",
            path: "Tests/NoWindows",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .testTarget(
            name: "SearchTests",
            dependencies: ["Search", "NoWindows", "SRPMath"],
            path: "Tests/SearchTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
