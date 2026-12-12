import Foundation
import MeetingCore

public enum GeminiRequestError: Error, Equatable, Sendable {
    case forbiddenLanguageCode(String)
    case smartModeForbidden
}

public enum RequestBuildNote: Equatable, Sendable {
    case vocabularyTruncated(dropped: Int)
}

public enum TranscriptionAudioSource: Equatable, Sendable {
    case uri(String)
    case inline(Data)
}

/// 所有 Gemini HTTP 請求的組裝點；`x-goog-api-key` 只在此檔出現（D-05）
public struct GeminiRequestBuilder: Sendable {
    public static let apiKeyHeaderName = "x-goog-api-key"
    public static let inlineMaxBytes = 5 * 1024 * 1024

    public var baseURL: URL
    public init(baseURL: URL = URL(string: "https://generativelanguage.googleapis.com")!) { self.baseURL = baseURL }

    // MARK: 認證

    public func authorize(_ request: HTTPRequest, key: SecretString) -> HTTPRequest {
        var r = request
        key.withUnsafeValue { r.headers[Self.apiKeyHeaderName] = $0 }
        return r
    }

    // MARK: 轉錄（Interactions API）

    public func validate(_ options: TranscriptionOptions) throws {
        if let codes = options.languageCodes, let bad = codes.first(where: ForbiddenLanguageCodes.isForbidden) {
            throw GeminiRequestError.forbiddenLanguageCode(bad)
        }
    }

    public func transcriptionBody(options: TranscriptionOptions, audio: TranscriptionAudioSource, mimeType: String) throws -> (body: [String: Any], notes: [RequestBuildNote]) {
        try validate(options)
        var notes: [RequestBuildNote] = []
        var input: [String: Any] = ["type": "audio", "mime_type": mimeType]
        switch audio {
        case .uri(let u): input["uri"] = u
        case .inline(let d): input["data"] = d.base64EncodedString()
        }
        var mode: [String: Any] = ["type": "verbatim"]
        if options.diarization { mode["diarization_mode"] = "speaker" }
        if options.wordTimestamps { mode["timestamp_granularities"] = ["word"] }
        var transcription: [String: Any] = ["mode": mode]
        let (vocab, dropped) = VocabularyNormalizer.normalize(options.customVocabulary)
        if dropped > 0 { notes.append(.vocabularyTruncated(dropped: dropped)) }
        if !vocab.isEmpty { transcription["custom_vocabulary"] = vocab }
        if let codes = options.languageCodes?.map({ $0.trimmingCharacters(in: .whitespaces) }).filter({ !$0.isEmpty }), !codes.isEmpty {
            transcription["language_codes"] = codes
        }
        let body: [String: Any] = [
            "model": options.modelID,
            "input": [input],
            "generation_config": ["transcription_config": transcription],
            "store": false,
        ]
        return (body, notes)
    }

    public func transcriptionRequest(options: TranscriptionOptions, audio: TranscriptionAudioSource, mimeType: String, key: SecretString) throws -> (HTTPRequest, [RequestBuildNote]) {
        let (body, notes) = try transcriptionBody(options: options, audio: audio, mimeType: mimeType)
        let data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let req = HTTPRequest(url: baseURL.appendingPathComponent("v1beta/interactions"), method: "POST",
                              headers: ["Content-Type": "application/json"], body: data, timeout: options.transcribeTimeoutSeconds)
        return (authorize(req, key: key), notes)
    }

    // MARK: Files API

    public func uploadStartRequest(byteCount: Int, mimeType: String, displayName: String, key: SecretString, timeout: Double) -> HTTPRequest {
        let body = try! JSONSerialization.data(withJSONObject: ["file": ["display_name": displayName]], options: [.sortedKeys])
        let req = HTTPRequest(url: baseURL.appendingPathComponent("upload/v1beta/files"), method: "POST", headers: [
            "X-Goog-Upload-Protocol": "resumable",
            "X-Goog-Upload-Command": "start",
            "X-Goog-Upload-Header-Content-Length": String(byteCount),
            "X-Goog-Upload-Header-Content-Type": mimeType,
            "Content-Type": "application/json",
        ], body: body, timeout: timeout)
        return authorize(req, key: key)
    }

    public func uploadFinalizeRequest(uploadURL: URL, data: Data, key: SecretString, timeout: Double) -> HTTPRequest {
        let req = HTTPRequest(url: uploadURL, method: "POST", headers: [
            "Content-Length": String(data.count),
            "X-Goog-Upload-Offset": "0",
            "X-Goog-Upload-Command": "upload, finalize",
        ], body: data, timeout: timeout)
        return authorize(req, key: key)
    }

    /// name 形如 "files/abc"
    public func fileRequest(name: String, method: String, key: SecretString) -> HTTPRequest {
        authorize(HTTPRequest(url: baseURL.appendingPathComponent("v1beta/\(name)"), method: method, timeout: 30), key: key)
    }

    // MARK: 測試連線

    public func listModelsRequest(key: SecretString) -> HTTPRequest {
        var c = URLComponents(url: baseURL.appendingPathComponent("v1beta/models"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "pageSize", value: "1")]
        return authorize(HTTPRequest(url: c.url!, method: "GET", timeout: 20), key: key)
    }

    public func getModelRequest(modelID: String, key: SecretString) -> HTTPRequest {
        authorize(HTTPRequest(url: baseURL.appendingPathComponent("v1beta/models/\(modelID)"), method: "GET", timeout: 20), key: key)
    }

    // MARK: 摘要（generateContent）

    public func generateContentRequest(modelID: String, body: Data, key: SecretString, timeout: Double = 180) -> HTTPRequest {
        let req = HTTPRequest(url: baseURL.appendingPathComponent("v1beta/models/\(modelID):generateContent"), method: "POST",
                              headers: ["Content-Type": "application/json"], body: body, timeout: timeout)
        return authorize(req, key: key)
    }
}
