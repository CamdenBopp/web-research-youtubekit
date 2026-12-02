// swift-tools-version: 6.0
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Camden Bopp
import PackageDescription

let package = Package(
    name: "WebResearchYouTubeKit",
    platforms: [.iOS(.v17), .macOS(.v14), .visionOS(.v1)],
    products: [.library(name: "WebResearchYouTubeKit", targets: ["WebResearchYouTubeKit"])],
    dependencies: [
        .package(url: "https://github.com/CamdenBopp/web-research.git", from: "0.1.3"),
        .package(url: "https://github.com/b5i/YouTubeKit.git", from: "2.8.0"),
    ],
    targets: [
        .target(name: "WebResearchYouTubeKit", dependencies: [
            .product(name: "BrowserKit", package: "web-research"),
            .product(name: "HTMLDOM", package: "web-research"),
            .product(name: "YouTubeKit", package: "YouTubeKit"),
        ]),
        .testTarget(name: "WebResearchYouTubeKitTests", dependencies: ["WebResearchYouTubeKit"]),
    ]
)
