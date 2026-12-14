// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Spool",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Spool", targets: ["Spool"])],
    dependencies: [
        .package(url: "https://github.com/mpvkit/MPVKit.git", exact: "1.1.1"),
    ],
    targets: [
        .executableTarget(name: "Spool", dependencies: [.product(name: "MPVKit", package: "MPVKit")]),
        .testTarget(name: "SpoolTests", dependencies: ["Spool"]),
    ]
)
