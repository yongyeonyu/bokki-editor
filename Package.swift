// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BOKKIEditor",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "BOKKICore", targets: ["BOKKICore"]),
        .library(name: "BOKKIVerifyKit", targets: ["BOKKIVerifyKit"]),
        .executable(name: "bokki-cli", targets: ["bokki-cli"]),
        .executable(name: "bokki-verify", targets: ["bokki-verify"]),
    ],
    targets: [
        .target(
            name: "BOKKICore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "BOKKIVerifyKit",
            dependencies: ["BOKKICore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "bokki-verify",
            dependencies: ["BOKKIVerifyKit", "BOKKICore"],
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
