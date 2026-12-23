import Foundation

/// When an alert fires.
public enum AlertSchedule: Hashable, Sendable {
    /// Repeats at a wall-clock time on some weekdays (AlarmKit `.relative(.weekly)`,
    /// or one repeating calendar notification per weekday).
    case weekly(LocalTime, Weekdays)
    /// Fires once at an exact moment (AlarmKit `.fixed(Date)`, or a one-off notification).
    case once(Date)
}

public enum AlertPurpose: String, Hashable, Sendable {
    /// The item's normal schedule.
    case main
    /// A post-pause occurrence booked in advance, so a paused folder comes back on its own.
    case resume
    /// A re-ring of an unfinished task, booked before it's needed (the app isn't told
    /// when an alarm is swiped away, so the next ring must already exist).
    case reRing
    /// A one-off from the Re-remind sheet.
    case extra
}

/// One thing the system should have scheduled.
public struct PlannedAlert: Hashable, Identifiable, Sendable {
    /// Derived from the content, so the same plan always gives the same ids and any
    /// change (time, title, miss level…) gives a new id. Reconcile is then a set diff.
    public let id: UUID
    public let itemID: UUID
    public let channel: Channel
    public let schedule: AlertSchedule
    public let purpose: AlertPurpose
    public let title: String
    /// Next time this fires; used to keep the soonest alerts when over budget.
    public let nextFire: Date

    public init(item: Item, schedule: AlertSchedule, purpose: AlertPurpose, nextFire: Date) {
        let scheduleKey: String
        switch schedule {
        case .weekly(let t, let days): scheduleKey = "w\(t.hour):\(t.minute):\(days.rawValue)"
        case .once(let d): scheduleKey = "o\(Int64(d.timeIntervalSince1970.rounded()))"
        }
        let channel = item.missLevel.channel
        self.id = StableID.uuid(for: "\(item.id.uuidString)|\(channel.rawValue)|\(purpose.rawValue)|\(scheduleKey)|\(item.title)")
        self.itemID = item.id
        self.channel = channel
        self.schedule = schedule
        self.purpose = purpose
        self.title = item.title
        self.nextFire = nextFire
    }

    /// Slots used against the channel's limit. A repeating notification needs one
    /// request per weekday; an AlarmKit alarm is one alarm however it repeats.
    public var cost: Int {
        if channel == .notification, case .weekly(_, let days) = schedule { return days.count }
        return 1
    }
}

public struct Plan: Sendable {
    /// What should be scheduled.
    public var alerts: [PlannedAlert]
    /// Wanted, but over a system limit. The app should warn about these.
    public var dropped: [PlannedAlert]
}

/// Works out, from stored state alone, everything that should be scheduled right now.
/// Pure: no clocks, no system calls.
public struct Planner: Sendable {
    public var calendar: Calendar
    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func plan(_ snapshot: Snapshot, now: Date) -> Plan {
        let folders = Dictionary(snapshot.folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var all: [PlannedAlert] = []
        for item in snapshot.items {
            guard item.enabled, let folder = folders[item.folderID], folder.enabled else { continue }
            all += alerts(for: item, folder: folder, settings: snapshot.settings, now: now)
        }
        return applyLimits(all, settings: snapshot.settings)
    }

    func alerts(for item: Item, folder: Folder, settings: Settings, now: Date) -> [PlannedAlert] {
        // Folder pause and global pause stack: the later one wins.
        let pauseEnd = [folder.pausedUntil, settings.pausedUntil].compactMap { $0 }.filter { $0 > now }.max()
        // Nothing may ring before this.
        let activeFrom = pauseEnd ?? now
        var out: [PlannedAlert] = []
        func add(_ schedule: AlertSchedule, _ purpose: AlertPurpose, _ next: Date) {
            out.append(PlannedAlert(item: item, schedule: schedule, purpose: purpose, nextFire: next))
        }

        // 1. Main schedule.
        switch item.recurrence {
        case .weekly(let days):
            if let pauseEnd {
                // Pause = cancel + book the first post-pause occurrences now, so the
                // folder comes back without the app being opened.
                let horizon = calendar.date(byAdding: .day, value: max(1, settings.resumeLookaheadDays), to: pauseEnd)!
                var resume = item.occurrences(from: pauseEnd, to: horizon, calendar: calendar)
                if resume.isEmpty, let first = item.firstOccurrence(atOrAfter: pauseEnd, calendar: calendar) {
                    resume = [first]
                }
                for d in resume where !item.isDone(d) { add(.once(d), .resume, d) }
            } else if let next = item.firstOccurrence(after: now, calendar: calendar) {
                add(.weekly(item.time, days), .main, next)
            }
        case .once:
            if let d = item.firstOccurrence(after: now, calendar: calendar), d >= activeFrom, !item.isDone(d) {
                add(.once(d), .main, d)
            }
        }

        // 2. Re-rings for unfinished tasks, booked ahead of time.
        if let interval = item.reRingInterval(settings: settings) {
            var anchors: [Date] = []
            // The latest occurrence that already rang and isn't done.
            if let last = item.lastOccurrence(atOrBefore: now, calendar: calendar),
               last >= item.createdAt, !item.isDone(last) {
                anchors.append(last)
            }
            // The next occurrence that will actually ring: book its re-rings now.
            if let next = item.firstOccurrence(atOrAfter: max(activeFrom, now.addingTimeInterval(0.001)), calendar: calendar),
               !item.isDone(next) {
                anchors.append(next)
            }
            let earliest = max(now.addingTimeInterval(0.001), activeFrom)
            for anchor in anchors {
                // A newer occurrence takes over from this one's re-rings.
                let stop = item.firstOccurrence(after: anchor, calendar: calendar)
                var k = max(1, Int(((earliest.timeIntervalSince(anchor)) / interval).rounded(.down)))
                var booked = 0
                while booked < settings.reRingLookahead {
                    let t = anchor.addingTimeInterval(Double(k) * interval)
                    if let stop, t >= stop { break }
                    if t >= earliest { add(.once(t), .reRing, t); booked += 1 }
                    k += 1
                }
            }
        }

        // 3. One-offs from the Re-remind sheet.
        for t in item.extraReminders where t > now && t >= activeFrom {
            add(.once(t), .extra, t)
        }
        return out
    }

    /// Keep the soonest alerts within each channel's limit.
    func applyLimits(_ alerts: [PlannedAlert], settings: Settings) -> Plan {
        var seen = Set<UUID>()
        let unique = alerts.filter { seen.insert($0.id).inserted }
        let sorted = unique.sorted { ($0.nextFire, $0.id.uuidString) < ($1.nextFire, $1.id.uuidString) }
        var kept: [PlannedAlert] = [], dropped: [PlannedAlert] = []
        var used: [Channel: Int] = [:]
        for a in sorted {
            let limit = a.channel == .alarmKit ? settings.maxAlarmKitAlarms : settings.maxNotifications
            let u = used[a.channel, default: 0]
            if u + a.cost <= limit {
                kept.append(a); used[a.channel] = u + a.cost
            } else {
                dropped.append(a)
            }
        }
        return Plan(alerts: kept, dropped: dropped)
    }
}
