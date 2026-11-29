// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Soglia",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SMCBridge", path: "Sources/SMCBridge", linkerSettings: [.linkedFramework("IOKit")]),
        .target(
            name: "PowerUIBridge",
            path: "Sources/PowerUIBridge",
            linkerSettings: [.linkedFramework("Foundation")]
        ),
        .target(name: "SogliaKit", path: "Sources/SogliaKit"),
        .executableTarget(
            name: "sogliad",
            dependencies: ["SogliaKit", "SMCBridge", "PowerUIBridge"],
            path: "Sources/sogliad",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(name: "Soglia", dependencies: ["SogliaKit"], path: "Sources/Soglia"),
        .testTarget(name: "SogliaKitTests", dependencies: ["SogliaKit"], path: "Tests/SogliaKitTests"),
    ]
)
