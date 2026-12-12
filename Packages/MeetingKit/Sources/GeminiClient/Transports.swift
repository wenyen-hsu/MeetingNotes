import Foundation
import MeetingCore

/// 正式環境傳輸：ephemeral session、不快取、只允許 HTTPS
public final class URLSessionHTTPTransport: HTTPTransport, @unchecked Sendable {
    let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 900
        session = URLSession(configuration: config)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard request.url.scheme == "https" else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
        var r = URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: request.timeout)
        r.httpMethod = request.method
        for (k, v) in request.headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = request.body
        let (data, response) = try await session.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields { headers[String(describing: k)] = String(describing: v) }
        return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
    }
}

#if DEBUG
/// 可腳本化的 Mock：依序回傳回應、記錄請求、可注入延遲與錯誤
public final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    public enum Step: Sendable {
        case response(HTTPResponse)
        case error(any Error)
        case delayed(seconds: Double, HTTPResponse)
    }

    private let lock = NSLock()
    private var steps: [Step] = []
    private var _requests: [HTTPRequest] = []
    /// 依請求決定回應（優先於 steps）
    public var handler: (@Sendable (HTTPRequest) -> Step?)?

    public init(steps: [Step] = [], handler: (@Sendable (HTTPRequest) -> Step?)? = nil) {
        self.steps = steps; self.handler = handler
    }

    public func enqueue(_ step: Step) { lock.lock(); steps.append(step); lock.unlock() }
    public func enqueue(status: Int, json: String, headers: [String: String] = [:]) {
        enqueue(.response(HTTPResponse(statusCode: status, headers: headers, body: Data(json.utf8))))
    }

    public var requests: [HTTPRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    public var callCount: Int { requests.count }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let step: Step? = lock.withLock {
            _requests.append(request)
            var step = handler?(request)
            if step == nil, !steps.isEmpty { step = steps.removeFirst() }
            return step
        }
        guard let step else { throw URLError(.resourceUnavailable) }
        switch step {
        case .response(let r): return r
        case .error(let e): throw e
        case .delayed(let s, let r):
            try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            return r
        }
    }
}
#endif
