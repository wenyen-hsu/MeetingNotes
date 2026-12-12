import Foundation
import MeetingCore

/// OpenCC 文字字典（key<TAB>values，取第一個 value）
public struct OpenCCDictionary: Sendable {
    public private(set) var entries: [String: String] = [:]
    /// 首字 → 以該字開頭之 key 的最大長度（Unicode scalar 數）
    private var maxLengthByFirst: [Unicode.Scalar: Int] = [:]

    public init() {}

    public init(text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("#") { continue }
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let value = parts[1].split(separator: " ").first else { continue }
            insert(key: String(parts[0]), value: String(value), overwrite: false)
        }
    }

    public mutating func insert(key: String, value: String, overwrite: Bool) {
        guard let first = key.unicodeScalars.first else { return }
        if !overwrite, entries[key] != nil { return }
        entries[key] = value
        maxLengthByFirst[first] = max(maxLengthByFirst[first] ?? 0, key.unicodeScalars.count)
    }

    /// union：衝突時保留 self 的值
    public func union(_ other: OpenCCDictionary) -> OpenCCDictionary {
        var d = self
        for (k, v) in other.entries { d.insert(key: k, value: v, overwrite: false) }
        return d
    }

    /// 最長前綴匹配：回傳 (匹配長度, 值)
    public func matchPrefix(_ scalars: ArraySlice<Unicode.Scalar>) -> (Int, String)? {
        guard let first = scalars.first, let maxLen = maxLengthByFirst[first] else { return nil }
        var len = min(maxLen, scalars.count)
        while len >= 1 {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars.prefix(len))
            if let v = entries[String(view)] { return (len, v) }
            len -= 1
        }
        return nil
    }

    public var isEmpty: Bool { entries.isEmpty }
}

public enum OpenCCLoadError: Error { case missingResource(String) }

/// 依 OpenCC 1.4.2 `s2twp.json` 的設定實作：
/// normalization(CJK_Compatibility_Ideographs) → mmseg(STPhrases ∪ Generated) →
/// [ (STPhrases ∪ Generated) | STCharacters ] → [ TWPhrases | TWVariantsPhrases | TWVariants ]
public final class OpenCCConverter: TraditionalChineseConverting, @unchecked Sendable {
    public var identifier: String { ConverterIdentifier.openCC }

    let normalization: OpenCCDictionary
    let phrases: OpenCCDictionary
    let characters: OpenCCDictionary
    let twChain: [OpenCCDictionary]

    public init(loader: (String) throws -> String = OpenCCConverter.bundledDictionary) throws {
        normalization = OpenCCDictionary(text: try loader("CJK_Compatibility_Ideographs"))
        phrases = OpenCCDictionary(text: try loader("STPhrases")).union(OpenCCDictionary(text: try loader("STPhrases_GeneratedFromRegionalPhrases")))
        characters = OpenCCDictionary(text: try loader("STCharacters"))
        twChain = [OpenCCDictionary(text: try loader("TWPhrases")),
                   OpenCCDictionary(text: try loader("TWVariantsPhrases")),
                   OpenCCDictionary(text: try loader("TWVariants"))]
        if phrases.isEmpty || characters.isEmpty { throw OpenCCLoadError.missingResource("STPhrases/STCharacters") }
    }

    public static func bundledDictionary(_ name: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Dictionary")
                ?? Bundle.module.url(forResource: name, withExtension: "txt") else { throw OpenCCLoadError.missingResource(name) }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// App 內共用實例（字典只載入一次）
    public static let shared: OpenCCConverter? = try? OpenCCConverter()

    public func convert(_ text: String) -> String {
        if text.isEmpty { return text }
        // 1. normalization（逐字）
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)
        for s in text.unicodeScalars {
            if let v = normalization.entries[String(s)] { scalars.append(contentsOf: v.unicodeScalars) } else { scalars.append(s) }
        }
        // 2. 最大匹配分詞；連續未匹配的字合成一段
        var segments: [ArraySlice<Unicode.Scalar>] = []
        var i = 0, unmatchedStart: Int? = nil
        while i < scalars.count {
            if let (len, _) = phrases.matchPrefix(scalars[i...]) {
                if let u = unmatchedStart { segments.append(scalars[u..<i]); unmatchedStart = nil }
                segments.append(scalars[i..<(i + len)]); i += len
            } else {
                if unmatchedStart == nil { unmatchedStart = i }
                i += 1
            }
        }
        if let u = unmatchedStart { segments.append(scalars[u..<scalars.count]) }
        // 3. 轉換鏈（逐段）
        var out = String.UnicodeScalarView()
        for seg in segments {
            let step1 = Self.convert(seg, dicts: [phrases, characters])
            let step2 = Self.convert(ArraySlice(step1), dicts: twChain)
            out.append(contentsOf: step2)
        }
        return String(out)
    }

    /// short_circuit group：依序找第一個有匹配的字典
    static func convert(_ seg: ArraySlice<Unicode.Scalar>, dicts: [OpenCCDictionary]) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        var i = seg.startIndex
        while i < seg.endIndex {
            var matched: (Int, String)? = nil
            for d in dicts { if let m = d.matchPrefix(seg[i...]) { matched = m; break } }
            if let (len, v) = matched { out.append(contentsOf: v.unicodeScalars); i += len }
            else { out.append(seg[i]); i += 1 }
        }
        return out
    }
}

/// 降級：只做單字對照（會漏掉詞彙轉換，例如 软件 → 軟件）
public struct DegradedCharMapConverter: TraditionalChineseConverting {
    public var identifier: String { ConverterIdentifier.degraded }
    let map: [Unicode.Scalar: String]

    public init(map: [Unicode.Scalar: String]? = nil) {
        if let map { self.map = map; return }
        var m: [Unicode.Scalar: String] = [:]
        if let text = try? OpenCCConverter.bundledDictionary("STCharacters") {
            for (k, v) in OpenCCDictionary(text: text).entries { if let s = k.unicodeScalars.first, k.unicodeScalars.count == 1 { m[s] = v } }
        }
        if m.isEmpty {
            for (k, v) in zip("们这个说时为会来对后发经里头开关门问题网络软软件么爱国东车马鸟鱼见话语读写学习实现历无从过还进远电脑钱银给让请认识谁"
                                .unicodeScalars,
                              "們這個說時為會來對後發經裡頭開關門問題網絡軟軟件麼愛國東車馬鳥魚見話語讀寫學習實現歷無從過還進遠電腦錢銀給讓請認識誰"
                                .unicodeScalars) { m[k] = String(v) }
        }
        self.map = m
    }

    public func convert(_ text: String) -> String {
        var out = ""
        for s in text.unicodeScalars { out += map[s] ?? String(s) }
        return out
    }
}

public enum ChineseConverterFactory {
    /// 依序：OpenCC s2twp → 降級單字對照；關閉轉換時 Passthrough
    public static func make(enabled: Bool, openCC: () -> TraditionalChineseConverting? = { OpenCCConverter.shared }) -> any TraditionalChineseConverting {
        guard enabled else { return PassthroughConverter() }
        return openCC() ?? DegradedCharMapConverter()
    }
}
