// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "LosslessSwitcher",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "LosslessSwitcher", targets: ["LosslessSwitcher"])
    ],
    dependencies: [
        .package(url: "https://github.com/JohnSundell/Sweep.git", .upToNextMajor(from: "0.4.0")),
        .package(url: "https://github.com/rnine/SimplyCoreAudio.git", branch: "develop"),
        .package(url: "https://github.com/ejbills/mediaremote-adapter", branch: "master")
    ],
    targets: [
        .executableTarget(
            name: "LosslessSwitcher",
            dependencies: [
                .product(name: "Sweep", package: "Sweep"),
                .product(name: "SimplyCoreAudio", package: "SimplyCoreAudio"),
                .product(name: "MediaRemoteAdapter", package: "mediaremote-adapter")
            ],
            path: "Quality",
            exclude: [
                "Assets.xcassets",
                "Preview Content",
                "Quality.entitlements"
            ],
            resources: [
                .copy("LosslessSwitcher.sdef")
            ]
        )
    ]
)
