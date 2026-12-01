// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Lumen",
    platforms: [.macOS(.v26)],
    targets: [
        .systemLibrary(name: "CMPV"),
        .executableTarget(
            name: "Lumen",
            dependencies: ["CMPV"],
            swiftSettings: [.unsafeFlags(["-Xcc", "-I/opt/homebrew/include"])],
            linkerSettings: [.unsafeFlags(["-L/opt/homebrew/lib", "-lmpv", "-Xlinker", "-rpath", "-Xlinker", "/opt/homebrew/lib"])]
        ),
        .testTarget(name: "LumenTests", dependencies: ["Lumen"]),
    ],
    swiftLanguageModes: [.v5]
)
