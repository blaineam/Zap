// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ZapCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ZapCore", targets: ["ZapCore"])
    ],
    targets: [
        .target(
            name: "ZapCore",
            path: "Sources/ZapCore",
            resources: [
                // Bundled offline-fallback content snapshot. The host app
                // ships the same packs at its own bundle root too; this copy
                // lets ZapCore unit tests + previews resolve a question bank
                // without any network or app bundle.
                .copy("Content/bundled")
            ]
        ),
        .testTarget(
            name: "ZapCoreTests",
            dependencies: ["ZapCore"],
            path: "Tests/ZapCoreTests"
        )
    ]
)
