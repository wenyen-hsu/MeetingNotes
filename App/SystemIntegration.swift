import Foundation
import CoreSpotlight
import UserNotifications
import UniformTypeIdentifiers
import MeetingCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 系統整合（HIG 第 7、8 節）：Spotlight、完成通知、Dock 徽章
@MainActor
enum SystemIntegration {
    static let domain = "meetings"

    // MARK: Spotlight（只索引標題與摘要，不含逐字稿全文）

    static func index(_ b: MeetingBundle) {
        let attrs = CSSearchableItemAttributeSet(contentType: .audio)
        attrs.title = b.record.title
        attrs.contentDescription = b.summary?.overview ?? "\(TaipeiDateFormatting.string(b.record.createdAt, format: "yyyy/MM/dd HH:mm")) · \(TimeFormatting.clock(b.record.audio.durationSeconds))"
        attrs.keywords = ["會議", "會議紀錄"] + (b.summary?.keyPoints.prefix(5).map { $0 } ?? [])
        attrs.contentCreationDate = b.record.createdAt
        attrs.duration = NSNumber(value: b.record.audio.durationSeconds)
        let item = CSSearchableItem(uniqueIdentifier: b.record.id.uuidString, domainIdentifier: domain, attributeSet: attrs)
        CSSearchableIndex.default().indexSearchableItems([item]) { _ in }
    }

    static func reindex(bundles: [MeetingBundle]) {
        guard !AppModel.isUITest else { return }
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            Task { @MainActor in bundles.forEach(index) }
        }
    }

    static func removeFromIndex(_ id: UUID) {
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [id.uuidString]) { _ in }
    }

    // MARK: 完成通知（只在 App 不在前景時發送）

    static func requestNotificationPermissionIfNeeded() {
        guard !AppModel.isUITest else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static var appIsActive: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    static func notifyFinished(_ b: MeetingBundle) {
        guard !appIsActive else { return }
        let content = UNMutableNotificationContent()
        switch b.record.status {
        case .completed: content.title = "轉錄完成"; content.body = b.record.title
        case .failed: content.title = "處理失敗"; content.body = "\(b.record.title)：請開啟 App 重試"
        default: return
        }
        content.sound = .default
        content.userInfo = ["meetingID": b.record.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: b.record.id.uuidString, content: content, trigger: nil))
    }

    // MARK: Dock 徽章：進行中的處理數

    static func updateDockBadge(processingCount: Int) {
        #if os(macOS)
        NSApp.dockTile.badgeLabel = processingCount > 0 ? "\(processingCount)" : nil
        #endif
    }
}
