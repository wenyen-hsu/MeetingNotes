import Foundation
import Observation
import MeetingCore
import AudioCapture

/// 錄音狀態的唯一來源：iPhone／Mac 的錄音畫面與 Apple Watch 遙控共用
@MainActor
@Observable
final class RecordingController {
    enum Origin: String { case local, watch }

    private(set) var state: RecordingState = .idle
    private(set) var elapsed: TimeInterval = 0
    private(set) var levels: [Float] = []
    private(set) var meetingID = UUID()
    private(set) var savedID: UUID?
    private(set) var origin: Origin = .local
    var title = ""
    var extraVocabulary = ""
    var permissionDenied = false
    var errorMessage: String?
    /// 狀態改變時通知（Apple Watch 橋接用）
    var onChange: (() -> Void)?

    private let recorder = AudioRecorderService()
    private var timer: Timer?
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
        recorder.onLevel = { [weak self] lvl in
            guard let self else { return }
            levels.append(lvl)
            if levels.count > 600 { levels.removeFirst(levels.count - 600) }
        }
        recorder.onStateChange = { [weak self] s in self?.state = s; self?.onChange?() }
    }

    var isActive: Bool { state == .recording || state == .paused || state == .interrupted }

    /// 開新的一場錄音（重設上一場的完成狀態）
    func reset() {
        guard !isActive else { return }
        meetingID = UUID(); savedID = nil; elapsed = 0; levels = []; title = ""; extraVocabulary = ""
        errorMessage = nil; permissionDenied = false; state = .idle; origin = .local
        onChange?()
    }

    func start(origin: Origin = .local) async throws {
        guard let model, !isActive else { return }
        if savedID != nil { reset() }
        self.origin = origin
        do {
            try await recorder.start(preset: model.settings.recordingPreset, to: model.recordingURL(for: meetingID), markerURL: model.recordingMarkerURL)
            permissionDenied = false
            errorMessage = nil
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.state == .recording else { return }
                    self.elapsed = self.recorder.currentTime
                }
            }
        } catch AudioCaptureError.permissionDenied {
            permissionDenied = true
            throw AudioCaptureError.permissionDenied
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    func pause() { guard state == .recording else { return }; recorder.pause() }
    func resume() { guard state == .paused || state == .interrupted else { return }; try? recorder.resume() }
    func togglePause() { state == .recording ? pause() : resume() }

    /// 停止並建立會議記錄；回傳會議 ID
    @discardableResult
    func stop() async -> UUID? {
        guard let model, isActive else { return nil }
        timer?.invalidate(); timer = nil
        do {
            elapsed = recorder.currentTime
            let url = try recorder.stop()
            let vocab = extraVocabulary.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            await model.finishRecording(id: meetingID, url: url, title: title, extraVocabulary: vocab)
            savedID = meetingID
            onChange?()
            return meetingID
        } catch {
            errorMessage = error.localizedDescription
            onChange?()
            return nil
        }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        if isActive { recorder.cancel() }
        reset()
    }
}
