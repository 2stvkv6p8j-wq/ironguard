// swift-tools-version: 6.1
import PackageDescription

// Pure logic lives in IGCore/ProtectionCore/SavingsCore/RecoveryCore/BackupCore and has no
// UIKit/SwiftUI dependency, so it is unit-testable with `swift test` on macOS.
// DesignSystem is SwiftUI and iOS-only.
let package = Package(
    name: "IronGuardKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "IGCore", targets: ["IGCore"]),
        .library(name: "ProtectionCore", targets: ["ProtectionCore"]),
        .library(name: "SavingsCore", targets: ["SavingsCore"]),
        .library(name: "RecoveryCore", targets: ["RecoveryCore"]),
        .library(name: "BackupCore", targets: ["BackupCore"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
    ],
    targets: [
        .target(name: "IGCore"),
        .target(name: "ProtectionCore", dependencies: ["IGCore"]),
        .target(name: "SavingsCore", dependencies: ["IGCore"]),
        .target(name: "RecoveryCore", dependencies: ["IGCore"]),
        .target(name: "BackupCore", dependencies: ["IGCore", "ProtectionCore", "SavingsCore", "RecoveryCore"]),
        .target(name: "DesignSystem", dependencies: ["IGCore"], resources: [.process("Resources")]),
        .testTarget(
            name: "IronGuardKitTests",
            dependencies: ["IGCore", "ProtectionCore", "SavingsCore", "RecoveryCore", "BackupCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
