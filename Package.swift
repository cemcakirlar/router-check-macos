// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RouterCheck",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "RouterCheck"
        ),
        .testTarget(
            name: "RouterCheckTests",
            dependencies: ["RouterCheck"]
        )
    ]
)
