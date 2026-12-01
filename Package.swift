// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LumaSync",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LumaSync", targets: ["LumaSync"])
    ],
    targets: [
        .executableTarget(
            name: "LumaSync",
            path: "Sources/LumaSync",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit")
            ]
        )
    ]
)
