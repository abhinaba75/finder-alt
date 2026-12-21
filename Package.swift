// swift-tools-version: 6.0

import PackageDescription

var products: [Product] = [
    .library(name: "AsterCore", targets: ["AsterCore"])
]
#if os(macOS)
// The app and CLI product names are distinct on macOS so their product build
// folders do not collide on a case-insensitive volume. The app bundle still
// installs this binary as Contents/Helpers/aster.
products.append(.executable(name: "AsterCLI", targets: ["AsterCLI"]))
#else
products.append(.executable(name: "aster", targets: ["AsterCLI"]))
#endif

var targets: [Target] = [
    .target(name: "AsterCore", resources: [.copy("Resources/Localizable.xcstrings")]),
    .executableTarget(
        name: "AsterCLI",
        dependencies: ["AsterCore"],
        path: "Sources/AsterCLI",
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(name: "AsterCoreTests", dependencies: ["AsterCore"])
]

#if os(macOS)
products.append(.executable(name: "Aster", targets: ["AsterApp"]))
targets.append(
    .executableTarget(
        name: "AsterApp",
        dependencies: ["AsterCore"],
        path: "Sources/Aster",
        swiftSettings: [.swiftLanguageMode(.v5)]
    )
)
products.append(.executable(name: "AsterConvert", targets: ["AsterConvert"]))
targets.append(
    .executableTarget(
        name: "AsterConvert",
        dependencies: ["AsterCore"],
        path: "Sources/AsterConvert",
        swiftSettings: [.swiftLanguageMode(.v5)]
    )
)
#endif

let package = Package(
    name: "Aster",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: products,
    targets: targets
)
