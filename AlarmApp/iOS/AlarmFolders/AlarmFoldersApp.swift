import SwiftUI
import SwiftData
import UserNotifications

@main
struct AlarmFoldersApp: App {
    let container: ModelContainer
    @State private var model: AppModel
    private let notificationDelegate = NotificationDelegate()

    init() {
        let container = try! ModelContainer(for: FolderRecord.self, ItemRecord.self, SettingsRecord.self)
        self.container = container
        _model = State(initialValue: AppModel(context: container.mainContext))
        UNUserNotificationCenter.current().delegate = notificationDelegate
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
        }
        .modelContainer(container)
    }
}
