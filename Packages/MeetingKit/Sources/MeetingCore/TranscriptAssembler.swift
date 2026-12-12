import Foundation

/// 6.6.5：由 token 組成段落（直通與切片兩條路徑共用）
public struct TranscriptAssembler: Sendable {
    public var maxGapSeconds: Double = 1.5
    public var softMaxSegmentSeconds: Double = 20
    public var hardMaxSegmentSeconds: Double = 60
    static let sentenceEnders: Set<Character> = ["。", "！", "？", ".", "!", "?"]

    public init() {}

    public func assembleSegments(words: [WordTiming], speakers: [SpeakerProfile], converter: any TraditionalChineseConverting) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var current: [Int] = []

        func flush() {
            guard let first = current.first else { return }
            var raw = ""
            for (k, i) in current.enumerated() {
                if k > 0 { raw += words[i].leadingSeparator }
                raw += words[i].text
            }
            let speakerID = words[first].globalSpeakerID ?? GlobalSpeakerID.make(0)
            let starts = current.compactMap { words[$0].startSeconds }
            let ends = current.compactMap { words[$0].endSeconds }
            let prevEnd = segments.last?.endSeconds ?? 0
            let start = starts.first ?? prevEnd
            let end = ends.last ?? starts.last ?? start
            let sp = speakers.first { $0.id == speakerID }
            let review = (sp?.mergedInto == nil) && (sp?.needsReview ?? false)
            segments.append(TranscriptSegment(speakerID: speakerID, startSeconds: start, endSeconds: max(end, start),
                                              rawText: raw, text: converter.convert(raw),
                                              wordRange: first..<(current.last! + 1), needsReview: review))
            current = []
        }

        for (i, w) in words.enumerated() {
            if let lastIdx = current.last {
                let prev = words[lastIdx]
                let segStart = current.compactMap { words[$0].startSeconds }.first
                var split = false
                if w.globalSpeakerID != prev.globalSpeakerID { split = true }
                if !split, let s = w.startSeconds, let pe = prev.endSeconds, s - pe > maxGapSeconds { split = true }
                if !split, let ss = segStart, let pe = prev.endSeconds ?? prev.startSeconds {
                    let length = pe - ss
                    if length >= hardMaxSegmentSeconds { split = true }
                    else if length >= softMaxSegmentSeconds, let last = prev.text.last, Self.sentenceEnders.contains(last) { split = true }
                }
                if split { flush() }
            }
            current.append(i)
        }
        flush()
        return segments
    }

    /// 由 stitch 結果建出完整 TranscriptDocument
    public func makeDocument(stitch: StitchResult, durationSeconds: Double, converter: any TraditionalChineseConverting,
                             sttModelID: String, parseWarnings: [TranscriptWarning] = [], generatedAt: Date = Date()) -> TranscriptDocument {
        let segments = assembleSegments(words: stitch.words, speakers: stitch.speakers, converter: converter)
        var warnings = parseWarnings + stitch.warnings
        if converter.identifier == ConverterIdentifier.degraded { warnings.append(.conversionDegraded) }
        return TranscriptDocument(durationSeconds: durationSeconds, words: stitch.words, speakers: stitch.speakers,
                                  segments: segments, chunkReports: stitch.chunkReports, warnings: warnings,
                                  conversion: converter.identifier, sttModelID: sttModelID, generatedAt: generatedAt)
    }
}
