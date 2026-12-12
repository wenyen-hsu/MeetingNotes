import Foundation
import MeetingCore

public enum TranscriptParseError: Error, Equatable, Sendable {
    case invalidJSON
    case incomplete(String?)
    case noTextContent
}

/// 6.6.1：`^\d+(\.\d+)?s$` 全字串比對後 Double(prefix)
public enum DurationStringParser {
    public static func parse(_ value: Any?) -> Double? {
        switch value {
        case let s as String: return parse(string: s)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d >= 0 && d.isFinite ? d : nil
        default: return nil
        }
    }

    public static func parse(string s: String) -> Double? {
        guard s.hasSuffix("s") else { return nil }
        let body = s.dropLast()
        guard !body.isEmpty else { return nil }
        var sawDot = false
        var digitsBefore = 0, digitsAfter = 0
        for ch in body {
            if ch == "." {
                if sawDot { return nil }
                sawDot = true
            } else if ch.isASCII && ch.isNumber {
                if sawDot { digitsAfter += 1 } else { digitsBefore += 1 }
            } else { return nil }
        }
        guard digitsBefore > 0, !sawDot || digitsAfter > 0 else { return nil }
        return Double(body)
    }
}

/// 6.6.2：以 UTF-8「位元組」位移切片
public struct UTF8Slicer {
    public let bytes: [UInt8]
    public init(text: String) { bytes = Array(text.utf8) }

    public func slice(_ start: Int, _ end: Int) -> String? {
        guard start >= 0, start <= end, end <= bytes.count else { return nil }
        return String(bytes: bytes[start..<end], encoding: .utf8)
    }

    /// 兩 token 間的位元組；只有全為空白時才回傳
    public func separator(from prevEnd: Int, to start: Int) -> String {
        guard prevEnd < start, let s = slice(prevEnd, start), !s.isEmpty,
              s.unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) else { return "" }
        return s
    }
}

/// 6.6.3
public enum SpeakerLabelParser {
    public static func isWellFormed(_ label: String) -> Bool { SpeakerLabel.number(label) != nil }
}

public struct TranscriptParser: TranscriptResponseParsing {
    public init() {}

    public func parse(_ data: Data, chunkOffset: Double, chunkIndex: Int) throws -> ParsedChunkTranscript {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw TranscriptParseError.invalidJSON }
        let status = root["status"] as? String
        guard status == "completed" else { throw TranscriptParseError.incomplete(status) }
        let usage = Self.parseUsage(root["usage"])
        let steps = root["steps"] as? [[String: Any]] ?? []
        guard let step = steps.first(where: { $0["type"] as? String == "model_output" }),
              let content = (step["content"] as? [[String: Any]])?.first(where: { $0["type"] as? String == "text" })
        else { throw TranscriptParseError.noTextContent }

        let text = content["text"] as? String ?? ""
        var warnings: [TranscriptWarning] = []
        guard let annotationsRaw = content["annotations"] as? [Any] else {
            if text.isEmpty {
                return ParsedChunkTranscript(chunkIndex: chunkIndex, chunkOffset: chunkOffset, text: text, words: [], warnings: [.emptyTranscript], usage: usage)
            }
            let w = WordTiming(text: text, startSeconds: nil, endSeconds: nil, chunkIndex: chunkIndex)
            return ParsedChunkTranscript(chunkIndex: chunkIndex, chunkOffset: chunkOffset, text: text, words: [w], warnings: [], usage: usage)
        }
        if text.isEmpty && annotationsRaw.isEmpty {
            return ParsedChunkTranscript(chunkIndex: chunkIndex, chunkOffset: chunkOffset, text: text, words: [], warnings: [.emptyTranscript], usage: usage)
        }

        // 逐筆容錯；只處理 word_info
        var annotations: [(offset: Int, ann: [String: Any])] = []
        for (i, a) in annotationsRaw.enumerated() {
            guard let dict = a as? [String: Any] else { warnings.append(.ignoredAnnotationType); continue }
            if let t = dict["type"] as? String, t != "word_info" { warnings.append(.ignoredAnnotationType); continue }
            annotations.append((i, dict))
        }
        // 依 start_index 穩定排序；缺者保持相對順序放在後面
        annotations.sort { l, r in
            let ls = Self.int(l.ann["start_index"]), rs = Self.int(r.ann["start_index"])
            switch (ls, rs) {
            case let (a?, b?): return a != b ? a < b : l.offset < r.offset
            case (_?, nil): return true
            case (nil, _?): return false
            default: return l.offset < r.offset
            }
        }

        let slicer = UTF8Slicer(text: text)
        var words: [WordTiming] = []
        var prevEnd: Int? = nil
        var anySpeaker = false, anyMissing = false
        for (_, a) in annotations {
            let annText = a["text"] as? String
            let s = Self.int(a["start_index"]), e = Self.int(a["end_index"])
            var tokenText: String
            var validOffsets = false
            if let s, let e, let sliced = slicer.slice(s, e) {
                validOffsets = true
                if let annText, annText != sliced {
                    warnings.append(.indexTextMismatch); tokenText = annText
                } else { tokenText = sliced }
            } else {
                guard let annText else { warnings.append(.invalidByteOffset); continue }
                warnings.append(.invalidByteOffset); tokenText = annText
            }
            var sep = ""
            if validOffsets, let s, let pe = prevEnd { sep = slicer.separator(from: pe, to: s) }
            if validOffsets { prevEnd = e } else { prevEnd = nil }

            var start: Double? = nil, end: Double? = nil
            let hasTimingKeys = a.keys.contains("start_offset") || a.keys.contains("end_offset")
            if hasTimingKeys {
                start = DurationStringParser.parse(a["start_offset"])
                end = DurationStringParser.parse(a["end_offset"])
                if start == nil || end == nil { warnings.append(.malformedTimestamp); start = nil; end = nil }
                if let st = start, let en = end, en < st { end = st; warnings.append(.nonMonotonicTimestamp) }
            }
            let speaker = a["speaker"] as? String
            if speaker != nil { anySpeaker = true } else { anyMissing = true }
            if let speaker, !SpeakerLabelParser.isWellFormed(speaker) { warnings.append(.unexpectedSpeakerFormat) }
            words.append(WordTiming(text: tokenText,
                                    startSeconds: start.map { $0 + chunkOffset },
                                    endSeconds: end.map { $0 + chunkOffset },
                                    localSpeaker: speaker, languageCode: a["language_code"] as? String,
                                    leadingSeparator: sep, chunkIndex: chunkIndex))
        }
        if anySpeaker && anyMissing {
            warnings.append(.partialSpeakerMissing)
            for i in words.indices where words[i].localSpeaker == nil { words[i].localSpeaker = SpeakerLabel.none }
        }
        if words.isEmpty { warnings.append(.emptyTranscript) }
        return ParsedChunkTranscript(chunkIndex: chunkIndex, chunkOffset: chunkOffset, text: text, words: words, warnings: warnings, usage: usage)
    }

    static func int(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.intValue
    }

    public static func parseUsage(_ v: Any?) -> UsageSummary? {
        guard let u = v as? [String: Any] else { return nil }
        let modalities = u["input_tokens_by_modality"] as? [[String: Any]] ?? []
        let audio = modalities.first { $0["modality"] as? String == "audio" }.flatMap { int($0["tokens"]) } ?? 0
        return UsageSummary(audioInputTokens: audio,
                            totalInputTokens: int(u["total_input_tokens"]) ?? 0,
                            totalOutputTokens: int(u["total_output_tokens"]) ?? 0,
                            totalTokens: int(u["total_tokens"]) ?? 0)
    }
}
