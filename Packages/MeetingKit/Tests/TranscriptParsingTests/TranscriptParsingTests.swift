import XCTest
import MeetingCore
@testable import TranscriptParsing
import MeetingKitTestSupport

final class TranscriptParserTests: XCTestCase {
    let parser = TranscriptParser()

    func parse(_ d: Data, offset: Double = 0) throws -> ParsedChunkTranscript { try parser.parse(d, chunkOffset: offset, chunkIndex: 0) }
    func ann(_ s: Int, _ e: Int, _ t: String, _ so: Any? = "0s", _ eo: Any? = "1s", speaker: String? = "spk:0", type: String = "word_info") -> [String: Any] {
        var a: [String: Any] = ["start_index": s, "end_index": e, "text": t, "type": type]
        if let so { a["start_offset"] = so }
        if let eo { a["end_offset"] = eo }
        if let speaker { a["speaker"] = speaker }
        return a
    }

    func test_P01_multispeakerFX1() throws {
        let r = try parse(Fixtures.data("FX-1_multispeaker.json"))
        XCTAssertEqual(r.words.count, 4)
        XCTAssertEqual(r.words.map(\.localSpeaker), ["spk:0", "spk:0", "spk:1", "spk:1"])
        XCTAssertEqual(r.words[2].leadingSeparator, " ")
        let times: [(Double, Double)] = [(6.24, 6.48), (6.48, 8.16), (8.16, 8.20), (8.20, 8.56)]
        for (w, t) in zip(r.words, times) {
            XCTAssertEqual(w.startSeconds!, t.0, accuracy: 1e-9); XCTAssertEqual(w.endSeconds!, t.1, accuracy: 1e-9)
        }
        XCTAssertEqual(Set(r.words.compactMap(\.localSpeaker)), ["spk:0", "spk:1"])
        let stitched = SingleChunkAlignmentEngine().stitch(chunks: [r], plans: [], config: AlignmentConfig())
        XCTAssertEqual(stitched.speakers.map(\.resolvedDisplayName), ["講者 1", "講者 2"])
    }

    func test_P02_eightSpeakers() throws {
        let turns = (0..<8).map { SyntheticMeetingBuilder.Turn("T\($0)", Double($0), Double($0) + 0.5, "字") }
        var map: [String: String?] = [:]
        for i in 0..<8 { map["T\(i)"] = "spk:\(i)" }
        let r = try parse(SyntheticMeetingBuilder(turns: turns).response(window: .init(0, 10, labelMap: map)))
        XCTAssertEqual(r.words.compactMap(\.localSpeaker), (0..<8).map { "spk:\($0)" })
        let stitched = SingleChunkAlignmentEngine().stitch(chunks: [r], plans: [], config: AlignmentConfig())
        XCTAssertEqual(stitched.speakers.map(\.resolvedDisplayName), (1...8).map { "講者 \($0)" })
    }

    func test_P03_wholeSecondDuration() throws {
        let r = try parse(Fixtures.envelope(fragment: "FX-2_wholeSecond.json"))
        XCTAssertEqual(r.words[0].endSeconds, 9.0)
        XCTAssertEqual(r.words[1].startSeconds, 9.0)
        XCTAssertEqual(r.words[1].endSeconds!, 9.12, accuracy: 1e-9)
    }

    func test_P04_durationTable() {
        let cases: [(String, Double)] = [("12s", 12), ("0.45s", 0.45), ("12.345s", 12.345), ("0s", 0), ("1.853s", 1.853), ("12.345678901s", 12.345678901)]
        for (s, v) in cases { XCTAssertEqual(DurationStringParser.parse(s)!, v, accuracy: 1e-9, s) }
        XCTAssertEqual(DurationStringParser.parse(NSNumber(value: 12.5)), 12.5)
    }

    func test_P05_malformedDurations() throws {
        let bad: [Any?] = ["", "12", "1m", "abc", "-1s", NSNull(), nil]
        var text = "", anns: [[String: Any]] = []
        for (i, b) in bad.enumerated() {
            let s = text.utf8.count; text += "字"
            var a = ann(s, text.utf8.count, "字", nil, "\(i + 1)s")
            if let b { a["start_offset"] = b }
            anns.append(a)
        }
        let r = try parse(Fixtures.envelope(content: ["text": text, "annotations": anns]))
        XCTAssertEqual(r.words.count, 7)
        XCTAssertTrue(r.words.allSatisfy { $0.startSeconds == nil && $0.endSeconds == nil && $0.text == "字" })
        XCTAssertEqual(r.warnings.filter { $0 == .malformedTimestamp }.count, 7)
    }

    func test_P06_mixedEnglishFX3() throws {
        let content = Fixtures.json("FX-3_mixedEnglish.json")
        let r = try parse(Fixtures.envelope(content: content))
        XCTAssertEqual(r.words.count, 7)
        let anns = content["annotations"] as! [[String: Any]]
        XCTAssertEqual(r.words.map(\.text), anns.map { $0["text"] as! String })
        XCTAssertEqual(r.words[5].text, "google")
        XCTAssertEqual(r.words[6].leadingSeparator, " ")
        XCTAssertEqual(r.words[2].text, "上，")
        XCTAssertFalse(r.warnings.contains(.indexTextMismatch))
    }

    func test_P07_utf8ByteOffsetsWithEmoji() throws {
        let text = "測試😀ok，"
        let anns = [ann(0, 3, "測"), ann(3, 6, "試"), ann(6, 10, "😀"), ann(10, 16, "ok，")]
        let r = try parse(Fixtures.envelope(content: ["text": text, "annotations": anns]))
        XCTAssertEqual(r.words.map(\.text), ["測", "試", "😀", "ok，"])
        XCTAssertFalse(r.warnings.contains(.indexTextMismatch))
        // 反例：用「字元位移」的錯誤實作會切錯
        let chars = Array(text)
        let wrong = String(chars[min(3, chars.count)..<min(6, chars.count)])
        XCTAssertNotEqual(wrong, "試")
    }

    func test_P08_singleSpeakerNoSpeakerFieldFX4() throws {
        let r = try parse(Fixtures.envelope(fragment: "FX-4_singleSpeakerNoSpeaker.json"))
        XCTAssertEqual(r.words.count, 8)
        XCTAssertTrue(r.words.allSatisfy { $0.localSpeaker == nil })
        XCTAssertEqual(r.words[1].endSeconds, 1.0)
        XCTAssertEqual(r.words[5].endSeconds!, 1.853, accuracy: 1e-9)
        let s = SingleChunkAlignmentEngine().stitch(chunks: [r], plans: [], config: AlignmentConfig())
        XCTAssertTrue(s.words.allSatisfy { $0.globalSpeakerID == "G0" })
        XCTAssertEqual(s.speakers.map(\.resolvedDisplayName), ["講者 1"])
    }

    func test_P09_noTimestampsFX5() throws {
        let r = try parse(Fixtures.envelope(fragment: "FX-5_noTimestamps.json"))
        XCTAssertEqual(r.words.count, 1)
        XCTAssertNil(r.words[0].startSeconds); XCTAssertNil(r.words[0].endSeconds); XCTAssertNil(r.words[0].localSpeaker)
        XCTAssertEqual(r.words[0].text, "什么爬虫啊， RAG啊。")
        XCTAssertFalse(r.warnings.contains(.malformedTimestamp))
    }

    func test_P10_emptyTranscriptIsNotError() throws {
        let a = Data(#"{"status":"completed","steps":[{"type":"model_output","content":[{"type":"text","text":"","annotations":[]}]}]}"#.utf8)
        let b = Data(#"{"status":"completed","steps":[{"type":"model_output","content":[{"type":"text","text":""}]}]}"#.utf8)
        for d in [a, b] {
            let r = try parse(d)
            XCTAssertEqual(r.words.count, 0)
            XCTAssertTrue(r.warnings.contains(.emptyTranscript))
        }
    }

    func test_P11_unknownKeysIgnored() throws {
        var root = Fixtures.json("FX-1_multispeaker.json")
        root["foo"] = 1
        var steps = root["steps"] as! [[String: Any]]
        var content = (steps[0]["content"] as! [[String: Any]])[0]
        var anns = content["annotations"] as! [[String: Any]]
        anns[0]["confidence"] = 0.9
        anns.append(["type": "other", "start_index": 0, "end_index": 3])
        content["annotations"] = anns
        steps[0]["content"] = [content]
        root["steps"] = steps
        let r = try parse(try JSONSerialization.data(withJSONObject: root))
        XCTAssertEqual(r.words.count, 4)
        XCTAssertTrue(r.warnings.contains(.ignoredAnnotationType))
    }

    func test_P12_invalidByteOffsetsFallback() throws {
        let text = "你好"
        let anns = [ann(10, 13, "甲"), ann(3, 0, "乙"), ann(1, 3, "丙")]
        let r = try parse(Fixtures.envelope(content: ["text": text, "annotations": anns]))
        XCTAssertEqual(Set(r.words.map(\.text)), ["甲", "乙", "丙"])
        XCTAssertEqual(r.warnings.filter { $0 == .invalidByteOffset }.count, 3)
        XCTAssertFalse(r.words.contains { $0.text.contains("\u{FFFD}") })
    }

    func test_P13_indexTextMismatchPrefersAnnotationText() throws {
        let r = try parse(Fixtures.envelope(content: ["text": "乙", "annotations": [ann(0, 3, "甲")]]))
        XCTAssertEqual(r.words[0].text, "甲")
        XCTAssertTrue(r.warnings.contains(.indexTextMismatch))
    }

    func test_P14_incompleteStatusThrows() {
        XCTAssertThrowsError(try parse(Fixtures.envelope(content: ["text": "", "annotations": []], status: "in_progress"))) {
            XCTAssertEqual($0 as? TranscriptParseError, .incomplete("in_progress"))
        }
        XCTAssertThrowsError(try parse(Fixtures.envelope(content: ["text": "", "annotations": []], status: nil))) {
            XCTAssertEqual($0 as? TranscriptParseError, .incomplete(nil))
        }
    }

    func test_P15_usageByModality() throws {
        let u1 = try parse(Fixtures.data("FX-1_multispeaker.json")).usage!
        XCTAssertEqual(u1, UsageSummary(audioInputTokens: 2625, totalInputTokens: 2626, totalOutputTokens: 373, totalTokens: 2999))
        let u8 = TranscriptParser.parseUsage(Fixtures.json("FX-8_usage.json"))!
        XCTAssertEqual(u8.audioInputTokens, 2626); XCTAssertEqual(u8.totalOutputTokens, 410); XCTAssertEqual(u8.totalTokens, 3037)
        var root = Fixtures.json("FX-1_multispeaker.json"); root.removeValue(forKey: "usage")
        XCTAssertNil(try parse(try JSONSerialization.data(withJSONObject: root)).usage)
    }

    func test_P16_partialSpeakerMissing() throws {
        let r = try parse(Fixtures.envelope(content: ["text": "甲乙丙", "annotations": [ann(0, 3, "甲"), ann(3, 6, "乙"), ann(6, 9, "丙", speaker: nil)]]))
        XCTAssertEqual(r.words[2].localSpeaker, SpeakerLabel.none)
        XCTAssertTrue(r.warnings.contains(.partialSpeakerMissing))
    }

    func test_P17_unsortedAnnotationsAreSorted() throws {
        var root = Fixtures.json("FX-1_multispeaker.json")
        var steps = root["steps"] as! [[String: Any]]
        var content = (steps[0]["content"] as! [[String: Any]])[0]
        content["annotations"] = Array((content["annotations"] as! [[String: Any]]).reversed())
        steps[0]["content"] = [content]; root["steps"] = steps
        let shuffled = try parse(try JSONSerialization.data(withJSONObject: root))
        XCTAssertEqual(shuffled.words, try parse(Fixtures.data("FX-1_multispeaker.json")).words)
    }

    func test_P18_nonMonotonicTimestampClamped() throws {
        let r = try parse(Fixtures.envelope(content: ["text": "甲", "annotations": [ann(0, 3, "甲", "5s", "4s")]]))
        XCTAssertEqual(r.words[0].startSeconds, 5.0); XCTAssertEqual(r.words[0].endSeconds, 5.0)
        XCTAssertTrue(r.warnings.contains(.nonMonotonicTimestamp))
    }

    func test_P19_chunkOffsetApplied() throws {
        let r = try parse(Fixtures.envelope(fragment: "FX-2_wholeSecond.json"), offset: 870)
        XCTAssertEqual(r.words[1].startSeconds!, 879.0, accuracy: 1e-9)
        XCTAssertEqual(r.words[1].endSeconds!, 879.12, accuracy: 1e-9)
    }

    func test_P20_unexpectedSpeakerFormat() throws {
        let r = try parse(Fixtures.envelope(content: ["text": "甲", "annotations": [ann(0, 3, "甲", speaker: "speaker_1")]]))
        XCTAssertEqual(r.words[0].localSpeaker, "speaker_1")
        XCTAssertTrue(r.warnings.contains(.unexpectedSpeakerFormat))
    }

    func test_P21_threeThousandAnnotations() throws {
        let turns = (0..<300).map { SyntheticMeetingBuilder.Turn($0 % 2 == 0 ? "X" : "Y", Double($0) * 3, Double($0) * 3 + 2.9, "我們今天討論這個議題") }
        let data = SyntheticMeetingBuilder(turns: turns).response(window: .init(0, 1000, labelMap: ["X": "spk:0", "Y": "spk:1"]))
        let start = Date()
        let r = try parse(data)
        XCTAssertEqual(r.words.count, 3000)
        if Date().timeIntervalSince(start) > 1 { print("warning: P-21 parse took > 1 s") }
    }

    func test_P22_firstModelOutputStep() throws {
        var root = Fixtures.json("FX-1_multispeaker.json")
        var steps = root["steps"] as! [[String: Any]]
        steps.insert(["type": "thought", "content": [["type": "text", "text": "x"]]], at: 0)
        root["steps"] = steps
        XCTAssertEqual(try parse(try JSONSerialization.data(withJSONObject: root)).words.count, 4)
        root["steps"] = [["type": "thought"]]
        XCTAssertThrowsError(try parse(try JSONSerialization.data(withJSONObject: root))) { XCTAssertEqual($0 as? TranscriptParseError, .noTextContent) }
    }
}
