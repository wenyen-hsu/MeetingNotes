import Foundation
import Security
import MeetingCore

/// API Key 只存在 Apple Keychain（kSecClassGenericPassword、AfterFirstUnlock、不同步、不設 access group）
public final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    public enum Backend: Equatable, Sendable {
        /// macOS：Data Protection Keychain（需 application-identifier entitlement）
        case dataProtection
        /// macOS 備案：檔案型登入鑰匙圈（未簽署 entitlement 的 Developer ID／命令列測試環境）
        case legacyFileKeychain
    }

    public let service: String
    public let account: String
    private let lock = NSLock()
    private var resolvedBackend: Backend?
    /// 測試注入：模擬 Keychain 不可用
    public var simulatedFailure: OSStatus?

    public static func defaultService(bundleIdentifier: String? = Bundle.main.bundleIdentifier) -> String {
        "\(bundleIdentifier ?? "MeetingNotes").gemini-api-key"
    }

    public init(service: String = KeychainSecretStore.defaultService(), account: String = "default") {
        self.service = service; self.account = account
    }

    public var backend: Backend {
        lock.lock(); defer { lock.unlock() }
        if let b = resolvedBackend { return b }
        #if os(macOS)
        let b = Self.probeDataProtection(service: service) ? Backend.dataProtection : .legacyFileKeychain
        #else
        let b = Backend.dataProtection
        #endif
        resolvedBackend = b
        return b
    }

    #if os(macOS)
    /// 實際寫入一筆探測項目：沒有 entitlement 時 SecItemAdd 會回 errSecMissingEntitlement（-34018）
    static func probeDataProtection(service: String) -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service + ".probe",
                                kSecAttrAccount as String: "probe", kSecUseDataProtectionKeychain as String: true]
        var add = q
        add[kSecValueData as String] = Data("probe".utf8)
        let s = SecItemAdd(add as CFDictionary, nil)
        SecItemDelete(q as CFDictionary)
        return s == errSecSuccess || s == errSecDuplicateItem
    }
    #endif

    func baseQuery() -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        #if os(macOS)
        if backend == .dataProtection { q[kSecUseDataProtectionKeychain as String] = true }
        #endif
        return q
    }

    func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess, errSecItemNotFound: return
        case errSecInteractionNotAllowed, errSecNotAvailable, errSecMissingEntitlement:
            throw SecretStoreError.unavailable(OSStatusCode: status)
        default: throw SecretStoreError.unexpected(OSStatusCode: status)
        }
    }

    public func save(_ secret: SecretString) throws {
        if let f = simulatedFailure { try check(f) }
        let data = secret.withUnsafeValue { Data($0.utf8) }
        var attrs: [String: Any] = [kSecValueData as String: data]
        if backend == .dataProtection {
            attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        }
        let update = SecItemUpdate(baseQuery() as CFDictionary, attrs as CFDictionary)
        if update == errSecItemNotFound {
            var add = baseQuery()
            add.merge(attrs) { $1 }
            add[kSecAttrSynchronizable as String] = false
            try check(SecItemAdd(add as CFDictionary, nil))
        } else {
            try check(update)
        }
    }

    public func load() throws -> SecretString? {
        if let f = simulatedFailure { try check(f) }
        var q = baseQuery()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = out as? Data, let s = String(data: data, encoding: .utf8) else { return nil }
        return SecretString(s)
    }

    public func delete() throws {
        if let f = simulatedFailure { try check(f) }
        try check(SecItemDelete(baseQuery() as CFDictionary))
    }

    /// 測試用：讀取項目屬性與筆數
    public func attributes() -> [[String: Any]] {
        var q = baseQuery()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return [] }
        return out as? [[String: Any]] ?? []
    }
}

/// 記憶體版（預覽與測試）
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: SecretString?
    public init(_ value: SecretString? = nil) { self.value = value }
    public func save(_ secret: SecretString) throws { lock.lock(); value = secret; lock.unlock() }
    public func load() throws -> SecretString? { lock.lock(); defer { lock.unlock() }; return value }
    public func delete() throws { lock.lock(); value = nil; lock.unlock() }
}
