// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "pile",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "pile", targets: ["pile"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/Hammerspoon/AXSwift.git",
            revision: "db392c6a39b6ac5946f763c2eecc89410808f04c"
        ),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "pile",
            dependencies: [
                .product(name: "AXSwift", package: "AXSwift"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources",
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(
            name: "pileTests",
            dependencies: ["pile"],
            path: "Tests/pileTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
