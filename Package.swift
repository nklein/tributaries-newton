// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "tributaries-newton",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "NewtonComponent", targets: ["NewtonComponent"]),
        .executable(name: "newton", targets: ["Newton"]),
    ],
    dependencies: [
        // The protocol: serving, registering, subscribing. It brings the generated
        // protocol code from the Buf Schema Registry, which
        // .swiftpm/configuration/registries.json tells SwiftPM how to find.
        .package(url: "https://github.com/nklein/tributaries-swift-kit.git", exact: "0.5.20261217"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
    ],
    targets: [
        // Configuration, root mapping, and the shader's uniforms. No UI, no GPU, no gRPC.
        .target(name: "NewtonCore"),
        // The component: its spec, the sink, and the Metal view (macOS and iOS).
        .target(
            name: "NewtonComponent",
            dependencies: [
                "NewtonCore",
                .product(name: "TributariesKit", package: "tributaries-swift-kit"),
                .product(name: "TributariesUI", package: "tributaries-swift-kit"),
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        // The standalone app: the command line, and a window per instance.
        .executableTarget(
            name: "Newton",
            dependencies: [
                "NewtonComponent", "NewtonCore",
                .product(name: "TributariesKit", package: "tributaries-swift-kit"),
                .product(name: "TributariesUI", package: "tributaries-swift-kit"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        .testTarget(name: "NewtonCoreTests", dependencies: ["NewtonCore"]),
        .testTarget(
            name: "NewtonComponentTests",
            dependencies: [
                "NewtonComponent", "NewtonCore",
                .product(name: "TributariesKit", package: "tributaries-swift-kit"),
                .product(name: "TributariesUI", package: "tributaries-swift-kit"),
            ]
        ),
    ]
)
