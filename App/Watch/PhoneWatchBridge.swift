#if os(iOS)
import Foundation
import UIKit
import WatchConnectivity
import MeetingCore
import AudioCapture

/// iPhone 端：接收 Apple Watch 的開始／暫停／繼續／結束指令，並把錄音狀態推回手錶
@MainActor
final class PhoneWatchBridge: NSObject {
    private weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// 目前狀態（附上最近一場會議的處理狀態）
    func snapshot(message: String? = nil, ok: Bool = true) -> WatchLinkSnapshot {
        guard let model else { return WatchLinkSnapshot(state: .idle, elapsed: 0) }
        let rec = model.recording
        let state: RemoteRecordingState = rec.state == .recording ? .recording : (rec.isActive ? .paused : .idle)
        let last = model.meetings.first
        var lastStatus: String? = nil
        if let last {
            lastStatus = model.isProcessing(last.id) ? "轉錄中" : last.status.label
        }
        return WatchLinkSnapshot(state: state, elapsed: rec.elapsed, message: message, ok: ok,
                                 lastMeetingTitle: last?.title, lastMeetingStatus: lastStatus)
    }

    func pushState() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled else { return }
        try? WCSession.default.updateApplicationContext(snapshot().dictionary)
    }

    func handle(_ command: WatchCommand) async -> WatchLinkSnapshot {
        guard let model else { return WatchLinkSnapshot(state: .idle, elapsed: 0, message: "iPhone App 尚未就緒", ok: false) }
        let rec = model.recording
        switch command {
        case .status:
            return snapshot()
        case .start:
            if rec.isActive { return snapshot(message: "已在錄音中") }
            do {
                try await rec.start(origin: .watch)
                if UIApplication.shared.applicationState == .active {
                    NotificationCenter.default.post(name: .showRecorder, object: nil)
                }
                return snapshot(message: "iPhone 開始錄音")
            } catch AudioCaptureError.permissionDenied {
                return snapshot(message: "iPhone 沒有麥克風權限，請在 iPhone 上允許", ok: false)
            } catch {
                // iOS 不允許 App 在背景「開始」錄音（錄音中進入背景則可繼續）
                let background = UIApplication.shared.applicationState != .active
                return snapshot(message: background ? "請先在 iPhone 上打開「會議紀錄」，再從手錶開始錄音" : "無法開始錄音：\(error.localizedDescription)", ok: false)
            }
        case .pause:
            rec.pause(); return snapshot(message: "已暫停")
        case .resume:
            rec.resume(); return snapshot(message: rec.state == .recording ? "繼續錄音" : "無法繼續，請在 iPhone 上操作")
        case .stop:
            guard rec.isActive else { return snapshot(message: "目前沒有在錄音") }
            guard let id = await rec.stop() else { return snapshot(message: "儲存錄音失敗，請在 iPhone 上查看", ok: false) }
            let s = model.settings
            if s.autoTranscribeAfterWatchStop && model.hasKey && s.hasAcknowledgedPrivacyNotice && !s.confirmBeforeEachUpload {
                model.startProcessing(id)
                return snapshot(message: "已儲存，開始轉錄")
            }
            return snapshot(message: "已儲存，請在 iPhone 上開始轉錄")
        }
    }
}

extension PhoneWatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.pushState() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let raw = message[WatchLinkSnapshot.commandKey] as? String
        let reply = UncheckedSendable(replyHandler)
        Task { @MainActor in
            guard let raw, let cmd = WatchCommand(rawValue: raw) else {
                reply.value(WatchLinkSnapshot(state: .idle, elapsed: 0, message: "未知的指令", ok: false).dictionary); return
            }
            let snap = await self.handle(cmd)
            reply.value(snap.dictionary)
            self.pushState()
        }
    }
}

struct UncheckedSendable<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
#endif
