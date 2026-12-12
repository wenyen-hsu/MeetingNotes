import Foundation
import MeetingCore

public enum SettingsStoreError: Error, Equatable, LocalizedError {
    case invalid([SettingsIssue])
    case readOnly
    public var errorDescription: String? {
        switch self {
        case .invalid(let issues): return issues.filter(\.isError).map(\.message).joined(separator: "\n")
        case .readOnly: return "設定檔由較新版本建立，唯讀"
        }
    }
}

/// 非敏感設定：存 `settings.json`（含 schemaVersion）
public final class SettingsStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()
    public private(set) var isReadOnly = false

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MeetingNotes/settings.json")
    }

    public func load() -> AppSettings {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            isReadOnly = false
            return AppSettings()
        }
        isReadOnly = s.schemaVersion > AppSettings.currentSchemaVersion
        return s
    }

    /// 驗證後儲存；錯誤級問題 → 拒絕儲存；回傳夾值後的設定與提示
    @discardableResult
    public func save(_ settings: AppSettings) throws -> (AppSettings, [SettingsIssue]) {
        let (validated, issues) = settings.validated()
        if issues.contains(where: \.isError) { throw SettingsStoreError.invalid(issues) }
        lock.lock(); defer { lock.unlock() }
        if isReadOnly { throw SettingsStoreError.readOnly }
        var out = validated
        out.schemaVersion = AppSettings.currentSchemaVersion
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(out).write(to: fileURL, options: .atomic)
        return (out, issues)
    }
}
