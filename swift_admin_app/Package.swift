// swift-tools-version:5.9
import PackageDescription

// CI self-checks: DayEngine + LedgerCore + PosCore + Outbox are
// pure Foundation, so `swift test` on the macOS runner asserts the
// locked Dec 7/8 golden fixtures and the Phase 3/4 ledger + POS
// rules (mocks only) without a simulator. The iOS app target
// (project.yml / XcodeGen) compiles the same source files.
let package = Package(
    name: "SSmartDayEngine",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "SSmartDayEngine", path: "SSmartSwift",
                sources: ["DayEngine.swift", "LedgerCore.swift",
                          "PosCore.swift", "Outbox.swift"]),
        .testTarget(name: "DayEngineTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/DayEngineTests"),
        .testTarget(name: "LedgerCoreTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/LedgerCoreTests"),
        .testTarget(name: "PosCoreTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/PosCoreTests"),
    ]
)
