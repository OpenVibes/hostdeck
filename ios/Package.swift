// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HostdeckIOS",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "HostdeckKit", targets: ["HostdeckKit"]),
    ],
    targets: [
        .target(
            name: "HostdeckKit",
            path: "Sources/HostdeckKit"
        ),
        .testTarget(
            name: "HostdeckKitTests",
            dependencies: ["HostdeckKit"],
            path: "Tests/HostdeckKitTests"
        ),
    ]
)
