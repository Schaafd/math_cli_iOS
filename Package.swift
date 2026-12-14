// swift-tools-version: 6.2
import PackageDescription

// Development harness for the same native sources that ship in the iOS app.
// The SwiftUI app and its tests are built by MathCLI.xcodeproj.
let package = Package(
    name: "MathCLIEngineTools",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "mathcli-tool", targets: ["MathCLITool"])],
    targets: [
        .executableTarget(
            name: "MathCLITool",
            path: "MathCLI",
            exclude: ["App", "Features", "Models", "Resources/Assets.xcassets", "Resources/MathCLI.storekit",
                      "Resources/GraphSnap.wav", "Resources/SwiftMath-LICENSE.txt",
                      "Resources/PrivacyInfo.xcprivacy", "Resources/MathCLI.entitlements"],
            sources: ["Core", "Variables", "Functions", "Tool"],
            resources: [.copy("Resources/Commands.json")],
            swiftSettings: [.defaultIsolation(MainActor.self), .unsafeFlags(["-Xcc", "-DACCELERATE_NEW_LAPACK"])]
        )
    ],
    swiftLanguageModes: [.v5]
)
