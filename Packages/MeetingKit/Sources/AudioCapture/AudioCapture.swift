import Foundation
import AVFoundation
import MeetingCore

public enum AudioCaptureError: Error, LocalizedError, Equatable {
    case permissionDenied
    case undecodable(String)
    case transcodeFailed(String)
    case notRecording

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "沒有麥克風權限，請到系統設定開啟"
        case .undecodable(let n): return "無法解碼此音檔：\(n)"
        case .transcodeFailed(let m): return "轉檔失敗：\(m)"
        case .notRecording: return "目前沒有在錄音"
        }
    }
}

/// 6.7 上傳 MIME 決策（不依賴 Files API 自動判定）
public enum UploadMIMEResolver {
    public static func resolve(fileExtension ext: String) -> UploadAudioFormat {
        UploadMIMEDecision.format(forContainer: ext)
    }

    /// wav 若非 16-bit PCM（24-bit／float）也一律轉 m4a
    public static func resolve(fileURL: URL) -> UploadAudioFormat {
        let ext = fileURL.pathExtension.lowercased()
        if ext == "wav", let f = try? AVAudioFile(forReading: fileURL) {
            let desc = f.fileFormat.streamDescription.pointee
            let isInt16 = desc.mBitsPerChannel == 16 && (desc.mFormatFlags & kAudioFormatFlagIsFloat) == 0
            if !isInt16 { return .transcodedToM4A(original: "wav") }
        }
        return resolve(fileExtension: ext)
    }
}

public struct AudioMetadata: Equatable, Sendable {
    public var durationSeconds: Double
    public var sampleRate: Double?
    public var channels: Int?
}

public enum AudioMetadataReader {
    public static func read(_ url: URL) async throws -> AudioMetadata {
        if let f = try? AVAudioFile(forReading: url) {
            let sr = f.fileFormat.sampleRate
            return AudioMetadata(durationSeconds: sr > 0 ? Double(f.length) / sr : 0, sampleRate: sr, channels: Int(f.fileFormat.channelCount))
        }
        let asset = AVURLAsset(url: url)
        let d = try await asset.load(.duration)
        let secs = CMTimeGetSeconds(d)
        guard secs.isFinite, secs > 0 else { throw AudioCaptureError.undecodable(url.lastPathComponent) }
        return AudioMetadata(durationSeconds: secs, sampleRate: nil, channels: nil)
    }
}

public enum AudioTranscoder {
    /// AVAssetExportSession（AppleM4A）轉成 m4a
    public static func transcodeToM4A(_ src: URL, to dst: URL) async throws {
        try? FileManager.default.removeItem(at: dst)
        let asset = AVURLAsset(url: src)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw AudioCaptureError.transcodeFailed("無法建立匯出工作")
        }
        session.outputURL = dst
        session.outputFileType = .m4a
        let box = Box(session)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            box.value.exportAsynchronously {
                if box.value.status == .completed { cont.resume() }
                else { cont.resume(throwing: AudioCaptureError.transcodeFailed(box.value.error?.localizedDescription ?? "未知錯誤")) }
            }
        }
    }
}

final class Box<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

public protocol AudioImporting: Sendable {
    func importFile(at url: URL, into meetingDirectory: URL) async throws -> AudioAsset
}

/// 複製進 App 目錄（避免 security-scoped URL 失效）；CAF／MP3／AIFF／FLAC／非 16-bit wav → 轉 m4a
public struct AudioImporter: AudioImporting {
    public init() {}

    public func importFile(at url: URL, into meetingDirectory: URL) async throws -> AudioAsset {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let audioDir = meetingDirectory.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        let format = UploadMIMEResolver.resolve(fileURL: url)
        let ext = url.pathExtension.lowercased()
        let dest: URL
        let container: String
        if case .transcodedToM4A = format {
            dest = audioDir.appendingPathComponent("original.m4a")
            do { try await AudioTranscoder.transcodeToM4A(url, to: dest) }
            catch { throw AudioCaptureError.undecodable(url.lastPathComponent) }
            container = "m4a"
        } else {
            dest = audioDir.appendingPathComponent("original.\(ext == "mp4" ? "m4a" : ext)")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: url, to: dest)
            container = ext == "mp4" ? "m4a" : ext
        }
        let meta: AudioMetadata
        do { meta = try await AudioMetadataReader.read(dest) }
        catch { try? FileManager.default.removeItem(at: dest); throw AudioCaptureError.undecodable(url.lastPathComponent) }
        let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        return AudioAsset(relativePath: "audio/\(dest.lastPathComponent)", originalFilename: url.lastPathComponent, container: container,
                          durationSeconds: meta.durationSeconds, byteCount: size, sampleRate: meta.sampleRate, channels: meta.channels, source: .imported)
    }
}

public enum RecordingState: Equatable, Sendable {
    case idle, recording, paused, interrupted
    case finished(URL)
}

/// AVAudioRecorder（AAC-LC、.m4a）；iOS 設定 AVAudioSession 與中斷處理；macOS 用 AVCaptureDevice 授權
@MainActor
public final class AudioRecorderService: NSObject, AVAudioRecorderDelegate {
    public private(set) var state: RecordingState = .idle
    public var onStateChange: ((RecordingState) -> Void)?
    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var fileURL: URL?
    private var startedAt: Date?
    private var markerURL: URL?
    public private(set) var level: Float = 0
    public var onLevel: ((Float) -> Void)?

    public override init() { super.init() }

    public var currentTime: TimeInterval { recorder?.currentTime ?? 0 }

    public func requestPermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #endif
    }

    public static func settings(for preset: RecordingPreset) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: preset.sampleRate, AVNumberOfChannelsKey: preset.channels,
         AVEncoderBitRateKey: preset.bitRate, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
    }

    public func start(preset: RecordingPreset, to url: URL, markerURL: URL?) async throws {
        guard await requestPermission() else { throw AudioCaptureError.permissionDenied }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .defaultToSpeaker])
        try session.setActive(true)
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)), name: AVAudioSession.interruptionNotification, object: session)
        #endif
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let r = try AVAudioRecorder(url: url, settings: Self.settings(for: preset))
        r.delegate = self
        r.isMeteringEnabled = true
        guard r.record() else { throw AudioCaptureError.transcodeFailed("無法開始錄音") }
        recorder = r; fileURL = url; startedAt = Date(); self.markerURL = markerURL
        if let markerURL {
            let info = ["file": url.lastPathComponent, "startedAt": ISO8601DateFormatter().string(from: Date())]
            try? JSONSerialization.data(withJSONObject: info).write(to: markerURL)
        }
        setState(.recording)
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateMeter() }
        }
    }

    private func updateMeter() {
        guard let r = recorder, r.isRecording else { return }
        r.updateMeters()
        let db = r.averagePower(forChannel: 0)
        level = max(0, min(1, (db + 60) / 60))
        onLevel?(level)
    }

    public func pause() { recorder?.pause(); setState(.paused) }

    public func resume() throws {
        guard let r = recorder else { throw AudioCaptureError.notRecording }
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
        r.record(); setState(.recording)
    }

    public func stop() throws -> URL {
        guard let r = recorder, let url = fileURL else { throw AudioCaptureError.notRecording }
        r.stop()
        meterTimer?.invalidate(); meterTimer = nil
        recorder = nil
        #if os(iOS)
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        if let markerURL { try? FileManager.default.removeItem(at: markerURL) }
        setState(.finished(url))
        return url
    }

    public func cancel() {
        if let url = try? stop() { try? FileManager.default.removeItem(at: url) }
        setState(.idle)
    }

    private func setState(_ s: RecordingState) { state = s; onStateChange?(s) }

    #if os(iOS)
    @objc nonisolated private func handleInterruption(_ n: Notification) {
        guard let info = n.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        Task { @MainActor in
            switch type {
            case .began: self.setState(.interrupted)
            case .ended:
                if AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume) { try? self.resume() }
            @unknown default: break
            }
        }
    }
    #endif
}
