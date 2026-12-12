import XCTest
import MeetingCore
import TranscriptParsing
import ChineseConversion
import Orchestration
import Persistence
import MeetingKitTestSupport

final class TranscriptAssemblerTests: XCTestCase {
    let a = TranscriptAssembler()
    let pass = PassthroughConverter()
    func w(_ t: String, _ s: Double, _ e: Double, _ g: String = "G0", sep: String = "") -> WordTiming {
        WordTiming(text: t, startSeconds: s, endSeconds: e, globalSpeakerID: g, leadingSeparator: sep)
    }

    func test_T01_speakerChangeSplits() {
        let segs = a.assembleSegments(words: [w("甲", 0, 1), w("乙", 1, 2, "G1"), w("丙", 2, 3, "G1")], speakers: [], converter: pass)
        XCTAssertEqual(segs.map(\.speakerID), ["G0", "G1"])
    }

    func test_T02_gapThreshold() {
        XCTAssertEqual(a.assembleSegments(words: [w("甲", 0, 1), w("乙", 2.4, 3)], speakers: [], converter: pass).count, 1)
        XCTAssertEqual(a.assembleSegments(words: [w("甲", 0, 1), w("乙", 2.6, 3)], speakers: [], converter: pass).count, 2)
    }

    func test_T03_softSplitAtSentenceEnd() {
        let long = (0..<21).map { w($0 == 20 ? "好。" : "字", Double($0), Double($0) + 1) } + [w("下", 21, 22)]
        XCTAssertEqual(a.assembleSegments(words: long, speakers: [], converter: pass).count, 2)
        let short = (0..<10).map { w($0 == 9 ? "好。" : "字", Double($0), Double($0) + 1) } + [w("下", 10, 11)]
        XCTAssertEqual(a.assembleSegments(words: short, speakers: [], converter: pass).count, 1)
    }

    func test_T04_hardSplitAt60s() {
        let words = (0..<65).map { w("字", Double($0), Double($0) + 1) }
        let segs = a.assembleSegments(words: words, speakers: [], converter: pass)
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].endSeconds - segs[0].startSeconds, 60, accuracy: 1e-9)
    }

    func test_T05_rawTextKeepsSeparators() throws {
        let p = TranscriptParser()
        for (name, expected) in [("FX-1", "以架？ 当我"), ("FX-3", "网路上，放个google drive")] {
            let data = name == "FX-1" ? Fixtures.data("FX-1_multispeaker.json") : Fixtures.envelope(fragment: "FX-3_mixedEnglish.json")
            var words = try p.parse(data, chunkOffset: 0, chunkIndex: 0).words
            for i in words.indices { words[i].globalSpeakerID = "G0" }
            words[0].leadingSeparator = " "
            let segs = a.assembleSegments(words: words, speakers: [], converter: pass)
            XCTAssertEqual(segs.count, 1)
            XCTAssertEqual(segs[0].rawText, expected)
        }
    }

    func doc() -> TranscriptDocument {
        let words = [w("甲", 0, 1), w("乙", 3, 4, "G3")]
        let speakers = [SpeakerProfile(id: "G0"), SpeakerProfile(id: "G3", colorIndex: 3, needsReview: true, reviewReasons: [.noOverlapEvidence])]
        return a.makeDocument(stitch: StitchResult(words: words, speakers: speakers, chunkReports: [], warnings: []), durationSeconds: 4, converter: pass, sttModelID: "m")
    }

    func test_T06_manualMergeAndUndo() {
        var d = doc()
        let raw = d.words
        d.merge(speaker: "G3", into: "G0")
        XCTAssertEqual(d.speakers.first { $0.id == "G3" }?.mergedInto, "G0")
        XCTAssertEqual(d.displayName(forSpeaker: d.segments[1].speakerID), "講者 1")
        XCTAssertEqual(d.segments[1].speakerID, "G3")
        d.unmerge(speaker: "G3")
        XCTAssertEqual(d.displayName(forSpeaker: "G3"), "講者 4")
        XCTAssertEqual(d.words, raw)
    }

    func test_T07_renameAppliesEverywhere() {
        var d = doc()
        d.rename(speaker: "G0", to: "王經理")
        XCTAssertEqual(d.displayName(forSpeaker: "G0"), "王經理")
        d.merge(speaker: "G3", into: "G0")
        XCTAssertEqual(d.displayName(forSpeaker: "G3"), "王經理")
        XCTAssertEqual(d.speakers.compactMap(\.displayName), ["王經理"])
    }

    func test_T08_reassembleWithoutAPI() async throws {
        let store = FileMeetingStore(root: Fixtures.tempDirectory())
        let record = try await makeTestMeeting(store: store, duration: 10)
        try await store.saveRawResponse(Fixtures.data("FX-1_multispeaker.json"), meetingID: record.id, chunkIndex: 0)
        let server = GeminiMockServer()
        func orch(_ c: any TraditionalChineseConverting) -> TranscriptionOrchestrator {
            TranscriptionOrchestrator(segmentation: PassthroughSegmentationStrategy(), alignment: SingleChunkAlignmentEngine(),
                                      transcription: NeverTranscribe(), parser: TranscriptParser(), converter: c, store: store)
        }
        let plans = [ChunkPlan(index: 0, startSeconds: 0, endSeconds: 10, isWholeFile: true)]
        let d1 = try await orch(OpenCCConverter.shared!).reassemble(meetingID: record.id, plans: plans, durationSeconds: 10, alignmentConfig: AlignmentConfig(), sttModelID: "m")
        let d2 = try await orch(OpenCCConverter.shared!).reassemble(meetingID: record.id, plans: plans, durationSeconds: 10, alignmentConfig: AlignmentConfig(), sttModelID: "m")
        let d3 = try await orch(PassthroughConverter()).reassemble(meetingID: record.id, plans: plans, durationSeconds: 10, alignmentConfig: AlignmentConfig(), sttModelID: "m")
        XCTAssertEqual(d1.segments.map(\.text), d2.segments.map(\.text))
        XCTAssertEqual(d1.segments.map(\.rawText), d3.segments.map(\.rawText))
        XCTAssertEqual(d1.segments[1].text, "當我"); XCTAssertEqual(d3.segments[1].text, "当我")
        XCTAssertEqual(d3.conversion, "passthrough")
        XCTAssertEqual(server.transport.callCount, 0)
    }

    func test_T09_needsReviewPropagation() {
        var d = doc()
        XCTAssertTrue(d.segments[1].needsReview); XCTAssertFalse(d.segments[0].needsReview)
        d.merge(speaker: "G3", into: "G0")
        XCTAssertFalse(d.segments[1].needsReview)
    }
}

struct NeverTranscribe: TranscriptionService {
    func transcribe(_ input: AudioChunkInput, options: TranscriptionOptions) async throws -> RawTranscriptionResponse { fatalError("API must not be called") }
    func testConnection(modelID: String) async -> ConnectionTestResult { .ok }
}
