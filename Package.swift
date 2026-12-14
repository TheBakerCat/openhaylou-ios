// swift-tools-version: 6.0
// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let phonProtoInclude = "\(packageDir)/deps/libphon/deps/phon-proto/include"

let package = Package(
    name: "OpenHaylou",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OpenHaylouKit",
            targets: ["OpenHaylouKit"]
        ),
        .library(
            name: "OpenHaylouUI",
            targets: ["OpenHaylouUI"]
        )
    ],
    dependencies: [
        .package(path: "deps/libphon")
    ],
    targets: [
        .target(
            name: "OpenHaylouKit",
            dependencies: [
                .product(name: "CPhon", package: "libphon")
            ],
            path: "Sources/OpenHaylouKit",
            swiftSettings: [
                .unsafeFlags(["-Xcc", "-I\(phonProtoInclude)"])
            ],
            linkerSettings: [
                .linkedFramework("CoreBluetooth", .when(platforms: [.iOS, .macOS])),
                .linkedFramework("ExternalAccessory", .when(platforms: [.iOS]))
            ]
        ),
        .target(
            name: "OpenHaylouUI",
            dependencies: ["OpenHaylouKit"],
            path: "Sources/OpenHaylouUI",
            swiftSettings: [
                .unsafeFlags(["-Xcc", "-I\(phonProtoInclude)"])
            ]
        ),
        .testTarget(
            name: "OpenHaylouKitTests",
            dependencies: [
                .product(name: "CPhon", package: "libphon"),
                "OpenHaylouKit",
                "OpenHaylouUI"
            ],
            path: "Tests/OpenHaylouKitTests",
            swiftSettings: [
                .unsafeFlags(["-Xcc", "-I\(phonProtoInclude)"])
            ]
        )
    ],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx20
)
