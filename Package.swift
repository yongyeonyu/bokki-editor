// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BOKKIEditor",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "BOKKICore", targets: ["BOKKICore"]),
        .executable(name: "bokki-cli", targets: ["bokki-cli"]),
    ],
    targets: [
        .target(
            name: "BOKKICore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "bokki-cli",
            dependencies: ["BOKKICore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BOKKICoreTests",
            dependencies: ["BOKKICore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
