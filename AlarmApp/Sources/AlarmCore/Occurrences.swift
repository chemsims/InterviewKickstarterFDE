import Foundation

extension Item {
    /// The moment this item rings on `day`, in `calendar`'s time zone.
    func ringDate(on day: LocalDate, calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(
            year: day.year, month: day.month, day: day.day, hour: time.hour, minute: time.minute))
    }

    /// Main-schedule ring times in `[start, end)`, ascending.
    public func occurrences(from start: Date, to end: Date, calendar: Calendar) -> [Date] {
        guard start < end else { return [] }
        switch recurrence {
        case .once(let day):
            guard let d = ringDate(on: day, calendar: calendar), d >= start, d < end else { return [] }
            return [d]
        case .weekly(let days):
            guard !days.isEmpty else { return [] }
            var result: [Date] = []
            var day = calendar.startOfDay(for: start)
            while day < end {
                if days.contains(calendarWeekday: calendar.component(.weekday, from: day)),
                   let d = ringDate(on: LocalDate(day, calendar: calendar), calendar: calendar),
                   d >= start, d < end {
                    result.append(d)
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            return result
        }
    }

    public func firstOccurrence(atOrAfter t: Date, calendar: Calendar) -> Date? {
        switch recurrence {
        case .once: return occurrences(from: t, to: .distantFuture, calendar: calendar).first
        case .weekly: return occurrences(from: t, to: t.addingTimeInterval(9 * 86_400), calendar: calendar).first
        }
    }

    public func firstOccurrence(after t: Date, calendar: Calendar) -> Date? {
        firstOccurrence(atOrAfter: t.addingTimeInterval(0.001), calendar: calendar)
    }

    public func lastOccurrence(atOrBefore t: Date, calendar: Calendar) -> Date? {
        let end = t.addingTimeInterval(0.001)
        switch recurrence {
        case .once: return occurrences(from: .distantPast, to: end, calendar: calendar).last
        case .weekly: return occurrences(from: t.addingTimeInterval(-9 * 86_400), to: end, calendar: calendar).last
        }
    }

    /// How often an unfinished occurrence re-rings, or nil if it doesn't.
    public func reRingInterval(settings: Settings) -> TimeInterval? {
        if dailyUntilDone { return 86_400 }
        if kind == .task && missLevel == .high { return TimeInterval(max(1, settings.reRingHours)) * 3_600 }
        return nil
    }
}
