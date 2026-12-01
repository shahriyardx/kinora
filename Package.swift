// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kinora",
    platforms: [.macOS(.v26)],
    targets: [
        .systemLibrary(name: "CMPV"),
        .executableTarget(
            name: "Kinora",
            dependencies: ["CMPV"],
            swiftSettings: [.unsafeFlags(["-Xcc", "-I/opt/homebrew/include"])],
            linkerSettings: [.unsafeFlags(["-L/opt/homebrew/lib", "-lmpv", "-Xlinker", "-rpath", "-Xlinker", "/opt/homebrew/lib"])]
        ),
        .testTarget(name: "KinoraTests", dependencies: ["Kinora"]),
    ],
    swiftLanguageModes: [.v5]
)
