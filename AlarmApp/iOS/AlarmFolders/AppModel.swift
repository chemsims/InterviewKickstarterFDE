import Foundation
import Observation
import SwiftData
import AlarmCore

// MARK: - Storage (SwiftData, local only)
// Each record holds one AlarmCore value as JSON, so the scheduling logic stays in
// the tested AlarmCore package and changing fields later needs no migration.

@Model final class FolderRecord {
    @Attribute(.unique) var id: UUID
    var payload: Data
    init(_ value: Folder) { id = value.id; payload = (try? JSONEncoder().encode(value)) ?? Data() }
    var value: Folder? { try? JSONDecoder().decode(Folder.self, from: payload) }
}

@Model final class ItemRecord {
    @Attribute(.unique) var id: UUID
    var payload: Data
    init(_ value: Item) { id = value.id; payload = (try? JSONEncoder().encode(value)) ?? Data() }
    var value: Item? { try? JSONDecoder().decode(Item.self, from: payload) }
}

@Model final class SettingsRecord {
    var payload: Data
    init(_ value: Settings) { payload = (try? JSONEncoder().encode(value)) ?? Data() }
    var value: Settings? { try? JSONDecoder().decode(Settings.self, from: payload) }
}

/// Opened from the alarm's "Re-remind…" button or a tapped notification.
@MainActor @Observable final class Router {
    static let shared = Router()
    var reRemindItemID: UUID?
}

struct ReRemindTarget: Identifiable { let id: UUID }

// MARK: - App state

@MainActor @Observable final class AppModel {
    private(set) var folders: [Folder] = []
    private(set) var items: [Item] = []
    private(set) var settings = Settings()
    /// Shown at the top of Home when something couldn't be scheduled.
    var warning: String?

    private let context: ModelContext
    private let scheduler = AlarmScheduler(backend: SystemBackend())
    var calendar: Calendar { .current }

    init(context: ModelContext) {
        self.context = context
        load()
        if folders.isEmpty {
            folders = [
                Folder(name: "Work", emoji: "💼", colorHex: "#2563EB", sortOrder: 0),
                Folder(name: "Personal", emoji: "🏠", colorHex: "#16A34A", sortOrder: 1),
                Folder(name: "Birthdays", emoji: "🎂", colorHex: "#DB2777", sortOrder: 2),
            ]
            persist()
        }
    }

    private func load() {
        folders = ((try? context.fetch(FetchDescriptor<FolderRecord>())) ?? []).compactMap(\.value)
            .sorted { $0.sortOrder < $1.sortOrder }
        items = ((try? context.fetch(FetchDescriptor<ItemRecord>())) ?? []).compactMap(\.value)
        settings = ((try? context.fetch(FetchDescriptor<SettingsRecord>())) ?? []).first?.value ?? Settings()
    }

    private func persist() {
        try? context.delete(model: FolderRecord.self)
        try? context.delete(model: ItemRecord.self)
        try? context.delete(model: SettingsRecord.self)
        for (i, var f) in folders.enumerated() { f.sortOrder = i; context.insert(FolderRecord(f)) }
        items.forEach { context.insert(ItemRecord($0)) }
        context.insert(SettingsRecord(settings))
        try? context.save()
    }

    /// Save, then bring the system's alarms in line. Call after every change.
    private func commit() {
        persist()
        reconcile()
    }

    func reconcile() {
        let snapshot = Snapshot(folders: folders, items: items, settings: settings)
        Task {
            do {
                let report = try await scheduler.reconcile(snapshot)
                if !report.failures.isEmpty {
                    warning = "\(report.failures.count) alarm(s) couldn't be scheduled. Check that alarms are allowed in Settings."
                } else if !report.dropped.isEmpty {
                    warning = "\(report.dropped.count) alarm(s) are over the iPhone's limit and won't ring until sooner ones pass."
                } else {
                    warning = nil
                }
            } catch {
                warning = "Couldn't update alarms: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Lookups

    func folder(_ id: UUID) -> Folder? { folders.first { $0.id == id } }
    func item(_ id: UUID) -> Item? { items.first { $0.id == id } }
    func items(in folderID: UUID) -> [Item] { items.filter { $0.folderID == folderID } }

    // MARK: Items

    func save(_ item: Item) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.append(item) }
        commit()
    }

    func deleteItem(_ id: UUID) {
        items.removeAll { $0.id == id }
        commit()
    }

    func newItem(in folderID: UUID?) -> Item {
        let now = Date()
        let next = calendar.date(byAdding: .hour, value: 1, to: now) ?? now
        let hour = calendar.component(.hour, from: next)
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: next) ?? next
        return Item(title: "", folderID: folderID ?? folders.first?.id ?? UUID(), kind: .alarm,
                    time: LocalTime(hour: hour, minute: 0),
                    recurrence: .once(LocalDate(start, calendar: calendar)), missLevel: .medium, createdAt: now)
    }

    /// "Test alarm in 1 minute" for trying alarms on a real phone.
    func addTestAlarm() {
        let t = Date().addingTimeInterval(65)
        let item = Item(title: "Test alarm", folderID: folders.first?.id ?? UUID(), kind: .task,
                        time: LocalTime(hour: calendar.component(.hour, from: t), minute: calendar.component(.minute, from: t)),
                        recurrence: .once(LocalDate(t, calendar: calendar)), missLevel: .high, createdAt: Date())
        save(item)
    }

    // MARK: Re-remind

    enum ReRemind { case againInHours, tomorrow, dailyUntilDone, done }

    func reRemind(_ id: UUID, _ action: ReRemind) {
        guard var item = item(id) else { return }
        let now = Date()
        switch action {
        case .againInHours: item.remindAgain(inHours: settings.reRingHours, now: now)
        case .tomorrow:
            let today = calendar.date(bySettingHour: item.time.hour, minute: item.time.minute, second: 0, of: now) ?? now
            item.remindTomorrowSameTime(ringTime: today, calendar: calendar)
        case .dailyUntilDone: item.remindDailyUntilDone()
        case .done: item.markDone(now: now, calendar: calendar)
        }
        save(item)
    }

    // MARK: Folders

    func save(_ folder: Folder) {
        if let i = folders.firstIndex(where: { $0.id == folder.id }) { folders[i] = folder } else { folders.append(folder) }
        commit()
    }

    func addFolder() -> Folder {
        let f = Folder(name: "New folder", emoji: "📁", colorHex: "#7C3AED", sortOrder: folders.count)
        save(f)
        return f
    }

    func deleteFolder(_ id: UUID) {
        guard folders.count > 1 else { return }
        folders.removeAll { $0.id == id }
        items.removeAll { $0.folderID == id }
        commit()
    }

    func moveFolder(_ id: UUID, by offset: Int) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        let j = i + offset
        guard folders.indices.contains(j) else { return }
        folders.swapAt(i, j)
        commit()
    }

    // MARK: Settings

    func update(_ change: (inout Settings) -> Void) {
        change(&settings)
        commit()
    }

    // MARK: Status shown under each item

    struct Status {
        var text: String
        var tone: Tone
        var next: Date?
        enum Tone { case normal, paused, open, off }
    }

    func statuses(now: Date = Date()) -> [UUID: Status] {
        let plan = Planner(calendar: calendar).plan(Snapshot(folders: folders, items: items, settings: settings), now: now)
        let byItem = Dictionary(grouping: plan.alerts, by: \.itemID)
        var out: [UUID: Status] = [:]
        for item in items {
            guard let folder = folder(item.folderID) else { continue }
            if !item.enabled { out[item.id] = Status(text: "Off", tone: .off); continue }
            if !folder.enabled { out[item.id] = Status(text: "Folder is off", tone: .off); continue }
            let alerts = (byItem[item.id] ?? []).sorted { $0.nextFire < $1.nextFire }
            guard let first = alerts.first else {
                out[item.id] = Status(text: item.doneThrough != nil ? "Done" : "Nothing scheduled", tone: .off)
                continue
            }
            let when = Self.when(first.nextFire, now: now, calendar: calendar)
            let paused = [folder.pausedUntil, settings.pausedUntil].compactMap { $0 }.contains { $0 > now }
            if paused {
                out[item.id] = Status(text: "Paused · back \(when)", tone: .paused, next: first.nextFire)
            } else if first.purpose == .reRing {
                out[item.id] = Status(text: "Not done · rings again \(when)", tone: .open, next: first.nextFire)
            } else if first.purpose == .extra {
                out[item.id] = Status(text: "Re-reminder \(when)", tone: .normal, next: first.nextFire)
            } else {
                out[item.id] = Status(text: when, tone: .normal, next: first.nextFire)
            }
        }
        return out
    }

    static func when(_ d: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        let time = d.formatted(date: .omitted, time: .shortened)
        switch days {
        case 0: return "Today \(time)"
        case 1: return "Tomorrow \(time)"
        case 2..<7: return d.formatted(.dateTime.weekday(.abbreviated)) + " \(time)"
        default: return d.formatted(.dateTime.month(.abbreviated).day()) + " \(time)"
        }
    }
}
