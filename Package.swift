// swift-tools-version:5.8
import PackageDescription

let package = Package(
    name: "Deck6",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Deck6",
            path: "Sources/Deck6"
        )
    ]
)
