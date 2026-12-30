// swift-tools-version:5.10
import PackageDescription

// 外部ライブラリは使わない方針（中身をすべて自分で読めるようにするため）。
let package = Package(
    name: "ClipboardHistory",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ClipboardHistory", targets: ["ClipboardHistory"]),
    ],
    targets: [
        // 画面を持たない中核部分（保存・検索・分類）。単体テストの対象。
        .target(
            name: "ClipCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // メニューバーアプリ本体（AppKit / SwiftUI）。
        .executableTarget(
            name: "ClipboardHistory",
            dependencies: ["ClipCore"],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("Vision"),
                .linkedFramework("Quartz"),
                .linkedFramework("PDFKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "ClipCoreTests",
            dependencies: ["ClipCore"],
            // secretlint のテスト用データ（MIT License, © azu）。THIRD_PARTY_NOTICES.md を参照。
            resources: [.copy("Fixtures")]
        ),
    ]
)
