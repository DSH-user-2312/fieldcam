// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FieldCamCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v13)
    ],
    products: [
        .library(name: "FieldCamCore", targets: ["FieldCamCore"]),
        .executable(name: "fieldcam-simtest", targets: ["FieldCamSimTest"])
    ],
    targets: [
        .target(
            name: "FieldCamCore",
            path: "Sources/FieldCamCore"
        ),
        .executableTarget(
            name: "FieldCamSimTest",
            dependencies: ["FieldCamCore"],
            path: "Sources/FieldCamSimTest"
        ),
        .testTarget(
            name: "FieldCamCoreTests",
            dependencies: ["FieldCamCore"],
            path: "Tests/FieldCamCoreTests"
        )
    ]
)
