// swift-tools-version:5.9
import PackageDescription

// CI self-checks: DayEngine + LedgerCore + PosCore + Outbox +
// Phase5Core are
// pure Foundation, so `swift test` on the macOS runner asserts the
// locked Dec 7/8 golden fixtures and the Phase 3/4/5 ledger + POS + Ask/design
// rules (mocks only) without a simulator. The iOS app target
// (project.yml / XcodeGen) compiles the same source files.
let package = Package(
    name: "SSmartDayEngine",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "SSmartDayEngine", path: "SSmartSwift",
                sources: ["DayEngine.swift", "ShopData.swift", "LedgerCore.swift",
                          "PosCore.swift", "Outbox.swift",
                          "Phase5Core.swift", "CompleteCore.swift"]),
        .testTarget(name: "DayEngineTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/DayEngineTests"),
        .testTarget(name: "LedgerCoreTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/LedgerCoreTests"),
        .testTarget(name: "PosCoreTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/PosCoreTests"),
        .testTarget(name: "Phase5CoreTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/Phase5CoreTests"),
    ]
)
