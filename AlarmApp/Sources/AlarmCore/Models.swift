import Foundation

// MARK: - Value types the planner works on.
// The app stores these in SwiftData; AlarmCore only ever sees plain snapshots.

public enum ItemKind: String, Codable, Hashable, Sendable {
    /// Rings, then it's over.
    case alarm
    /// Stays open until marked done.
    case task
}

/// "How bad is it if I miss this?"
public enum MissLevel: String, Codable, Hashable, Sendable, CaseIterable {
    case low, medium, high

    /// low → plain notification; medium/high → AlarmKit (breaks through silent / Focus).
    public var channel: Channel { self == .low ? .notification : .alarmKit }
}

public enum Channel: String, Codable, Hashable, Sendable {
    case alarmKit, notification
}

/// Days of the week. Uses `Calendar` numbering: 1 = Sunday … 7 = Saturday.
public struct Weekdays: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue & 0x7F }
    public init(calendarWeekday: Int) {
        precondition((1...7).contains(calendarWeekday), "weekday must be 1...7")
        self.init(rawValue: 1 << UInt8(calendarWeekday - 1))
    }

    public static let sunday = Weekdays(rawValue: 1 << 0)
    public static let monday = Weekdays(rawValue: 1 << 1)
    public static let tuesday = Weekdays(rawValue: 1 << 2)
    public static let wednesday = Weekdays(rawValue: 1 << 3)
    public static let thursday = Weekdays(rawValue: 1 << 4)
    public static let friday = Weekdays(rawValue: 1 << 5)
    public static let saturday = Weekdays(rawValue: 1 << 6)
    public static let all = Weekdays(rawValue: 0x7F)
    public static let weekdays: Weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]

    public func contains(calendarWeekday: Int) -> Bool {
        contains(Weekdays(calendarWeekday: calendarWeekday))
    }
    public var calendarWeekdays: [Int] { (1...7).filter { contains(calendarWeekday: $0) } }
    public var count: Int { rawValue.nonzeroBitCount }
}

/// A wall-clock time ("9:00 wherever I am").
public struct LocalTime: Codable, Hashable, Sendable {
    public var hour: Int
    public var minute: Int
    public init(hour: Int, minute: Int) { self.hour = hour; self.minute = minute }
}

/// A calendar day, independent of time zone.
public struct LocalDate: Codable, Hashable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int
    public init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }
    public init(_ date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }
}

public enum Recurrence: Codable, Hashable, Sendable {
    /// One ring on a given day.
    case once(LocalDate)
    /// Repeats on the given weekdays. Daily = `.all`, weekdays = `.weekdays`, weekly = one day.
    case weekly(Weekdays)

    public static let daily = Recurrence.weekly(.all)
}

public struct Item: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var folderID: UUID
    public var kind: ItemKind
    public var time: LocalTime
    public var recurrence: Recurrence
    public var missLevel: MissLevel
    public var enabled: Bool
    public var notes: String
    /// Occurrences at or before this moment count as done.
    public var doneThrough: Date?
    /// One-off extra rings from the Re-remind sheet ("again in 4 hours", "tomorrow").
    public var extraReminders: [Date]
    /// Re-remind → "Daily until done".
    public var dailyUntilDone: Bool
    /// Occurrences before this never rang, so they can't be "missed".
    public var createdAt: Date

    public init(
        id: UUID = UUID(), title: String, folderID: UUID, kind: ItemKind = .alarm,
        time: LocalTime, recurrence: Recurrence, missLevel: MissLevel = .medium,
        enabled: Bool = true, notes: String = "", doneThrough: Date? = nil,
        extraReminders: [Date] = [], dailyUntilDone: Bool = false, createdAt: Date
    ) {
        self.id = id; self.title = title; self.folderID = folderID; self.kind = kind
        self.time = time; self.recurrence = recurrence; self.missLevel = missLevel
        self.enabled = enabled; self.notes = notes; self.doneThrough = doneThrough
        self.extraReminders = extraReminders; self.dailyUntilDone = dailyUntilDone
        self.createdAt = createdAt
    }

    public func isDone(_ occurrence: Date) -> Bool {
        guard let doneThrough else { return false }
        return occurrence <= doneThrough
    }
}

public struct Folder: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var emoji: String
    public var colorHex: String
    public var sortOrder: Int
    /// Folder toggle: off = nothing in it rings.
    public var enabled: Bool
    /// Paused until this moment (normally the start of the resume day). Nil = not paused.
    public var pausedUntil: Date?

    public init(
        id: UUID = UUID(), name: String, emoji: String = "", colorHex: String = "#888888",
        sortOrder: Int = 0, enabled: Bool = true, pausedUntil: Date? = nil
    ) {
        self.id = id; self.name = name; self.emoji = emoji; self.colorHex = colorHex
        self.sortOrder = sortOrder; self.enabled = enabled; self.pausedUntil = pausedUntil
    }
}

public struct Settings: Codable, Hashable, Sendable {
    /// 🔴 task re-ring interval (user-settable).
    public var reRingHours: Int = 4
    /// Global "Pause everything until…".
    public var pausedUntil: Date?
    /// While paused, how many days of post-pause occurrences to book in advance, so
    /// alarms come back even if the app is never opened.
    public var resumeLookaheadDays: Int = 7
    /// How many future re-rings to keep booked per open task.
    public var reRingLookahead: Int = 3
    /// AlarmKit has an undocumented per-app cap (`maximumLimitReached`).
    /// Placeholder until the on-device spike measures it.
    public var maxAlarmKitAlarms: Int = 40
    /// iOS keeps at most 64 pending local notifications per app.
    public var maxNotifications: Int = 64

    public init(
        reRingHours: Int = 4, pausedUntil: Date? = nil, resumeLookaheadDays: Int = 7,
        reRingLookahead: Int = 3, maxAlarmKitAlarms: Int = 40, maxNotifications: Int = 64
    ) {
        self.reRingHours = reRingHours; self.pausedUntil = pausedUntil
        self.resumeLookaheadDays = resumeLookaheadDays; self.reRingLookahead = reRingLookahead
        self.maxAlarmKitAlarms = maxAlarmKitAlarms; self.maxNotifications = maxNotifications
    }
}

/// Everything the planner needs, read from the store in one go.
public struct Snapshot: Sendable {
    public var folders: [Folder]
    public var items: [Item]
    public var settings: Settings
    public init(folders: [Folder], items: [Item], settings: Settings = Settings()) {
        self.folders = folders; self.items = items; self.settings = settings
    }
}
