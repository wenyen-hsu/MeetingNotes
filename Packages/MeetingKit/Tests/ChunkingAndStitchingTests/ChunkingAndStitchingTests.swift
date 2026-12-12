import XCTest
import AVFoundation
import MeetingCore
@testable import ChunkingAndStitching
import TranscriptParsing
import ChineseConversion
import Orchestration
import Persistence
import GeminiClient
import MeetingKitTestSupport

typealias Turn = SyntheticMeetingBuilder.Turn
typealias Window = SyntheticMeetingBuilder.ChunkWindow

/// 測試用：產生 9.3 合成情境
struct Scenario {
    var turns: [Turn]
    var windows: [Window]

    static let filler = Array("我們討論議題進度確認時程安排預算資源")
    static func text(_ seconds: Double, seed: Int = 0) -> String {
        let n = max(1, Int(seconds * 4))
        return String((0..<n).map { filler[($0 + seed) % filler.count] })
    }
    /// 在 [from, to) 內 speakers 輪流，每輪 len 秒（含 2 s 間隔）
    static func rotation(_ speakers: [String], from: Double, to: Double, len: Double = 20) -> [Turn] {
        var out: [Turn] = []; var t = from; var i = 0
        while t + len <= to { out.append(Turn(speakers[i % speakers.count], t, t + len - 2, text(len - 2, seed: i))); t += len; i += 1 }
        return out
    }

    var builder: SyntheticMeetingBuilder { SyntheticMeetingBuilder(turns: turns) }
    var plans: [ChunkPlan] { windows.enumerated().map { ChunkPlan(index: $0.offset, startSeconds: $0.element.startSeconds, endSeconds: $0.element.endSeconds, isWholeFile: false) } }
    func parsed() -> [ParsedChunkTranscript] {
        windows.enumerated().map { try! TranscriptParser().parse(builder.response(window: $0.element), chunkOffset: $0.element.startSeconds, chunkIndex: $0.offset) }
    }
    func stitch(_ config: AlignmentConfig = AlignmentConfig()) -> StitchResult {
        OverlapSpeakerAlignmentEngine().stitch(chunks: parsed(), plans: plans, config: config)
    }
    /// 依開始時間找 truth
    func truth(at start: Double) -> String? {
        builder.tokens.first { abs($0.start - start) < 1e-6 }?.truth
    }
}

final class ChunkingAndStitchingTests: XCTestCase {
    let strategy = FixedWindowSegmentationStrategy()
    func plan(_ t: Double, d: Int = 900, o: Int = 30, enable: Bool = true) -> [[Double]] {
        strategy.plan(totalDurationSeconds: t, config: ChunkingConfig(enableChunking: enable, chunkDurationSeconds: d, chunkOverlapSeconds: o)).map { [$0.startSeconds, $0.endSeconds] }
    }

    // MARK: A. 切片計畫與匯出

    func test_C01_shortFileNotChunked() {
        let p = strategy.plan(totalDurationSeconds: 600, config: ChunkingConfig())
        XCTAssertEqual(p.count, 1); XCTAssertTrue(p[0].isWholeFile); XCTAssertEqual(p[0].endSeconds, 600)
    }
    func test_C02_exactly900NotChunked() { XCTAssertEqual(plan(900), [[0, 900]]) }
    func test_C03_901TwoChunks() { XCTAssertEqual(plan(901), [[0, 900], [870, 901]]) }
    func test_C04_1800ThreeChunks() { XCTAssertEqual(plan(1800), [[0, 900], [870, 1770], [1740, 1800]]) }
    func test_C05_3600FiveChunksBillingRatio() {
        let p = plan(3600)
        XCTAssertEqual(p, [[0, 900], [870, 1770], [1740, 2640], [2610, 3510], [3480, 3600]])
        let billed = p.reduce(0) { $0 + $1[1] - $1[0] }
        XCTAssertEqual(billed, 3720)
        XCTAssertEqual(billed / 3600, 1.0333, accuracy: 0.0001)
    }
    func test_C06_overlapVariants() {
        XCTAssertEqual(plan(1800, o: 20), [[0, 900], [880, 1780], [1760, 1800]])
        XCTAssertEqual(plan(1800, o: 60), [[0, 900], [840, 1740], [1680, 1800]])
    }
    func test_C07_settingsClamping() {
        func v(_ d: Int, _ o: Int, adv: Bool = false) -> (ChunkingConfig, [SettingsIssue]) {
            ChunkingValidator.validate(ChunkingConfig(chunkDurationSeconds: d, chunkOverlapSeconds: o), allowLongChunks: adv)
        }
        XCTAssertEqual(v(900, 5).0.chunkOverlapSeconds, 10); XCTAssertTrue(v(900, 5).1.contains(.warnLowOverlap))
        XCTAssertEqual(v(900, 200).0.chunkOverlapSeconds, 120)
        XCTAssertEqual(v(300, 150).0.chunkOverlapSeconds, 100)
        XCTAssertEqual(v(60, 30).0.chunkDurationSeconds, 120)
        XCTAssertEqual(v(1200, 30).0.chunkDurationSeconds, 900)
        XCTAssertEqual(v(1200, 30, adv: true).0.chunkDurationSeconds, 1200)
        let geq = v(120, 120).0
        XCTAssertLessThan(geq.chunkOverlapSeconds, geq.chunkDurationSeconds)
        XCTAssertGreaterThanOrEqual(geq.chunkDurationSeconds - geq.chunkOverlapSeconds, 60)
        XCTAssertTrue(v(120, 15).1.contains(.warnLowOverlap))
    }
    func test_C08_planPropertyTest() {
        var rng = SeededGenerator(seed: 42)
        for _ in 0..<200 {
            let t = Double(Int.random(in: 1...20000, using: &rng))
            let d = Int.random(in: 120...900, using: &rng)
            let o = Int.random(in: 10...(d / 3), using: &rng)
            let p = strategy.plan(totalDurationSeconds: t, config: ChunkingConfig(chunkDurationSeconds: d, chunkOverlapSeconds: o))
            XCTAssertEqual(p.first?.startSeconds, 0); XCTAssertEqual(p.last?.endSeconds, t)
            for (i, c) in p.enumerated() {
                XCTAssertEqual(c.index, i)
                XCTAssertLessThanOrEqual(c.durationSeconds, Double(d))
                if i > 0 { XCTAssertEqual(p[i - 1].endSeconds - c.startSeconds, Double(o)) }
            }
        }
    }
    func test_C09_exportRealM4AChunks() async throws {
        let dir = Fixtures.tempDirectory()
        let src = dir.appendingPathComponent("sine.m4a")
        try Self.writeSine(to: src, seconds: 130)
        let asset = AudioAsset(relativePath: "sine.m4a", originalFilename: "sine.m4a", container: "m4a", durationSeconds: 130, byteCount: 0, source: .recorded)
        let plans = strategy.plan(totalDurationSeconds: 130, config: ChunkingConfig(chunkDurationSeconds: 120, chunkOverlapSeconds: 10))
        XCTAssertEqual(plans.count, 2)
        for p in plans {
            let out = try await strategy.export(p, from: asset, sourceURL: src, to: dir.appendingPathComponent("chunks"))
            XCTAssertEqual(out.fileURL.pathExtension, "m4a")
            let f = try AVAudioFile(forReading: out.fileURL)
            let dur = Double(f.length) / f.fileFormat.sampleRate
            XCTAssertEqual(dur, p.durationSeconds, accuracy: 0.1, "chunk \(p.index)")
        }
    }
    static func writeSine(to url: URL, seconds: Double) throws {
        let sr = 44_100.0
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        let frames = AVAudioFrameCount(sr)
        var written = 0.0
        while written < seconds {
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buf.frameLength = frames
            for i in 0..<Int(frames) { buf.floatChannelData![0][i] = Float(sin(2 * .pi * 440 * Double(i) / sr) * 0.3) }
            try file.write(from: buf)
            written += 1
        }
    }
    func test_C10_wholeFileExportReturnsOriginal() async throws {
        let dir = Fixtures.tempDirectory()
        let src = dir.appendingPathComponent("a.m4a"); try Data([1, 2, 3]).write(to: src)
        let asset = AudioAsset(relativePath: "a.m4a", originalFilename: "a.m4a", container: "m4a", durationSeconds: 10, byteCount: 3, source: .recorded)
        let out = try await strategy.export(ChunkPlan(index: 0, startSeconds: 0, endSeconds: 10, isWholeFile: true), from: asset, sourceURL: src, to: dir.appendingPathComponent("chunks"))
        XCTAssertEqual(out.fileURL, src)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("chunks").path))
    }

    // MARK: B. 跨段講者對齊

    static func s1(swapped: Bool = true) -> Scenario {
        var turns = Scenario.rotation(["X", "Y", "Z"], from: 0, to: 860)
        turns += [Turn("X", 870.0, 885.0, Scenario.text(15)), Turn("Y", 886.0, 890.3, Scenario.text(4.3, seed: 3)), Turn("Z", 893.0, 900.0, Scenario.text(7, seed: 5))]
        turns += Scenario.rotation(["Y", "Z", "X"], from: 905, to: 1770)
        let a: [String: String?] = ["X": "spk:1", "Y": "spk:0", "Z": "spk:2"]
        let b: [String: String?] = swapped ? ["X": "spk:0", "Y": "spk:1", "Z": "spk:2"] : a
        return Scenario(turns: turns, windows: [Window(0, 900, labelMap: a), Window(870, 1770, labelMap: b)])
    }

    func assertTruthConsistent(_ sc: Scenario, _ r: StitchResult, file: StaticString = #filePath, line: UInt = #line) {
        var truthToGlobal: [String: String] = [:]
        var bad = 0
        var checked = 0
        var lookup: [Int: String] = [:]
        for t in sc.builder.tokens { lookup[Int((t.start * 1000).rounded())] = t.truth }
        for w in r.words {
            guard let s = w.startSeconds, let t = lookup[Int((s * 1000).rounded())], let g = w.globalSpeakerID else { continue }
            checked += 1
            if let prev = truthToGlobal[t], prev != g { bad += 1 } else { truthToGlobal[t] = g }
        }
        XCTAssertGreaterThan(checked, r.words.count * 9 / 10, file: file, line: line)
        XCTAssertEqual(bad, 0, "tokens with inconsistent global speaker", file: file, line: line)
        XCTAssertEqual(Set(truthToGlobal.values).count, truthToGlobal.count, "distinct truths share a global ID", file: file, line: line)
    }

    func test_C11_swappedLabelsS1() {
        let sc = Self.s1()
        let r = sc.stitch()
        XCTAssertEqual(r.chunkReports[0].localToGlobal, ["spk:1": "G1", "spk:0": "G0", "spk:2": "G2"])
        XCTAssertEqual(r.chunkReports[1].localToGlobal, ["spk:0": "G1", "spk:1": "G0", "spk:2": "G2"])
        XCTAssertGreaterThanOrEqual(r.chunkReports[1].coverage ?? 0, 0.95)
        XCTAssertTrue(r.speakers.allSatisfy { !$0.needsReview })
        XCTAssertEqual(r.chunkReports[1].status, .ok)
        assertTruthConsistent(sc, r)
    }

    func test_C12_goldenMatrix() {
        let m = [[0.04, 15.00, 0.00], [4.34, 0.02, 0.00], [0.00, 0.00, 6.96]]
        XCTAssertEqual(SpeakerAssignment.bruteForce(m), [1, 0, 2])
        XCTAssertEqual(SpeakerAssignment.hungarian(m), [1, 0, 2])
        XCTAssertEqual(SpeakerAssignment.score(m, [1, 0, 2]), 26.30, accuracy: 1e-9)
        XCTAssertEqual(SpeakerAssignment.score(m, [0, 1, 2]), 7.02, accuracy: 1e-9)
    }

    func test_C13_noSwapS2() {
        let r = Self.s1(swapped: false).stitch()
        XCTAssertEqual(r.chunkReports[1].localToGlobal, ["spk:0": "G0", "spk:1": "G1", "spk:2": "G2"])
        XCTAssertTrue(r.speakers.allSatisfy { !$0.needsReview })
    }

    static func s3() -> Scenario {
        var turns = Scenario.rotation(["X", "Y", "Z"], from: 0, to: 860)
        turns += [Turn("X", 871, 876, Scenario.text(5)), Turn("Y", 878, 883, Scenario.text(5, seed: 1)), Turn("Z", 886, 891, Scenario.text(5, seed: 2))]
        turns += Scenario.rotation(["Y", "Z", "X"], from: 900, to: 1740)
        turns += [Turn("X", 1741, 1746, Scenario.text(5)), Turn("Y", 1748, 1753, Scenario.text(5, seed: 1)), Turn("Z", 1756, 1761, Scenario.text(5, seed: 2))]
        turns += Scenario.rotation(["Z", "X", "Y"], from: 1770, to: 1800, len: 10)
        return Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": "spk:0", "Y": "spk:1", "Z": "spk:2"]),
                                                Window(870, 1770, labelMap: ["X": "spk:1", "Y": "spk:2", "Z": "spk:0"]),
                                                Window(1740, 1800, labelMap: ["X": "spk:2", "Y": "spk:0", "Z": "spk:1"])])
    }

    func test_C14_threeChunkChainS3() {
        let sc = Self.s3()
        let r = sc.stitch()
        XCTAssertEqual(r.chunkReports[1].localToGlobal, ["spk:1": "G0", "spk:2": "G1", "spk:0": "G2"])
        XCTAssertEqual(r.chunkReports[2].localToGlobal, ["spk:2": "G0", "spk:0": "G1", "spk:1": "G2"])
        assertTruthConsistent(sc, r)
        XCTAssertEqual(r.speakers.count, 3)
    }

    static func s4() -> Scenario {
        var turns = Scenario.rotation(["X", "Y"], from: 0, to: 700)
        turns += [Turn("Z", 700, 720, Scenario.text(20))]
        turns += Scenario.rotation(["X", "Y"], from: 720, to: 880)
        turns += [Turn("X", 880, 890, Scenario.text(10)), Turn("Y", 891, 899, Scenario.text(8, seed: 2))]
        turns += Scenario.rotation(["Z", "X", "Y"], from: 905, to: 1780)
        return Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": "spk:0", "Y": "spk:1", "Z": "spk:2"]),
                                                Window(880, 1780, labelMap: ["X": "spk:1", "Y": "spk:0", "Z": "spk:2"])])
    }

    func test_C15_speakerSilentInOverlapS4() {
        let r = Self.s4().stitch()
        let map = r.chunkReports[1].localToGlobal
        XCTAssertEqual(map["spk:1"], "G0"); XCTAssertEqual(map["spk:0"], "G1")
        XCTAssertEqual(map["spk:2"], "G3")
        let g3 = r.speakers.first { $0.id == "G3" }!
        XCTAssertTrue(g3.needsReview); XCTAssertEqual(g3.reviewReasons, [.noOverlapEvidence])
        XCTAssertEqual(g3.suggestedMergeTargetID, "G2")
        XCTAssertNil(g3.mergedInto)
    }

    func test_C16_silentOverlapS5() {
        var turns = Scenario.rotation(["X", "Y"], from: 0, to: 860)
        turns += Scenario.rotation(["Y", "X"], from: 905, to: 1770)
        let sc = Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": "spk:0", "Y": "spk:1"]), Window(870, 1770, labelMap: ["X": "spk:1", "Y": "spk:0"])])
        let r = sc.stitch()
        XCTAssertEqual(Set(r.chunkReports[1].localToGlobal.values), ["G2", "G3"])
        XCTAssertTrue(r.speakers.filter { ["G2", "G3"].contains($0.id) }.allSatisfy(\.needsReview))
        XCTAssertTrue(r.warnings.contains(.chunkBoundaryUnaligned(chunkIndex: 1)))
    }

    func test_C17_singleSpeakerInOverlapS6() {
        var turns = Scenario.rotation(["X", "Y", "Z"], from: 0, to: 860)
        turns += [Turn("X", 870, 900, Scenario.text(30))]
        turns += Scenario.rotation(["Y", "Z", "X"], from: 905, to: 1770)
        let sc = Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": "spk:1", "Y": "spk:0", "Z": "spk:2"]),
                                                  Window(870, 1770, labelMap: ["X": "spk:0", "Y": "spk:1", "Z": "spk:2"])])
        let r = sc.stitch()
        let map = r.chunkReports[1].localToGlobal
        XCTAssertEqual(map["spk:0"], "G1")
        let newIDs = [map["spk:1"]!, map["spk:2"]!]
        XCTAssertTrue(newIDs.allSatisfy { !["G0", "G1", "G2"].contains($0) })
        for id in newIDs {
            let p = r.speakers.first { $0.id == id }!
            XCTAssertTrue(p.needsReview); XCTAssertNil(p.suggestedMergeTargetID)
        }
    }

    func test_C18_crossTalkS7() {
        var turns = Scenario.rotation(["X", "Y"], from: 0, to: 860)
        turns += [Turn("X", 871, 875, Scenario.text(4)), Turn("X", 886, 894, Scenario.text(8)), Turn("Y", 886, 894, Scenario.text(8, seed: 4)), Turn("Y", 895, 898, Scenario.text(3, seed: 1))]
        turns += Scenario.rotation(["Y", "X"], from: 905, to: 1770)
        let sc = Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": "spk:0", "Y": "spk:1"]), Window(870, 1770, labelMap: ["X": "spk:1", "Y": "spk:0"])])
        let r = sc.stitch()
        XCTAssertEqual(r.chunkReports[1].localToGlobal, ["spk:1": "G0", "spk:0": "G1"])
        XCTAssertTrue(r.speakers.allSatisfy { $0.needsReview && $0.reviewReasons.contains(.lowDominance) })
    }

    func s8(z: Double) -> Scenario {
        var turns = Scenario.rotation(["X", "Y", "Z"], from: 0, to: 860)
        turns += [Turn("X", 871, 880, Scenario.text(9)), Turn("Y", 882, 892, Scenario.text(10, seed: 2)), Turn("Z", 895, 895 + z, String(repeating: "嗯", count: Int((z / 0.3).rounded())))]
        turns += Scenario.rotation(["Y", "Z", "X"], from: 905, to: 1770)
        return Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": "spk:0", "Y": "spk:1", "Z": "spk:2"]),
                                                Window(870, 1770, labelMap: ["X": "spk:1", "Y": "spk:0", "Z": "spk:2"])])
    }

    func test_C19_evidenceThresholdS8() {
        let r8 = s8(z: 0.9).stitch()
        let z8 = r8.chunkReports[1].localToGlobal["spk:2"]!
        XCTAssertNotEqual(z8, "G2")
        XCTAssertTrue(r8.speakers.first { $0.id == z8 }!.needsReview)
        let r8b = s8(z: 1.2).stitch()
        XCTAssertEqual(r8b.chunkReports[1].localToGlobal["spk:2"], "G2")
    }

    func test_C22_missingSpeakerVsLabelS9() {
        let turns = [Turn("X", 0, 860, Scenario.text(860)), Turn("X", 870, 900, Scenario.text(30)), Turn("X", 905, 1770, Scenario.text(865))]
        let sc = Scenario(turns: turns, windows: [Window(0, 900, labelMap: ["X": nil]), Window(870, 1770, labelMap: ["X": "spk:0"])])
        let r = sc.stitch()
        XCTAssertEqual(r.chunkReports[0].localToGlobal, [SpeakerLabel.none: "G0"])
        XCTAssertEqual(r.chunkReports[1].localToGlobal, ["spk:0": "G0"])
        XCTAssertEqual(r.speakers.map(\.resolvedDisplayName), ["講者 1"])
    }

    func test_C23_assignmentPropertyTest() {
        var rng = SeededGenerator(seed: 7)
        for _ in 0..<200 {
            let r = Int.random(in: 1...8, using: &rng), c = Int.random(in: 1...8, using: &rng)
            let m = (0..<r).map { _ in (0..<c).map { _ in Double(Int.random(in: 0...1000, using: &rng)) / 10 } }
            let a = SpeakerAssignment.bruteForce(m), b = SpeakerAssignment.hungarian(m)
            XCTAssertEqual(SpeakerAssignment.score(m, a), SpeakerAssignment.score(m, b), accuracy: 1e-9)
            let cols = b.compactMap { $0 }
            XCTAssertEqual(Set(cols).count, cols.count)
        }
    }

    func test_C24_manySpeakersAllowed() {
        var turns = Scenario.rotation(["P", "A", "B", "C"], from: 0, to: 860)
        turns += [Turn("P", 870, 900, Scenario.text(30))]
        turns += Scenario.rotation(["D", "E", "F"], from: 905, to: 1735)
        turns += [Turn("P", 1740, 1770, Scenario.text(30))]
        turns += Scenario.rotation(["G", "H"], from: 1772, to: 1800, len: 14)
        let sc = Scenario(turns: turns, windows: [
            Window(0, 900, labelMap: ["P": "spk:0", "A": "spk:1", "B": "spk:2", "C": "spk:3"]),
            Window(870, 1770, labelMap: ["P": "spk:0", "D": "spk:1", "E": "spk:2", "F": "spk:3"]),
            Window(1740, 1800, labelMap: ["P": "spk:0", "G": "spk:1", "H": "spk:2"])])
        let r = sc.stitch()
        XCTAssertEqual(r.speakers.count, 9)
        let doc = TranscriptAssembler().makeDocument(stitch: r, durationSeconds: 1800, converter: PassthroughConverter(), sttModelID: "m")
        XCTAssertTrue(doc.warnings.contains(.speakerCountHigh(count: 9)))
    }

    func test_C25_deterministicAndOrderIndependent() {
        let sc = Self.s3()
        let a = OverlapSpeakerAlignmentEngine().stitch(chunks: sc.parsed(), plans: sc.plans, config: AlignmentConfig())
        let b = OverlapSpeakerAlignmentEngine().stitch(chunks: sc.parsed().reversed(), plans: sc.plans.reversed(), config: AlignmentConfig())
        XCTAssertEqual(a.words, b.words); XCTAssertEqual(a.speakers, b.speakers); XCTAssertEqual(a.chunkReports, b.chunkReports)
    }

    func test_C26_outputInvariants() {
        for sc in [Self.s1(), Self.s1(swapped: false), Self.s3()] {
            let r = sc.stitch()
            XCTAssertTrue(r.words.allSatisfy { $0.globalSpeakerID != nil })
            let starts = r.words.compactMap(\.startSeconds)
            XCTAssertEqual(starts, starts.sorted())
            XCTAssertEqual(Set(r.speakers.map(\.id)).count, r.speakers.count)
        }
    }

    func test_C27_seamDeduplicationS11() {
        let sentence = "我們先看第二個議題"
        func turns(shift: Double) -> [Turn] {
            var t = Scenario.rotation(["X", "Y", "Z"], from: 0, to: 860)
            t += [Turn("Y", 871, 882, "子丑寅卯辰巳午未申酉戌亥甲乙丙丁戊己庚辛壬癸"), Turn("X", 884.00 + shift, 886.70 + shift, sentence), Turn("Z", 893, 899, Scenario.text(6, seed: 3))]
            t += Scenario.rotation(["Y", "Z", "X"], from: 905, to: 1770)
            return t
        }
        let labels: [String: String?] = ["X": "spk:1", "Y": "spk:0", "Z": "spk:2"]
        let a = SyntheticMeetingBuilder(turns: turns(shift: 0)).response(window: Window(0, 900, labelMap: labels))
        let b = SyntheticMeetingBuilder(turns: turns(shift: 0.03)).response(window: Window(870, 1770, labelMap: labels))
        let p = TranscriptParser()
        let chunks = [try! p.parse(a, chunkOffset: 0, chunkIndex: 0), try! p.parse(b, chunkOffset: 870, chunkIndex: 1)]
        let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 900, isWholeFile: false), ChunkPlan(index: 1, startSeconds: 870, endSeconds: 1770, isWholeFile: false)]
        let r = OverlapSpeakerAlignmentEngine().stitch(chunks: chunks, plans: plans, config: AlignmentConfig())
        let text = r.words.map(\.text).joined()
        XCTAssertEqual(text.components(separatedBy: sentence).count - 1, 1)
        let starts = r.words.compactMap(\.startSeconds)
        XCTAssertEqual(starts, starts.sorted())
        // 無缺字：重疊區兩側的 Y、Z 內容各出現一次
        XCTAssertEqual(text.components(separatedBy: "子丑寅卯辰巳午未申酉戌亥甲乙丙丁戊己庚辛壬癸").count - 1, 1)
    }

    func test_C28_seamSelection() {
        let cfg = AlignmentConfig()
        func w(_ t: String, _ s: Double, _ e: Double, _ g: String = "G0") -> WordTiming { WordTiming(text: t, startSeconds: s, endSeconds: e, globalSpeakerID: g) }
        // (1) 中點 885 附近有 0.5 s 停頓 → 選停頓中點
        var a = stride(from: 870.0, to: 883.0, by: 0.25).map { w("字", $0, $0 + 0.25) } + stride(from: 883.5, to: 900.0, by: 0.25).map { w("字", $0, $0 + 0.25) }
        XCTAssertEqual(OverlapSpeakerAlignmentEngine.findSeam(a: a, b: a, rStart: 870, rEnd: 900, config: cfg), 883.25, accuracy: 1e-9)
        // (2) 沒有停頓 → 中點前最後一個 A token 的結尾
        a = stride(from: 870.0, to: 900.0, by: 0.25).map { w("字", $0, $0 + 0.25) }
        XCTAssertEqual(OverlapSpeakerAlignmentEngine.findSeam(a: a, b: a, rStart: 870, rEnd: 900, config: cfg), 885.0, accuracy: 1e-9)
        // (3) 多個停頓：優先講者轉換處（即使較短）
        a = stride(from: 870.0, to: 882.0, by: 0.25).map { w("字", $0, $0 + 0.25) }
            + stride(from: 882.8, to: 886.0, by: 0.25).map { w("字", $0, $0 + 0.25) }
            + stride(from: 886.4, to: 900.0, by: 0.25).map { w("字", $0, $0 + 0.25, "G1") }
        XCTAssertEqual(OverlapSpeakerAlignmentEngine.findSeam(a: a, b: a, rStart: 870, rEnd: 900, config: cfg), 886.225, accuracy: 1e-6)
    }

    func test_C29_overlapTextConsistency() {
        func run(differentB: Bool) -> StitchResult {
            var base = Scenario.rotation(["X", "Y"], from: 0, to: 860)
            let tail = Scenario.rotation(["Y", "X"], from: 905, to: 1770)
            let aTurns = base + [Turn("X", 871, 880, "甲乙丙丁戊己庚辛壬癸甲乙丙丁戊己庚辛壬癸甲乙丙丁戊己"), Turn("Y", 882, 895, "子丑寅卯辰巳午未申酉戌亥子丑寅卯辰巳午未申酉戌亥子丑寅卯辰巳午未申酉戌亥子丑寅卯辰巳午未")] + tail
            base += [Turn("X", 871, 880, differentB ? String(repeating: "嗎", count: 27) : "甲乙丙丁戊己庚辛壬癸甲乙丙丁戊己庚辛壬癸甲乙丙丁戊己"),
                     Turn("Y", 882, 895, differentB ? String(repeating: "呢", count: 46) : "子丑寅卯辰巳午未申酉戌亥子丑寅卯辰巳午未申酉戌亥子丑寅卯辰巳午未申酉戌亥子丑寅卯辰巳午未")]
            let bTurns = base + tail
            let labels: [String: String?] = ["X": "spk:0", "Y": "spk:1"]
            let p = TranscriptParser()
            let chunks = [try! p.parse(SyntheticMeetingBuilder(turns: aTurns).response(window: Window(0, 900, labelMap: labels)), chunkOffset: 0, chunkIndex: 0),
                          try! p.parse(SyntheticMeetingBuilder(turns: bTurns).response(window: Window(870, 1770, labelMap: labels)), chunkOffset: 870, chunkIndex: 1)]
            let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 900, isWholeFile: false), ChunkPlan(index: 1, startSeconds: 870, endSeconds: 1770, isWholeFile: false)]
            return OverlapSpeakerAlignmentEngine().stitch(chunks: chunks, plans: plans, config: AlignmentConfig())
        }
        XCTAssertFalse(run(differentB: false).warnings.contains(.overlapTextMismatch(chunkIndex: 1)))
        XCTAssertTrue(run(differentB: true).warnings.contains(.overlapTextMismatch(chunkIndex: 1)))
    }

    func test_C30_removabilityScriptPresent() throws {
        let pkg = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try String(contentsOf: pkg.appendingPathComponent("Package.swift"), encoding: .utf8)
        let lines = manifest.components(separatedBy: "\n").filter { $0.contains("\"ChunkingAndStitching") }
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines.allSatisfy { $0.contains("REMOVABLE:ChunkingAndStitching") })
        let script = pkg.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/verify_removability.sh")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: script.path))
    }

    func test_C31_lowOverlapWarning() {
        XCTAssertTrue(ChunkingValidator.validate(ChunkingConfig(chunkOverlapSeconds: 19), allowLongChunks: false).1.contains(.warnLowOverlap))
        XCTAssertFalse(ChunkingValidator.validate(ChunkingConfig(chunkOverlapSeconds: 20), allowLongChunks: false).1.contains(.warnLowOverlap))
        var s = AppSettings(); s.chunking.chunkOverlapSeconds = 19
        XCTAssertTrue(s.validated().1.contains(.warnLowOverlap))
    }
}

/// 用真的 FixedWindow 計畫、但匯出只寫假檔（不需要真實音訊）
struct PlanOnlySegmentation: AudioSegmentationStrategy {
    let inner = FixedWindowSegmentationStrategy()
    func plan(totalDurationSeconds: Double, config: ChunkingConfig) -> [ChunkPlan] { inner.plan(totalDurationSeconds: totalDurationSeconds, config: config) }
    func export(_ plan: ChunkPlan, from source: AudioAsset, sourceURL: URL, to directory: URL) async throws -> AudioChunkFile {
        if plan.isWholeFile { return AudioChunkFile(plan: plan, fileURL: sourceURL, uploadFormat: .m4a) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let u = directory.appendingPathComponent(String(format: "chunk-%03d.m4a", plan.index))
        try Data(repeating: 1, count: 100).write(to: u)
        return AudioChunkFile(plan: plan, fileURL: u, uploadFormat: .m4a)
    }
}

final class ChunkedPipelineIntegrationTests: XCTestCase {
    func test_I02_multiChunkPipeline() async throws {
        var turns = Scenario.rotation(["X", "Y", "Z"], from: 0, to: 860)
        turns += [Turn("X", 870.0, 885.0, Scenario.text(15)), Turn("Y", 886.0, 890.3, Scenario.text(4.3, seed: 3)), Turn("Z", 893.0, 900.0, Scenario.text(7, seed: 5))]
        turns += Scenario.rotation(["Y", "Z", "X"], from: 905, to: 1735)
        turns += [Turn("X", 1741, 1746, Scenario.text(5)), Turn("Y", 1748, 1753, Scenario.text(5, seed: 1)), Turn("Z", 1756, 1761, Scenario.text(5, seed: 2))]
        turns += Scenario.rotation(["Z", "X", "Y"], from: 1770, to: 1800, len: 10)
        let b = SyntheticMeetingBuilder(turns: turns)
        let server = GeminiMockServer()
        server.enqueueTranscription(b.response(window: Window(0, 900, labelMap: ["X": "spk:1", "Y": "spk:0", "Z": "spk:2"])))
        server.enqueueTranscription(b.response(window: Window(870, 1770, labelMap: ["X": "spk:0", "Y": "spk:1", "Z": "spk:2"])))
        server.enqueueTranscription(b.response(window: Window(1740, 1800, labelMap: ["X": "spk:2", "Y": "spk:0", "Z": "spk:1"])))
        server.enqueueSummary(json: #"{"title":"t","overview":"o","keyPoints":[],"decisions":[],"actionItems":[],"openQuestions":[]}"#)
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let record = try await makeTestMeeting(store: store, duration: 1800)
        let key = StaticKeyProvider(SecretString("k"))
        let client = GeminiTranscribeClient(transport: server.transport, keyProvider: key, retryPolicy: .noJitter, sleeper: RecordingSleeper())
        let orch = TranscriptionOrchestrator(segmentation: PlanOnlySegmentation(), alignment: OverlapSpeakerAlignmentEngine(), transcription: client,
                                             parser: TranscriptParser(), converter: PassthroughConverter(), store: store)
        let summarizer = MeetingSummaryClientStub()
        let pipeline = MeetingPipeline(store: store, orchestrator: orch, summarizer: summarizer, keyProvider: key)
        var settings = AppSettings(); settings.hasAcknowledgedPrivacyNotice = true; settings.enableOpenCCS2TWP = false
        let bundle = try await pipeline.process(meetingID: record.id, settings: settings)
        XCTAssertEqual(server.transcriptionCalls, 3)
        let displayNames = server.requests(matching: "/upload/v1beta/files").map { r -> String in
            ((try! JSONSerialization.jsonObject(with: r.body!) as! [String: Any])["file"] as! [String: Any])["display_name"] as! String }
        XCTAssertEqual(displayNames, ["chunk-000", "chunk-001", "chunk-002"])
        let t = bundle.transcript!
        XCTAssertEqual(t.chunkReports.count, 3)
        XCTAssertEqual(t.speakers.count, 3)
        XCTAssertTrue(t.speakers.allSatisfy { !$0.needsReview })
        XCTAssertEqual(bundle.record.processing.chunkPlans.reduce(0) { $0 + $1.durationSeconds }, 900 + 900 + 60)
        XCTAssertEqual(bundle.record.status, .completed)
    }
}

struct MeetingSummaryClientStub: MeetingSummarizing {
    func summarize(_ request: SummaryRequest) async throws -> MeetingSummary {
        MeetingSummary(title: "t", overview: "o", modelID: request.modelID, templateID: request.templateID, generatedAt: Date(timeIntervalSince1970: 0))
    }
}

/// 固定 seed 的亂數（SplitMix64）
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
