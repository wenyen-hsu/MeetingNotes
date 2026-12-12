import Foundation
import MeetingCore

public enum MeetingStoreError: Error, Equatable, LocalizedError {
    case notFound
    case readOnly
    public var errorDescription: String? {
        switch self {
        case .notFound: return "找不到會議資料"
        case .readOnly: return "此會議由較新版本的 App 建立，唯讀，不會覆寫"
        }
    }
}

struct VersionProbe: Decodable { let schemaVersion: Int? }
struct SummaryFile: Codable { var schemaVersion: Int; var summary: MeetingSummary }

/// `<root>/Meetings/<uuid>/{meeting.json, audio/, chunks/, raw/chunk-000.response.json, transcript.json, summary.json}`
public final class FileMeetingStore: MeetingStore, @unchecked Sendable {
    public typealias Writer = @Sendable (Data, URL) throws -> Void
    public let root: URL
    let writer: Writer
    private let lock = NSRecursiveLock()

    public static let atomicWriter: Writer = { data, url in
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    public init(root: URL, writer: @escaping Writer = FileMeetingStore.atomicWriter) {
        self.root = root; self.writer = writer
    }

    public static func defaultRoot() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MeetingNotes")
    }

    func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }

    var meetingsDir: URL { root.appendingPathComponent("Meetings") }
    public func meetingDirectory(id: UUID) -> URL { meetingsDir.appendingPathComponent(id.uuidString) }
    func file(_ id: UUID, _ name: String) -> URL { meetingDirectory(id: id).appendingPathComponent(name) }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writer(try Self.encoder.encode(value), url)
    }

    func isNewer(_ url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url), let v = try? Self.decoder.decode(VersionProbe.self, from: d).schemaVersion else { return false }
        return v > 1
    }

    func ensureWritable(_ id: UUID) throws {
        for name in ["meeting.json", "transcript.json", "summary.json"] where isNewer(file(id, name)) { throw MeetingStoreError.readOnly }
    }

    public func list() async throws -> [MeetingRecord] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: meetingsDir, includingPropertiesForKeys: nil)) ?? []
        let records = dirs.compactMap { dir -> MeetingRecord? in
            guard let d = try? Data(contentsOf: dir.appendingPathComponent("meeting.json")) else { return nil }
            return try? Self.decoder.decode(MeetingRecord.self, from: d)
        }
        return records.sorted { $0.createdAt > $1.createdAt }
    }

    public func load(id: UUID) async throws -> MeetingBundle {
        return try locked {
            guard let d = try? Data(contentsOf: file(id, "meeting.json")) else { throw MeetingStoreError.notFound }
            let record = try Self.decoder.decode(MeetingRecord.self, from: d)
            let transcript = (try? Data(contentsOf: file(id, "transcript.json"))).flatMap { try? Self.decoder.decode(TranscriptDocument.self, from: $0) }
            let summary = (try? Data(contentsOf: file(id, "summary.json"))).flatMap { try? Self.decoder.decode(SummaryFile.self, from: $0).summary }
            let readOnly = ["meeting.json", "transcript.json", "summary.json"].contains { isNewer(file(id, $0)) }
            return MeetingBundle(record: record, transcript: transcript, summary: summary, isReadOnly: readOnly)
        }
    }

    public func save(_ bundle: MeetingBundle) async throws {
        try locked {
            let id = bundle.record.id
            try ensureWritable(id)
            try write(bundle.record, to: file(id, "meeting.json"))
            if let t = bundle.transcript { try write(t, to: file(id, "transcript.json")) }
            if let s = bundle.summary { try write(SummaryFile(schemaVersion: 1, summary: s), to: file(id, "summary.json")) }
        }
    }

    public func saveRecord(_ record: MeetingRecord) async throws {
        try locked {
            try ensureWritable(record.id)
            try write(record, to: file(record.id, "meeting.json"))
        }
    }

    public func saveTranscript(_ transcript: TranscriptDocument, meetingID: UUID) async throws {
        try locked {
            try ensureWritable(meetingID)
            try write(transcript, to: file(meetingID, "transcript.json"))
        }
    }

    public func saveSummary(_ summary: MeetingSummary, meetingID: UUID) async throws {
        try locked {
            try ensureWritable(meetingID)
            try write(SummaryFile(schemaVersion: 1, summary: summary), to: file(meetingID, "summary.json"))
        }
    }

    public func delete(id: UUID) async throws {
        try locked {
            let dir = meetingDirectory(id: id)
            if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
        }
    }

    // MARK: 垃圾桶（刪除可復原；下次啟動時清空）

    var trashDir: URL { root.appendingPathComponent("Trash") }

    /// 移到 App 內垃圾桶（可用 `restoreFromTrash` 復原）
    public func moveToTrash(id: UUID) throws {
        try locked {
            let src = meetingDirectory(id: id)
            guard FileManager.default.fileExists(atPath: src.path) else { throw MeetingStoreError.notFound }
            try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
            let dst = trashDir.appendingPathComponent(id.uuidString)
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.moveItem(at: src, to: dst)
        }
    }

    public func restoreFromTrash(id: UUID) throws {
        try locked {
            let src = trashDir.appendingPathComponent(id.uuidString)
            guard FileManager.default.fileExists(atPath: src.path) else { throw MeetingStoreError.notFound }
            try FileManager.default.createDirectory(at: meetingsDir, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: src, to: meetingDirectory(id: id))
        }
    }

    public func emptyTrash() {
        locked { try? FileManager.default.removeItem(at: trashDir) }
    }

    public func saveRawResponse(_ data: Data, meetingID: UUID, chunkIndex: Int) async throws {
        try locked {
            let url = file(meetingID, String(format: "raw/chunk-%03d.response.json", chunkIndex))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writer(data, url)
        }
    }

    public func loadRawResponses(meetingID: UUID) async throws -> [Int: Data] {
        let dir = file(meetingID, "raw")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var out: [Int: Data] = [:]
        for f in files {
            let name = f.lastPathComponent
            guard name.hasPrefix("chunk-"), name.hasSuffix(".response.json"),
                  let idx = Int(name.dropFirst(6).prefix { $0.isNumber }), let d = try? Data(contentsOf: f) else { continue }
            out[idx] = d
        }
        return out
    }

    public func clearRawResponses(meetingID: UUID) async throws {
        let dir = file(meetingID, "raw")
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
    }

    public func exportMarkdown(id: UUID, options: MarkdownExportOptions) async throws -> String {
        let b = try await load(id: id)
        return MarkdownExporter.render(bundle: b, options: options)
    }
}

public enum MarkdownExporter {
    public static func render(bundle: MeetingBundle, options: MarkdownExportOptions = MarkdownExportOptions()) -> String {
        let r = bundle.record
        var lines: [String] = []
        lines.append("# \(r.title)")
        lines.append("")
        lines.append("日期：\(TaipeiDateFormatting.string(r.createdAt, format: "yyyy-MM-dd HH:mm"))（Asia/Taipei）")
        func list(_ items: [String]) { if items.isEmpty { lines.append("- （無）") } else { items.forEach { lines.append("- \($0)") } } }
        if options.includeSummary, let s = bundle.summary {
            lines += ["", "## 摘要", "", s.overview.isEmpty ? "（無）" : s.overview]
            lines += ["", "## 討論重點", ""]; list(s.keyPoints)
            lines += ["", "## 決議", ""]; list(s.decisions)
            lines += ["", "## 待辦事項", ""]
            if s.actionItems.isEmpty { lines.append("- （無）") }
            for a in s.actionItems {
                var meta: [String] = []
                if let o = a.owner, !o.isEmpty { meta.append("負責人：\(o)") }
                if let d = a.due, !d.isEmpty { meta.append("期限：\(d)") }
                lines.append("- [ ] \(a.task)" + (meta.isEmpty ? "" : "（\(meta.joined(separator: "／"))）"))
            }
            lines += ["", "## 開放問題", ""]; list(s.openQuestions)
        }
        if options.includeTranscript, let t = bundle.transcript {
            lines += ["", "## 逐字稿", ""]
            for seg in t.segments {
                lines.append("[\(TimeFormatting.hms(seg.startSeconds))] \(t.displayName(forSpeaker: seg.speakerID))：\(seg.text)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 移除 `/ : \` 等檔名不安全字元
    public static func safeFilename(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r\t")
        let cleaned = title.unicodeScalars.map { bad.contains($0) ? "_" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned.isEmpty ? "meeting" : cleaned) + ".md"
    }
}
