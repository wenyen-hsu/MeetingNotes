import SwiftUI

/// Apple Watch 遙控 iPhone 錄音
struct WatchRemoteView: View {
    @Environment(WatchConnector.self) private var connector

    var snap: WatchLinkSnapshot { connector.snapshot }
    var isActive: Bool { snap.state != .idle }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                timer
                HStack(spacing: 14) {
                    if isActive {
                        Button { Task { try? await connector.send(snap.state == .recording ? .pause : .resume) } } label: {
                            Image(systemName: snap.state == .recording ? "pause.fill" : "play.fill").font(.title3)
                        }
                        .buttonStyle(.bordered)
                        .clipShape(Circle())
                        .accessibilityLabel(snap.state == .recording ? "暫停" : "繼續")
                    }
                    Button { Task { try? await connector.send(isActive ? .stop : .start) } } label: {
                        Image(systemName: isActive ? "stop.fill" : "record.circle")
                            .font(.system(size: 34, weight: .semibold))
                            .frame(width: 64, height: 64)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .clipShape(Circle())
                    .disabled(connector.isSending)
                    .accessibilityLabel(isActive ? "結束錄音" : "開始錄音")
                }
                if connector.isSending { ProgressView().controlSize(.small) }
                if let m = connector.lastMessage {
                    Text(m).font(.footnote).multilineTextAlignment(.center)
                        .foregroundStyle(connector.lastMessageIsError ? .orange : .secondary)
                }
                if !connector.isReachable {
                    Label("iPhone 未連線", systemImage: "iphone.slash").font(.footnote).foregroundStyle(.secondary)
                }
                if let title = snap.lastMeetingTitle {
                    VStack(spacing: 2) {
                        Text("最近的會議").font(.caption2).foregroundStyle(.secondary)
                        Text(title).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                        if let s = snap.lastMeetingStatus { Text(s).font(.caption2).foregroundStyle(.tint) }
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("會議紀錄")
        .task {
            _ = try? await connector.send(.status)
            #if DEBUG
            if ProcessInfo.processInfo.environment["MEETINGNOTES_WATCH_AUTOTEST"] == "1" { await autotest() }
            #endif
        }
    }

    #if DEBUG
    /// 模擬器自動測試：等 iPhone 可連線後，開始錄音 4 秒再結束
    func autotest() async {
        for _ in 0..<60 where !connector.isReachable { try? await Task.sleep(nanoseconds: 500_000_000) }
        print("AUTOTEST reachable=\(connector.isReachable)")
        do {
            let a = try await connector.send(.start); print("AUTOTEST start -> \(a.state.rawValue) \(a.message ?? "")")
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            let b = try await connector.send(.stop); print("AUTOTEST stop -> \(b.state.rawValue) \(b.message ?? "") last=\(b.lastMeetingTitle ?? "-")")
        } catch { print("AUTOTEST error \(error.localizedDescription)") }
    }
    #endif

    @ViewBuilder var timer: some View {
        switch snap.state {
        case .recording:
            VStack(spacing: 2) {
                Label("iPhone 錄音中", systemImage: "waveform").font(.caption).foregroundStyle(.red)
                Text(timerInterval: snap.recordingStartDate...Date.distantFuture, countsDown: false)
                    .font(.system(.title2, design: .rounded).monospacedDigit())
            }
        case .paused:
            VStack(spacing: 2) {
                Label("已暫停", systemImage: "pause.circle").font(.caption).foregroundStyle(.orange)
                Text(Duration.seconds(snap.elapsed).formatted(.time(pattern: snap.elapsed >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                    .font(.system(.title2, design: .rounded).monospacedDigit())
            }
        case .idle:
            VStack(spacing: 2) {
                Text("用 iPhone 錄下會議").font(.caption).foregroundStyle(.secondary)
                Text("按下開始").font(.headline)
            }
        }
    }
}
