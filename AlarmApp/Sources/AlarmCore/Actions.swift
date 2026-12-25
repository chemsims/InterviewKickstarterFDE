import Foundation

// Re-remind sheet + done. Each mutates stored state; call AlarmScheduler.reconcile after.
extension Item {
    /// "Again in N hours."
    public mutating func remindAgain(inHours hours: Int, now: Date) {
        extraReminders.append(now.addingTimeInterval(TimeInterval(hours) * 3_600))
    }

    /// "Again tomorrow, same time": same wall-clock time next day (DST-safe).
    public mutating func remindTomorrowSameTime(ringTime: Date, calendar: Calendar) {
        if let t = calendar.date(byAdding: .day, value: 1, to: ringTime) { extraReminders.append(t) }
    }

    /// "Daily until done."
    public mutating func remindDailyUntilDone() {
        dailyUntilDone = true
    }

    /// "Mark done": stops re-rings and Re-remind one-offs. A one-off item marked done
    /// early won't ring at all.
    public mutating func markDone(now: Date, calendar: Calendar) {
        var through = now
        if case .once(let day) = recurrence, let d = ringDate(on: day, calendar: calendar) {
            through = max(now, d)
        }
        doneThrough = max(doneThrough ?? through, through)
        extraReminders = []
        dailyUntilDone = false
    }
}

extension Folder {
    /// "Pause until <day>": rings again from the start of that day.
    public mutating func pause(untilDay day: LocalDate, calendar: Calendar) {
        pausedUntil = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
    }

    public mutating func resume() { pausedUntil = nil }
}
