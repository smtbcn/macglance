// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacGlance",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacGlance", targets: ["MacGlance"])
    ],
    targets: [
        .executableTarget(
            name: "MacGlance",
            path: "Sources/MacGlance"
        )
    ]
)
