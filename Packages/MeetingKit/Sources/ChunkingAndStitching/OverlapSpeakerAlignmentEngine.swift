import Foundation
import MeetingCore

/// 4.5：以重疊區證據對齊相鄰 chunk 的講者，並在重疊區中點附近的停頓接縫、去重
public struct OverlapSpeakerAlignmentEngine: SpeakerAlignmentEngine {
    static let sentenceEnders: Set<Character> = ["。", "！", "？", ".", "!", "?"]

    public init() {}

    public func stitch(chunks unsorted: [ParsedChunkTranscript], plans: [ChunkPlan], config: AlignmentConfig) -> StitchResult {
        let chunks = unsorted.sorted { $0.chunkIndex < $1.chunkIndex }
        guard let first = chunks.first else { return StitchResult(words: [], speakers: [], chunkReports: [], warnings: []) }
        let planByIndex = Dictionary(plans.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        func plan(for c: ParsedChunkTranscript) -> ChunkPlan {
            planByIndex[c.chunkIndex] ?? ChunkPlan(index: c.chunkIndex, startSeconds: c.chunkOffset,
                                                    endSeconds: c.words.compactMap(\.endSeconds).max() ?? c.chunkOffset, isWholeFile: false)
        }

        var warnings: [TranscriptWarning] = []
        var nextID = 0
        var profiles: [String: SpeakerProfile] = [:]
        var allocationOrder: [String] = []
        func ensureProfile(_ id: String) {
            if profiles[id] == nil { profiles[id] = SpeakerProfile(id: id, colorIndex: GlobalSpeakerID.ordinal(of: id) ?? 0); allocationOrder.append(id) }
        }
        func newID() -> String {
            while profiles[GlobalSpeakerID.make(nextID)] != nil { nextID += 1 }
            let id = GlobalSpeakerID.make(nextID); nextID += 1
            ensureProfile(id)
            return id
        }

        // 第 0 段
        let map0 = LocalLabelMapper.initialMapping(labels: first.localSpeakerLabels, startingNext: &nextID)
        map0.values.sorted().forEach(ensureProfile)
        var prevMapped = Self.apply(map0, to: first.words)
        var output = prevMapped
        let p0 = plan(for: first)
        var reports = [ChunkReport(chunkIndex: first.chunkIndex, startSeconds: p0.startSeconds, endSeconds: p0.endSeconds, localToGlobal: map0)]

        for k in chunks.indices.dropFirst() {
            let a = chunks[k - 1], b = chunks[k]
            let pa = plan(for: a), pb = plan(for: b)
            let rStart = pb.startSeconds, rEnd = pa.endSeconds
            let bLabels = b.localSpeakerLabels
            let aGlobals = Self.orderedUnique(prevMapped.compactMap(\.globalSpeakerID))

            var map: [String: String] = [:]
            var evidence: [String: Double] = [:]
            var reasons: [ReviewReason] = []
            var coverage: Double = 0
            var newNoEvidence: [String] = []

            let aAct = Self.activity(prevMapped, key: { $0.globalSpeakerID }, rStart: rStart, rEnd: rEnd, config: config)
            let bAct = Self.activity(b.words, key: { $0.localSpeaker ?? SpeakerLabel.none }, rStart: rStart, rEnd: rEnd, config: config)
            let aVoiced = aAct.values.contains { $0.contains(true) }, bVoiced = bAct.values.contains { $0.contains(true) }

            if rEnd - rStart < 1.0 || !aVoiced || !bVoiced {
                warnings.append(.chunkBoundaryUnaligned(chunkIndex: b.chunkIndex))
                for l in bLabels {
                    let id = newID(); map[l] = id; newNoEvidence.append(id)
                    profiles[id]?.needsReview = true; profiles[id]?.reviewReasons.append(.noOverlapEvidence)
                }
                reasons = [.noOverlapEvidence]
            } else {
                var m = Array(repeating: Array(repeating: 0.0, count: aGlobals.count), count: bLabels.count)
                for (i, l) in bLabels.enumerated() {
                    guard let bf = bAct[l] else { continue }
                    for (j, g) in aGlobals.enumerated() {
                        guard let af = aAct[g] else { continue }
                        var n = 0
                        for f in 0..<min(af.count, bf.count) where af[f] && bf[f] { n += 1 }
                        m[i][j] = Double(n) * config.frameSeconds
                    }
                }
                let thresholded = m.map { $0.map { $0 >= config.minEvidenceSeconds ? $0 : 0 } }
                let assignment = SpeakerAssignment.assign(thresholded)
                let totalM = m.flatMap { $0 }.reduce(0, +)
                var adopted = 0.0
                for (i, l) in bLabels.enumerated() {
                    let rowTotal = m[i].reduce(0, +)
                    if rowTotal < config.minEvidenceSeconds {
                        let id = newID(); map[l] = id; newNoEvidence.append(id)
                        profiles[id]?.needsReview = true; profiles[id]?.reviewReasons.append(.noOverlapEvidence)
                        evidence[l] = rowTotal
                        if !reasons.contains(.noOverlapEvidence) { reasons.append(.noOverlapEvidence) }
                    } else if let j = assignment[i], m[i][j] >= config.minEvidenceSeconds {
                        let g = aGlobals[j]; map[l] = g; evidence[l] = m[i][j]; adopted += m[i][j]
                        if m[i][j] / rowTotal < config.minDominance {
                            profiles[g]?.needsReview = true
                            if profiles[g]?.reviewReasons.contains(.lowDominance) == false { profiles[g]?.reviewReasons.append(.lowDominance) }
                            if !reasons.contains(.lowDominance) { reasons.append(.lowDominance) }
                        }
                    } else {
                        let id = newID(); map[l] = id; evidence[l] = 0
                        profiles[id]?.needsReview = true; profiles[id]?.reviewReasons.append(.ambiguousMatch)
                        if !reasons.contains(.ambiguousMatch) { reasons.append(.ambiguousMatch) }
                    }
                }
                coverage = totalM > 0 ? adopted / totalM : 0
                if coverage < 0.8 { reasons.append(.lowCoverage) }
            }

            // 2.9 建議合併：恰 1 個無證據新 ID 且 A 側恰 1 位未被對到
            let unmatchedA = aGlobals.filter { !map.values.contains($0) }
            if newNoEvidence.count == 1, unmatchedA.count == 1 { profiles[newNoEvidence[0]]?.suggestedMergeTargetID = unmatchedA[0] }

            let bMapped = Self.apply(map, to: b.words)

            // 2.8 文字一致性（只驗證）
            if let ratio = Self.overlapTextMatchRatio(a: prevMapped, b: bMapped, rStart: rStart, rEnd: rEnd), ratio < 0.5 {
                warnings.append(.overlapTextMismatch(chunkIndex: b.chunkIndex))
            }

            // 3. 接縫與去重
            let seam = Self.findSeam(a: prevMapped, b: bMapped, rStart: rStart, rEnd: rEnd, config: config)
            output.removeAll { $0.chunkIndex == a.chunkIndex && ($0.endSeconds.map { $0 > seam + 1e-9 } ?? false) }
            var keptB = bMapped.filter { w in w.startSeconds.map { $0 >= seam - 1e-9 } ?? true }
            let tailA = Array(output.filter { $0.chunkIndex == a.chunkIndex && $0.startSeconds != nil }.suffix(20))
            let timedB = keptB.prefix { $0.startSeconds != nil }
            var dropCount = 0
            for n in stride(from: min(tailA.count, timedB.count), through: 2, by: -1) {
                let ta = tailA.suffix(n), tb = timedB.prefix(n)
                if zip(ta, tb).allSatisfy({ $0.text == $1.text && abs(($0.startSeconds ?? 0) - ($1.startSeconds ?? 0)) <= 1.0 }) { dropCount = n; break }
            }
            if dropCount > 0 { keptB.removeFirst(dropCount) }
            if let fb = keptB.first?.startSeconds, let la = tailA.last?.endSeconds, fb < la - 0.5 {
                warnings.append(.seamTimeOverlap(chunkIndex: b.chunkIndex))
                for i in keptB.indices { if let s = keptB[i].startSeconds, s < seam { keptB[i].startSeconds = seam } }
            }
            output += keptB
            prevMapped = bMapped

            let status: ChunkAlignmentStatus = (coverage < 0.8 || !reasons.isEmpty) ? .needsReview : .ok
            reports.append(ChunkReport(chunkIndex: b.chunkIndex, startSeconds: pb.startSeconds, endSeconds: pb.endSeconds,
                                       localToGlobal: map, evidenceSeconds: evidence, coverage: coverage, status: status, reasons: reasons))
        }

        // 4. 全域輸出
        output = Self.stableSortedByStart(output)
        var speakerOrder = Self.orderedUnique(output.compactMap(\.globalSpeakerID))
        for id in allocationOrder where !speakerOrder.contains(id) { speakerOrder.append(id) }
        let speakers = speakerOrder.compactMap { profiles[$0] ?? SpeakerProfile(id: $0, colorIndex: GlobalSpeakerID.ordinal(of: $0) ?? 0) }
        if speakers.count > 8 { warnings.append(.speakerCountHigh(count: speakers.count)) }
        return StitchResult(words: output, speakers: speakers, chunkReports: reports, warnings: warnings)
    }

    // MARK: - helpers

    static func apply(_ map: [String: String], to words: [WordTiming]) -> [WordTiming] {
        words.map { var w = $0; w.globalSpeakerID = map[w.localSpeaker ?? SpeakerLabel.none]; return w }
    }

    static func orderedUnique(_ xs: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for x in xs where !seen.contains(x) { seen.insert(x); out.append(x) }
        return out
    }

    /// frame 化：每 frameSeconds 一格；同講者間隙 ≤ gapFillSeconds 補滿；只保留 R 內
    static func activity(_ words: [WordTiming], key: (WordTiming) -> String?, rStart: Double, rEnd: Double, config: AlignmentConfig) -> [String: [Bool]] {
        let f = config.frameSeconds
        let n = Int(((rEnd - rStart) / f).rounded())
        guard n > 0 else { return [:] }
        var bySpeaker: [String: [(Double, Double)]] = [:]
        for w in words {
            guard let s = w.startSeconds, let e = w.endSeconds, let k = key(w) else { continue }
            bySpeaker[k, default: []].append((s, e))
        }
        var out: [String: [Bool]] = [:]
        for (k, ivs) in bySpeaker {
            let sorted = ivs.sorted { $0.0 < $1.0 }
            var merged: [(Double, Double)] = []
            for iv in sorted {
                if let last = merged.last, iv.0 - last.1 <= config.gapFillSeconds + 1e-9 { merged[merged.count - 1].1 = max(last.1, iv.1) }
                else { merged.append(iv) }
            }
            var frames = Array(repeating: false, count: n)
            var any = false
            for (s, e) in merged where e > rStart && s < rEnd {
                let i0 = max(0, Int(((s - rStart) / f - 0.5 - 1e-9).rounded(.up)))
                let i1 = min(n, Int(((e - rStart) / f - 0.5 - 1e-9).rounded(.up)))
                if i0 < i1 { for i in i0..<i1 { frames[i] = true }; any = true }
            }
            if any { out[k] = frames }
        }
        return out
    }

    /// LCS（只計時間差 ≤ 1 s 的相同 token）／ min(lenA, lenB)
    static func overlapTextMatchRatio(a: [WordTiming], b: [WordTiming], rStart: Double, rEnd: Double) -> Double? {
        let inR: (WordTiming) -> Bool = { w in w.startSeconds.map { $0 >= rStart && $0 < rEnd } ?? false }
        let ta = a.filter(inR), tb = b.filter(inR)
        guard !ta.isEmpty, !tb.isEmpty else { return nil }
        var dp = Array(repeating: Array(repeating: 0, count: tb.count + 1), count: ta.count + 1)
        for i in 1...ta.count {
            for j in 1...tb.count {
                if ta[i - 1].text == tb[j - 1].text, abs(ta[i - 1].startSeconds! - tb[j - 1].startSeconds!) <= 1.0 {
                    dp[i][j] = dp[i - 1][j - 1] + 1
                } else { dp[i][j] = max(dp[i - 1][j], dp[i][j - 1]) }
            }
        }
        return Double(dp[ta.count][tb.count]) / Double(min(ta.count, tb.count))
    }

    /// 3.1：中點 ±W 內最長且 ≥ minPause 的停頓（優先講者轉換或句末標點）；接縫取停頓中點
    public static func findSeam(a: [WordTiming], b: [WordTiming], rStart: Double, rEnd: Double, config: AlignmentConfig) -> Double {
        let mid = (rStart + rEnd) / 2
        let lo = mid - config.seamSearchWindowSeconds, hi = mid + config.seamSearchWindowSeconds
        let tokens = (a + b).filter { $0.startSeconds != nil && $0.endSeconds != nil }
            .filter { $0.endSeconds! >= lo - 60 && $0.startSeconds! <= hi + 60 }
            .sorted { ($0.startSeconds!, $0.endSeconds!) < ($1.startSeconds!, $1.endSeconds!) }
        struct Pause { let mid: Double; let length: Double; let preferred: Bool }
        var pauses: [Pause] = []
        var maxEnd = -Double.infinity
        var prev: WordTiming? = nil
        for t in tokens {
            if let p = prev {
                let gap = t.startSeconds! - maxEnd
                let pm = (maxEnd + t.startSeconds!) / 2
                if gap >= config.minPauseForSeamSeconds - 1e-9, pm >= lo, pm <= hi {
                    let preferred = p.globalSpeakerID != t.globalSpeakerID || (p.text.last.map { sentenceEnders.contains($0) } ?? false)
                    pauses.append(Pause(mid: pm, length: gap, preferred: preferred))
                }
            }
            if t.endSeconds! >= maxEnd { maxEnd = t.endSeconds!; prev = t }
        }
        let pool = pauses.contains { $0.preferred } ? pauses.filter(\.preferred) : pauses
        if let best = pool.max(by: { $0.length < $1.length || ($0.length == $1.length && $0.mid > $1.mid) }) { return best.mid }
        if let lastA = a.filter({ ($0.endSeconds ?? .infinity) <= mid }).compactMap(\.endSeconds).max() { return lastA }
        return mid
    }

    static func stableSortedByStart(_ words: [WordTiming]) -> [WordTiming] {
        var key = -Double.infinity
        let keyed = words.enumerated().map { (i, w) -> (Double, Int, WordTiming) in
            if let s = w.startSeconds { key = s }
            return (key, i, w)
        }
        return keyed.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}
