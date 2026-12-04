// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Espresso",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "EspressoApp", targets: ["EspressoApp"]),
        .executable(name: "espresso", targets: ["EspressoCLI"])
    ],
    targets: [
        .executableTarget(name: "EspressoApp", dependencies: ["EspressoCLICore"], path: "Sources/Espresso"),
        .target(name: "EspressoCLICore"),
        .executableTarget(name: "EspressoCLI", dependencies: ["EspressoCLICore"]),
        .testTarget(name: "EspressoCLICoreTests", dependencies: ["EspressoCLICore"])
    ]
)
