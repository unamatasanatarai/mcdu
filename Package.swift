// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "ncdx",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(
            name: "ncdx",
            targets: ["ncdx"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "ncdx",
            dependencies: [],
            path: "Sources/App"
        ),
        .testTarget(
            name: "AppTests",
            dependencies: ["ncdx"],
            path: "Tests/AppTests"
        )
    ]
)
