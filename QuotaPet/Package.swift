// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuotaPet",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "QuotaPet", targets: ["QuotaPet"]),
    ],
    targets: [
        // 纯逻辑：数据解析、窗口推算、宠物的心情和表情。不依赖 AppKit，方便自检。
        .target(name: "QuotaPetCore"),
        .executableTarget(name: "QuotaPetLauncher", dependencies: ["QuotaPetCore"]),
        // 菜单栏 App 本体
        .executableTarget(name: "QuotaPet", dependencies: ["QuotaPetCore"]),
        // 核心逻辑保留可执行自检；下面的运行时 XCTest 需要完整 Xcode。
        .executableTarget(name: "QuotaPetChecks", dependencies: ["QuotaPetCore"]),
        .testTarget(name: "QuotaPetRuntimeTests", dependencies: ["QuotaPet", "QuotaPetCore"]),
    ],
    swiftLanguageModes: [.v5]
)
