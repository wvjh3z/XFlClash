// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "xboard_desktop",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "xboard-desktop", targets: ["xboard_desktop"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "xboard_desktop",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        )
    ]
)
