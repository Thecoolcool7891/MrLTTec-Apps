// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MrLTTecCast",
    platforms: [.iOS("26.0")],
    products: [
        // xtool wants exactly one library product: the app itself.
        .library(name: "MrLTTecCast", targets: ["MrLTTecCast"]),
    ],
    targets: [
        .target(name: "MrLTTecCast", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
