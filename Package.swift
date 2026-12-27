// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BOKKIEditor",
    // The .finalier format kit needs macOS 15 / iOS 18. The app itself already runs there, so this raises the
    // package floor to the app's floor rather than the other way round.
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "EditorAgent", targets: ["EditorAgent"]),
        .library(name: "BOKKICore", targets: ["BOKKICore"]),
        .library(name: "BOKKIVerifyKit", targets: ["BOKKIVerifyKit"]),
        .executable(name: "bokki-cli", targets: ["bokki-cli"]),
        .executable(name: "bokki-verify", targets: ["bokki-verify"]),
    ],
    dependencies: [
        // A sibling checkout rather than a versioned dependency: the two apps and the kit are edited together and
        // the kit has no releases to resolve. A second external package here would mean a second source of truth
        // for the format, which is exactly what the kit exists to prevent.
        .package(path: "../finalier-kit"),
        .package(url: "https://github.com/yongyeonyu/bokki-byoa-swift.git", revision: "7e39d4d2a1ab7150f10613b46e47fa7ef4755a0b"),
        // The encoder core shared with BOKKI Encoder and FINALiER, wired the same way and for the same reason.
        .package(path: "../bokki-encoder-kit"),
    ],
    targets: [
        .target(name: "EditorAgent", dependencies: [
            "BOKKICore", .product(name: "BOKKIBYOA", package: "bokki-byoa-swift")
        ], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(
            name: "BOKKICore",
            dependencies: [
                .product(name: "FinalierProjectFormatKit", package: "finalier-kit"),
                .product(name: "FinalierPackageIO", package: "finalier-kit"),
                .product(name: "BokkiEncoderCore", package: "bokki-encoder-kit"),
            ],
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
            dependencies: ["BOKKICore", "BOKKIVerifyKit", "EditorAgent", .product(name: "BOKKIBYOA", package: "bokki-byoa-swift")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
