import Foundation
import Observation
import WatchConnectivity
import WatchKit

/// 手錶端：把指令送到 iPhone，並接收 iPhone 推送的錄音狀態
@MainActor
@Observable
final class WatchConnector: NSObject {
    static let shared = WatchConnector()

    private(set) var snapshot = WatchLinkSnapshot(state: .idle, elapsed: 0)
    private(set) var isReachable = false
    private(set) var isSending = false
    var lastMessage: String?
    var lastMessageIsError = false

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    enum SendError: LocalizedError {
        case unreachable, failed(String)
        var errorDescription: String? {
            switch self {
            case .unreachable: return "連不到 iPhone。請確認 iPhone 在附近、藍牙已開啟。"
            case .failed(let m): return m
            }
        }
    }

    /// 送出指令並等待 iPhone 回覆
    @discardableResult
    func send(_ command: WatchCommand) async throws -> WatchLinkSnapshot {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            show("連不到 iPhone。請確認 iPhone 在附近，並打開「會議紀錄」。", error: true)
            throw SendError.unreachable
        }
        isSending = true
        defer { isSending = false }
        do {
            let reply: [String: Any] = try await withCheckedThrowingContinuation { cont in
                session.sendMessage([WatchLinkSnapshot.commandKey: command.rawValue], replyHandler: { cont.resume(returning: $0) },
                                    errorHandler: { cont.resume(throwing: $0) })
            }
            guard let snap = WatchLinkSnapshot(dictionary: reply) else { throw SendError.failed("iPhone 回覆格式錯誤") }
            snapshot = snap
            if let m = snap.message { show(m, error: !snap.ok) }
            haptic(for: command, ok: snap.ok)
            if !snap.ok { throw SendError.failed(snap.message ?? "操作失敗") }
            return snap
        } catch let e as SendError {
            throw e
        } catch {
            show("傳送失敗：\(error.localizedDescription)", error: true)
            WKInterfaceDevice.current().play(.failure)
            throw SendError.failed(error.localizedDescription)
        }
    }

    func show(_ message: String, error: Bool) { lastMessage = message; lastMessageIsError = error }

    private func haptic(for command: WatchCommand, ok: Bool) {
        guard ok else { WKInterfaceDevice.current().play(.failure); return }
        switch command {
        case .start, .resume: WKInterfaceDevice.current().play(.start)
        case .stop, .pause: WKInterfaceDevice.current().play(.stop)
        case .status: break
        }
    }

    fileprivate func apply(context: [String: Any]) {
        if let snap = WatchLinkSnapshot(dictionary: context) { snapshot = snap }
    }

    fileprivate func updateReachability() { isReachable = WCSession.default.isReachable }
}

extension WatchConnector: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        Task { @MainActor in
            self.apply(context: ctx)
            self.updateReachability()
            if session.isReachable { _ = try? await self.send(.status) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateReachability() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.apply(context: applicationContext) }
    }
}
