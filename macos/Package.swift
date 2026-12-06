// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hostdeck",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Hostdeck", path: "Sources/Hostdeck")
    ]
)
