// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "mcdu",
    platforms: [
        .macOS("12.7.6")
    ],
    products: [
        .executable(
            name: "mcdu",
            targets: ["mcdu"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "mcdu",
            dependencies: [],
            path: "Sources/App"
        ),
        .testTarget(
            name: "AppTests",
            dependencies: ["mcdu"],
            path: "Tests/AppTests"
        )
    ]
)
