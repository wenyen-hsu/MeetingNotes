import Foundation
import MeetingCore

public enum GeminiErrorCategory: String, Equatable, Sendable {
    case network, rateLimited, server, authentication, badRequest, payloadTooLarge, decoding, unknown, noAPIKey
}

public struct GeminiAPIError: Error, Equatable, Sendable, LocalizedError {
    public var category: GeminiErrorCategory
    public var httpStatus: Int?
    public var serverMessage: String
    public var retryAfterSeconds: Double?
    /// `.decoding` 時保留原始 body 供診斷（不顯示於 UI）
    public var rawBody: Data?

    public init(category: GeminiErrorCategory, httpStatus: Int? = nil, serverMessage: String = "", retryAfterSeconds: Double? = nil, rawBody: Data? = nil) {
        self.category = category; self.httpStatus = httpStatus; self.serverMessage = serverMessage
        self.retryAfterSeconds = retryAfterSeconds; self.rawBody = rawBody
    }

    public var isRetryable: Bool { [.network, .rateLimited, .server].contains(category) }

    /// 已過 Redactor 的人話訊息
    public func userMessage(redactor: Redactor = Redactor()) -> String {
        let msg: String
        switch category {
        case .authentication: msg = "API Key 無效或沒有權限"
        case .rateLimited: msg = "請求太頻繁（HTTP 429），請稍後再試"
        case .server: msg = "Google 伺服器暫時錯誤（HTTP \(httpStatus ?? 0)），請稍後重試"
        case .network: msg = "網路連線錯誤：\(serverMessage)"
        case .badRequest: msg = "請求被拒絕：\(serverMessage)"
        case .payloadTooLarge: msg = "檔案太大（HTTP 413），請縮短切片長度或轉成 m4a"
        case .decoding: msg = "伺服器回應無法解析"
        case .noAPIKey: msg = "尚未設定 Gemini API Key"
        case .unknown: msg = "未預期的錯誤（HTTP \(httpStatus ?? 0)）：\(serverMessage)"
        }
        return redactor.redact(msg)
    }

    public var errorDescription: String? { userMessage() }
}

public enum GeminiErrorClassifier {
    /// 解析錯誤 body：容忍 code 為字串或整數、缺 message、非 JSON、空 body
    public static func errorMessage(status: Int, body: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            let err = obj["error"] as? [String: Any] ?? obj
            if let m = err["message"] as? String, !m.isEmpty { return m }
        }
        return HTTPURLResponse.localizedString(forStatusCode: status)
    }

    public static func classify(_ response: HTTPResponse) -> GeminiAPIError? {
        guard var e = classifyStatus(response) else { return nil }
        e.rawBody = response.body
        return e
    }

    static func classifyStatus(_ response: HTTPResponse) -> GeminiAPIError? {
        let s = response.statusCode
        if (200..<300).contains(s) { return nil }
        let message = errorMessage(status: s, body: response.body)
        switch s {
        case 401, 403: return GeminiAPIError(category: .authentication, httpStatus: s, serverMessage: message)
        case 429:
            let ra = response.header("Retry-After").flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return GeminiAPIError(category: .rateLimited, httpStatus: s, serverMessage: message, retryAfterSeconds: ra)
        case 500, 502, 503, 504: return GeminiAPIError(category: .server, httpStatus: s, serverMessage: message)
        case 400: return GeminiAPIError(category: .badRequest, httpStatus: s, serverMessage: message)
        case 413: return GeminiAPIError(category: .payloadTooLarge, httpStatus: s, serverMessage: message)
        default: return GeminiAPIError(category: .unknown, httpStatus: s, serverMessage: message)
        }
    }

    /// 傳輸層錯誤：URLError／SSL EOF 類 → network；CancellationError 原樣傳播（回傳 nil）
    public static func classify(transportError error: Error) -> GeminiAPIError? {
        if error is CancellationError { return nil }
        if let u = error as? URLError {
            if u.code == .cancelled { return nil }
            return GeminiAPIError(category: .network, serverMessage: u.localizedDescription)
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain || ns.domain == NSPOSIXErrorDomain || ns.domain == "kCFErrorDomainCFNetwork"
            || String(describing: error).localizedCaseInsensitiveContains("SSL") || String(describing: error).localizedCaseInsensitiveContains("EOF") {
            return GeminiAPIError(category: .network, serverMessage: ns.localizedDescription)
        }
        return GeminiAPIError(category: .unknown, serverMessage: ns.localizedDescription)
    }
}

/// 重試政策（3.6-3）
public struct RetryPolicy: Sendable {
    public var maxRetries = 3
    public var networkBackoff: [Double] = [1, 2, 4]
    public var rateLimitBackoff: [Double] = [5, 15, 45]
    public var jitterFraction = 0.2
    /// 回傳 [-1, 1] 的抖動；測試可注入固定值
    public var jitter: @Sendable () -> Double

    public init(jitter: @escaping @Sendable () -> Double = { Double.random(in: -1...1) }) { self.jitter = jitter }

    public static let noJitter = RetryPolicy(jitter: { 0 })

    public func delay(for error: GeminiAPIError, attempt: Int) -> Double {
        switch error.category {
        case .rateLimited:
            if let ra = error.retryAfterSeconds { return ra }
            return rateLimitBackoff[min(attempt, rateLimitBackoff.count - 1)]
        default:
            let base = networkBackoff[min(attempt, networkBackoff.count - 1)]
            return base * (1 + jitterFraction * jitter())
        }
    }
}

/// 帶重試的送出：HTTP 非 2xx 轉成 GeminiAPIError；可重試者依政策重試
struct RetryingSender: Sendable {
    let transport: any HTTPTransport
    let policy: RetryPolicy
    let sleeper: any Sleeper
    let log: any LogSink

    func send(_ request: HTTPRequest, chunkIndex: Int? = nil, retry: Bool = true) async throws -> HTTPResponse {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            let started = Date()
            do {
                let response = try await transport.send(request)
                log.log(LogEntry(event: "http", method: request.method, path: request.url.path, status: response.statusCode,
                                 elapsed: Date().timeIntervalSince(started), chunkIndex: chunkIndex))
                guard let err = GeminiErrorClassifier.classify(response) else { return response }
                guard retry, err.isRetryable, attempt < policy.maxRetries else { throw err }
                try await sleeper.sleep(seconds: policy.delay(for: err, attempt: attempt))
            } catch let e as GeminiAPIError {
                throw e
            } catch {
                guard let err = GeminiErrorClassifier.classify(transportError: error) else {
                    throw (error as? URLError)?.code == .cancelled ? CancellationError() : error
                }
                log.log(LogEntry(event: "http-error", method: request.method, path: request.url.path, chunkIndex: chunkIndex))
                guard retry, err.isRetryable, attempt < policy.maxRetries else { throw err }
                try await sleeper.sleep(seconds: policy.delay(for: err, attempt: attempt))
            }
            attempt += 1
        }
    }
}
