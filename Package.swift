// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RebirthLauncher",
    platforms: [.macOS(.v26)],
    dependencies: [
        // The language picker, window behavior, layout probes and grid overlay, shared by my Mac apps. No Sparkle.
        .package(url: "https://github.com/matguitarist/AppShellKit", from: "0.5.0"),
        // The Log page's viewer and the app's own log, shared by my Mac apps.
        .package(url: "https://github.com/matguitarist/LogKit", from: "0.8.0"),
        // git, dotnet, Godot and codesign, with output read line by line and a stop that ends them, shared by my Mac apps.
        .package(url: "https://github.com/matguitarist/ProcessKit", from: "0.5.0"),
        // Godot's zip, its export templates, and the ROM read out of a .zip, shared by my Mac apps.
        .package(url: "https://github.com/matguitarist/ArchiveKit", from: "0.4.0"),
        // Rebirth's releases and Godot's downloads with progress and retries, shared by my apps.
        .package(url: "https://github.com/matguitarist/DownloadKit", from: "0.5.0"),
        // state.json saved atomically, shared by my Mac apps.
        .package(url: "https://github.com/matguitarist/FileKit", from: "0.5.0"),
        // The self-test's lines and exit code, the snapshots and the /tmp guard, shared by my Mac apps.
        .package(url: "https://github.com/matguitarist/AppTestKit", from: "0.4.0"),
        // Upstream update checking, versioned changelogs, and shared launcher screens.
        .package(url: "https://github.com/matguitarist/LauncherKit", from: "0.10.0"),
    ],
    targets: [
        // Rules and data logic with no SwiftUI, so tests run without the app.
        .target(name: "RebirthLauncherKit", dependencies: [.product(name: "ProcessKit", package: "ProcessKit"),
                                                          .product(name: "ArchiveKit", package: "ArchiveKit"),
                                                          .product(name: "DownloadKit", package: "DownloadKit"),
                                                          .product(name: "FileKit", package: "FileKit"),
                                                          .product(name: "LauncherKit", package: "LauncherKit")]),
        .executableTarget(
            name: "RebirthLauncher",
            dependencies: ["RebirthLauncherKit", .product(name: "AppShellKit", package: "AppShellKit"),
                           .product(name: "AppShellDesign", package: "AppShellKit"),
                           .product(name: "LogKit", package: "LogKit"), .product(name: "LogKitUI", package: "LogKit"),
                           .product(name: "DownloadKit", package: "DownloadKit"), .product(name: "FileKit", package: "FileKit"),
                           .product(name: "AppTestKit", package: "AppTestKit"),
                           .product(name: "LauncherKit", package: "LauncherKit"),
                           .product(name: "LauncherKitUI", package: "LauncherKit")],
            // App code runs on the main thread unless you say otherwise.
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "RebirthLauncherKitTests", dependencies: ["RebirthLauncherKit", .product(name: "DownloadKit", package: "DownloadKit")]),
    ]
)
