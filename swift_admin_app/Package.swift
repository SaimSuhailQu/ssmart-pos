// swift-tools-version:5.9
import PackageDescription

// CI self-check for the unified day engine: the engine is pure
// Foundation, so `swift test` on the macOS runner asserts the locked
// Dec 7/8 golden fixtures without a simulator. The iOS app target
// (project.yml / XcodeGen) compiles the same DayEngine.swift file.
let package = Package(
    name: "SSmartDayEngine",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "SSmartDayEngine", path: "SSmartSwift",
                sources: ["DayEngine.swift"]),
        .testTarget(name: "DayEngineTests", dependencies: ["SSmartDayEngine"],
                    path: "Tests/DayEngineTests"),
    ]
)
