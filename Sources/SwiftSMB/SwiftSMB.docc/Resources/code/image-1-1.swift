// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "PhotoBrowser",
    platforms: [.macOS(.v13)],
    dependencies: [
        // The EXIFKit trait is off by default, so that packages that don't need it never fetch EXIFKit.
        .package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.3.0", traits: ["EXIFKit"]),
    ],
    targets: [
        .executableTarget(
            name: "PhotoBrowser",
            dependencies: [
                .product(name: "SwiftSMB", package: "SwiftSMB"),
                .product(name: "SwiftSMBEXIFKit", package: "SwiftSMB"),
            ]
        ),
    ]
)
