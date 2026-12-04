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
        // 历史估算链路（本机日志估算、换算率学习、命令行补查、用量提醒）：App 不依赖它，只留给自检。
        // App、Core、启动助手和运行测试都不得 import 它，见 scripts/check-legacy-imports.py
        .target(name: "QuotaPetLegacy", dependencies: ["QuotaPetCore"]),
        .executableTarget(name: "QuotaPetLauncher", dependencies: ["QuotaPetCore"]),
        // 菜单栏 App 本体
        .executableTarget(name: "QuotaPet", dependencies: ["QuotaPetCore"]),
        // 核心逻辑保留可执行自检；下面的运行时 XCTest 需要完整 Xcode。
        .executableTarget(name: "QuotaPetChecks", dependencies: ["QuotaPetCore", "QuotaPetLegacy"]),
        .testTarget(name: "QuotaPetRuntimeTests", dependencies: ["QuotaPet", "QuotaPetCore"]),
    ],
    swiftLanguageModes: [.v5]
)
