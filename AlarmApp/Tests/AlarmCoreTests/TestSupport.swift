import Foundation
@testable import AlarmCore

let ny: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ cal: Calendar = ny) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

func hours(_ n: Double) -> TimeInterval { n * 3_600 }

let work = Folder(name: "Work", emoji: "💼")

func item(
    _ title: String = "Standup", folder: Folder = work, kind: ItemKind = .alarm,
    _ h: Int = 9, _ m: Int = 0, rec: Recurrence = .daily, miss: MissLevel = .medium,
    created: Date = at(2026, 1, 1)
) -> Item {
    Item(title: title, folderID: folder.id, kind: kind, time: LocalTime(hour: h, minute: m),
         recurrence: rec, missLevel: miss, createdAt: created)
}

/// Every moment an alert fires in `[from, to)`, assuming nobody reconciles in between
/// (the app is never opened). Weekly alerts are expanded.
func fireTimes(_ plan: Plan, itemID: UUID? = nil, from: Date, to: Date, cal: Calendar = ny) -> [Date] {
    var out: [Date] = []
    for a in plan.alerts where itemID == nil || a.itemID == itemID {
        switch a.schedule {
        case .once(let d): if d >= from && d < to { out.append(d) }
        case .weekly(let t, let days):
            let probe = Item(title: "", folderID: UUID(), time: t, recurrence: .weekly(days), createdAt: .distantPast)
            out += probe.occurrences(from: from, to: to, calendar: cal)
        }
    }
    return out.sorted()
}

/// In-memory stand-in for AlarmKit + UserNotifications.
actor FakeBackend: AlertBackend {
    var alarmKit: [UUID: PlannedAlert] = [:]
    var notifications: [UUID: PlannedAlert] = [:]
    var alerting: Set<UUID> = []
    var alarmLimit = Int.max
    var scheduleCalls = 0
    var cancelCalls = 0

    struct LimitReached: Error {}

    func setLimit(_ n: Int) { alarmLimit = n }
    func setAlerting(_ ids: Set<UUID>) { alerting = ids }
    func preload(alarmKit ids: [UUID]) {
        for id in ids {
            alarmKit[id] = PlannedAlert(item: item(), schedule: .once(.distantFuture), purpose: .main, nextFire: .distantFuture)
        }
    }

    func currentState() async throws -> ScheduledState {
        ScheduledState(alarmKit: Set(alarmKit.keys), notifications: Set(notifications.keys), alerting: alerting)
    }

    func schedule(_ alert: PlannedAlert) async throws {
        scheduleCalls += 1
        switch alert.channel {
        case .alarmKit:
            guard alarmKit.count < alarmLimit else { throw LimitReached() }
            alarmKit[alert.id] = alert
        case .notification:
            notifications[alert.id] = alert
        }
    }

    func cancel(id: UUID, channel: Channel) async throws {
        cancelCalls += 1
        switch channel {
        case .alarmKit: alarmKit[id] = nil
        case .notification: notifications[id] = nil
        }
    }
}

/// Small deterministic RNG so random tests are repeatable.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
