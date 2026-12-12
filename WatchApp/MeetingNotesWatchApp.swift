import SwiftUI

@main
struct MeetingNotesWatchApp: App {
    @State private var connector = WatchConnector.shared

    var body: some Scene {
        WindowGroup {
            WatchRemoteView()
                .environment(connector)
        }
    }
}
