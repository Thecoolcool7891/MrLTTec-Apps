// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MrLTTecCast",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "MrLTTecCast", targets: ["MrLTTecCast"]),           // the app
        .library(name: "ScreenBroadcast", targets: ["ScreenBroadcast"]),   // the screen mirror extension
    ],
    targets: [
        .target(name: "MrLTTecCast", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "ScreenBroadcast", swiftSettings: [.swiftLanguageMode(.v5)], linkerSettings: [
            // iOS starts SampleHandler by name, so nothing refers to it and the linker would throw it away.
            .unsafeFlags(["-Xlinker", "-u", "-Xlinker", "_OBJC_CLASS_$_SampleHandler"]),
        ]),
    ]
)
