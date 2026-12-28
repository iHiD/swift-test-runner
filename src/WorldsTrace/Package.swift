// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "WorldsTrace",
    platforms: [.macOS(.v13)],
    dependencies: [
        // The tool only parses, so its swift-syntax needn't match the compiler that builds the program.
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")
    ],
    targets: [
        .executableTarget(
            name: "WorldsTrace",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        )
    ]
)
