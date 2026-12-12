// swift-tools-version: 5.9
import PackageDescription

// 可移除性（D-07）：ChunkingAndStitching 相關的三行皆以 `REMOVABLE:ChunkingAndStitching` 標記，
// scripts/verify_removability.sh 會刪除這三行與對應目錄。
let package = Package(
    name: "MeetingKit",
    defaultLocalization: "zh-Hant",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "MeetingKit", targets: [
            "MeetingCore",
            "AudioCapture",
            "GeminiClient",
            "TranscriptParsing",
            "ChineseConversion",
            "Summarization",
            "SecretsAndSettings",
            "Persistence",
            "Orchestration",
            "ChunkingAndStitching", // REMOVABLE:ChunkingAndStitching
        ]),
    ],
    targets: [
        .target(name: "MeetingCore"),
        .target(name: "AudioCapture", dependencies: ["MeetingCore"]),
        .target(name: "GeminiClient", dependencies: ["MeetingCore"]),
        .target(name: "TranscriptParsing", dependencies: ["MeetingCore"]),
        .target(name: "ChineseConversion", dependencies: ["MeetingCore"], resources: [.copy("Dictionary")]),
        .target(name: "Summarization", dependencies: ["MeetingCore"]),
        .target(name: "SecretsAndSettings", dependencies: ["MeetingCore"]),
        .target(name: "Persistence", dependencies: ["MeetingCore"]),
        .target(name: "Orchestration", dependencies: ["MeetingCore"]),
        .target(name: "ChunkingAndStitching", dependencies: ["MeetingCore"]), // REMOVABLE:ChunkingAndStitching

        .target(
            name: "MeetingKitTestSupport",
            dependencies: ["MeetingCore", "GeminiClient"],
            path: "Tests/MeetingKitTestSupport",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "TranscriptParsingTests", dependencies: ["TranscriptParsing", "MeetingKitTestSupport"]),
        .testTarget(name: "OpenCCPostProcessorTests", dependencies: ["ChineseConversion", "MeetingKitTestSupport"]),
        .testTarget(name: "TranscriptAssemblerTests", dependencies: ["TranscriptParsing", "ChineseConversion", "Orchestration", "Persistence", "MeetingKitTestSupport"]),
        .testTarget(name: "GeminiClientRequestTests", dependencies: ["GeminiClient", "MeetingKitTestSupport"]),
        .testTarget(name: "KeychainAndSettingsTests", dependencies: ["SecretsAndSettings", "GeminiClient", "TranscriptParsing", "ChineseConversion", "Orchestration", "Persistence", "Summarization", "MeetingKitTestSupport"]),
        .testTarget(name: "PersistenceAndExportTests", dependencies: ["Persistence", "Orchestration", "TranscriptParsing", "ChineseConversion", "Summarization", "MeetingKitTestSupport"]),
        .testTarget(name: "MeetingSummaryTests", dependencies: ["Summarization", "ChineseConversion", "MeetingKitTestSupport"]),
        .testTarget(name: "PipelineIntegrationTests", dependencies: ["Orchestration", "GeminiClient", "TranscriptParsing", "ChineseConversion", "Summarization", "Persistence", "AudioCapture", "MeetingKitTestSupport"]),
        .testTarget(name: "ChunkingAndStitchingTests", dependencies: ["ChunkingAndStitching", "Orchestration", "GeminiClient", "TranscriptParsing", "ChineseConversion", "Persistence", "MeetingKitTestSupport"]), // REMOVABLE:ChunkingAndStitching
    ]
)
