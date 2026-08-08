// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacRuler",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MacRuler",
            path: "Sources/MacRuler"
        )
    ]
)
