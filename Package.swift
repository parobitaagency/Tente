// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Tente",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Puts windows into the SkyLight space above the lock screen.
        .package(url: "https://github.com/Lakr233/SkyLightWindow", exact: "1.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Tente",
            dependencies: ["SkyLightWindow"],
            path: "Sources/Tente",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
