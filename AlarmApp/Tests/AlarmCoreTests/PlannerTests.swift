import XCTest
@testable import AlarmCore

final class PlannerTests: XCTestCase {
    let planner = Planner(calendar: ny)
    let now = at(2026, 12, 21, 8) // Monday 8:00

    func plan(_ items: [Item], folders: [Folder] = [work], settings: Settings = Settings(), now: Date? = nil) -> Plan {
        planner.plan(Snapshot(folders: folders, items: items, settings: settings), now: now ?? self.now)
    }

    // MARK: Basics

    func testRepeatingAlarmIsOneWeeklyAlert() {
        let p = plan([item(rec: .weekly(.weekdays))])
        XCTAssertEqual(p.alerts.count, 1)
        XCTAssertEqual(p.alerts[0].schedule, .weekly(LocalTime(hour: 9, minute: 0), .weekdays))
        XCTAssertEqual(p.alerts[0].nextFire, at(2026, 12, 21, 9))
        XCTAssertEqual(p.alerts[0].purpose, .main)
    }

    func testMissLevelPicksChannel() {
        let p = plan([item("a", miss: .low), item("b", miss: .medium), item("c", miss: .high)])
        let byTitle = Dictionary(uniqueKeysWithValues: p.alerts.map { ($0.title, $0.channel) })
        XCTAssertEqual(byTitle, ["a": .notification, "b": .alarmKit, "c": .alarmKit])
    }

    func testDisabledItemOrFolderSchedulesNothing() {
        var off = item(); off.enabled = false
        XCTAssertTrue(plan([off]).alerts.isEmpty)
        var folderOff = work; folderOff.enabled = false
        XCTAssertTrue(plan([item()], folders: [folderOff]).alerts.isEmpty)
        XCTAssertTrue(plan([item(folder: Folder(name: "deleted"))]).alerts.isEmpty, "item in a missing folder")
    }

    func testOneOffInFutureRingsOnceAndPastOneOffDoesNot() {
        let future = item(rec: .once(LocalDate(year: 2026, month: 12, day: 24)))
        XCTAssertEqual(plan([future]).alerts.map(\.schedule), [.once(at(2026, 12, 24, 9))])
        let past = item(rec: .once(LocalDate(year: 2026, month: 12, day: 20)))
        XCTAssertTrue(plan([past]).alerts.isEmpty)
    }

    func testEmptyWeekdaysSchedulesNothing() {
        XCTAssertTrue(plan([item(rec: .weekly([]))]).alerts.isEmpty)
    }

    // MARK: Pause = cancel + book the comeback in advance

    func testPausedFolderBooksFirstOccurrencesAfterPause() {
        var folder = work
        folder.pause(untilDay: LocalDate(year: 2027, month: 1, day: 2), calendar: ny)
        let i = item(folder: folder, rec: .daily)
        let p = plan([i], folders: [folder])
        XCTAssertFalse(p.alerts.contains { if case .weekly = $0.schedule { return true } else { return false } },
                       "no repeating alarm while paused")
        XCTAssertTrue(p.alerts.allSatisfy { $0.purpose == .resume && $0.nextFire >= at(2027, 1, 2) })
        XCTAssertEqual(p.alerts.first?.nextFire, at(2027, 1, 2, 9), "first ring is the resume day")
        XCTAssertEqual(p.alerts.count, 7, "a week of rings booked ahead")
        XCTAssertTrue(fireTimes(p, from: now, to: at(2027, 1, 2)).isEmpty, "silent during the pause")
    }

    func testPauseEndingBringsWeeklyBack() {
        var folder = work
        folder.pause(untilDay: LocalDate(year: 2026, month: 12, day: 22), calendar: ny)
        let p = plan([item(folder: folder)], folders: [folder], now: at(2026, 12, 22, 10))
        XCTAssertEqual(p.alerts.map(\.schedule), [.weekly(LocalTime(hour: 9, minute: 0), .all)])
    }

    func testWeeklyItemPausedLongerThanLookaheadStillBooksItsNextRing() {
        var folder = work
        folder.pause(untilDay: LocalDate(year: 2027, month: 1, day: 4), calendar: ny) // a Monday
        var s = Settings(); s.resumeLookaheadDays = 1
        let fridays = item(folder: folder, rec: .weekly(.friday))
        let p = plan([fridays], folders: [folder], settings: s)
        XCTAssertEqual(p.alerts.map(\.nextFire), [at(2027, 1, 8, 9)], "the first Friday after the pause")
    }

    func testGlobalPauseAndFolderPauseUseTheLater() {
        var folder = work
        folder.pause(untilDay: LocalDate(year: 2026, month: 12, day: 23), calendar: ny)
        var s = Settings(); s.pausedUntil = at(2026, 12, 26)
        let p = plan([item(folder: folder)], folders: [folder], settings: s)
        XCTAssertEqual(p.alerts.first?.nextFire, at(2026, 12, 26, 9))
    }

    func testOneOffDuringPauseIsSkipped() {
        var folder = work
        folder.pause(untilDay: LocalDate(year: 2026, month: 12, day: 30), calendar: ny)
        let i = item(folder: folder, rec: .once(LocalDate(year: 2026, month: 12, day: 24)))
        XCTAssertTrue(plan([i], folders: [folder]).alerts.isEmpty)
    }

    /// The worst bug: a paused folder that never comes back. Random folders, items,
    /// pauses and clocks; with the app never reopened after pausing, every enabled
    /// repeating item must ring at its first post-pause occurrence and never during
    /// the pause.
    func testRandomPausesAlwaysComeBack() {
        var rng = SeededRNG(42)
        for round in 0..<500 {
            let start = at(2026, 1, 1).addingTimeInterval(Double.random(in: 0...(400 * 86_400), using: &rng))
            var folder = Folder(name: "F")
            let pauseDays = Int.random(in: 1...60, using: &rng)
            folder.pausedUntil = ny.startOfDay(for: start.addingTimeInterval(Double(pauseDays) * 86_400))
            var days = Weekdays(rawValue: UInt8.random(in: 1...0x7F, using: &rng))
            if days.isEmpty { days = .all }
            let i = item(folder: folder, kind: Bool.random(using: &rng) ? .task : .alarm,
                         Int.random(in: 0...23, using: &rng), Int.random(in: 0...59, using: &rng),
                         rec: .weekly(days), miss: MissLevel.allCases.randomElement(using: &rng)!, created: start)
            var s = Settings()
            s.resumeLookaheadDays = Int.random(in: 1...14, using: &rng)

            let p = plan([i], folders: [folder], settings: s, now: start)
            let pauseEnd = folder.pausedUntil!
            let firstAfter = i.firstOccurrence(atOrAfter: pauseEnd, calendar: ny)!
            let rings = fireTimes(p, from: start, to: firstAfter.addingTimeInterval(1))
            XCTAssertEqual(rings.first, firstAfter, "round \(round): first post-pause ring missing")
            XCTAssertTrue(rings.allSatisfy { $0 >= pauseEnd }, "round \(round): rang during pause")
            XCTAssertTrue(p.dropped.isEmpty, "round \(round)")
        }
    }

    /// Paused, then the app is never opened again: every occurrence in the lookahead
    /// window after the pause must already be booked.
    func testWholeLookaheadWindowBookedAtPauseTime() {
        for days in [Weekdays.all, .weekdays, [.saturday, .sunday], .wednesday] {
            var folder = work
            folder.pause(untilDay: LocalDate(year: 2027, month: 1, day: 2), calendar: ny)
            let i = item(folder: folder, 7, 30, rec: .weekly(days))
            let p = plan([i], folders: [folder])
            let end = ny.date(byAdding: .day, value: 7, to: at(2027, 1, 2))!
            XCTAssertEqual(fireTimes(p, from: now, to: end),
                           i.occurrences(from: at(2027, 1, 2), to: end, calendar: ny), "\(days)")
        }
    }

    // MARK: 🔴 re-rings

    func testHighTaskBooksReRingsBeforeItRings() {
        let t = item(kind: .task, 9, 0, rec: .once(LocalDate(year: 2026, month: 12, day: 21)), miss: .high)
        let p = plan([t])
        XCTAssertEqual(fireTimes(p, from: now, to: .distantFuture),
                       [at(2026, 12, 21, 9), at(2026, 12, 21, 13), at(2026, 12, 21, 17), at(2026, 12, 21, 21)])
    }

    func testHighTaskKeepsReRingingUntilDone() {
        var t = item(kind: .task, 9, 0, rec: .once(LocalDate(year: 2026, month: 12, day: 21)), miss: .high)
        let later = at(2026, 12, 21, 14) // missed the 9:00 and 13:00
        XCTAssertEqual(fireTimes(plan([t], now: later), from: later, to: .distantFuture),
                       [at(2026, 12, 21, 17), at(2026, 12, 21, 21), at(2026, 12, 22, 1)])
        t.markDone(now: later, calendar: ny)
        XCTAssertTrue(plan([t], now: later).alerts.isEmpty, "done stops everything")
    }

    func testReRingIntervalIsUserSettable() {
        let t = item(kind: .task, 9, 0, rec: .once(LocalDate(year: 2026, month: 12, day: 21)), miss: .high)
        var s = Settings(); s.reRingHours = 2; s.reRingLookahead = 2
        XCTAssertEqual(fireTimes(plan([t], settings: s), from: now, to: .distantFuture),
                       [at(2026, 12, 21, 9), at(2026, 12, 21, 11), at(2026, 12, 21, 13)])
    }

    func testRepeatingHighTaskReRingsStopAtNextOccurrence() {
        let t = item(kind: .task, 9, 0, rec: .daily, miss: .high)
        var s = Settings(); s.reRingHours = 15; s.reRingLookahead = 5
        let later = at(2026, 12, 21, 10) // today's 9:00 rang, not done
        let rings = fireTimes(plan([t], settings: s, now: later), from: later, to: at(2026, 12, 23))
        // Today's 9:00 re-rings at 0:00; its next one (15:00 tomorrow) is replaced by
        // tomorrow's 9:00, whose own first re-ring (0:00 on the 23rd) is outside the window.
        XCTAssertEqual(rings, [at(2026, 12, 22, 0), at(2026, 12, 22, 9)])
        XCTAssertFalse(fireTimes(plan([t], settings: s, now: later), from: later, to: .distantFuture)
            .contains(at(2026, 12, 22, 15)), "superseded re-ring must not be booked")
    }

    func testNewItemDoesNotReRingForOccurrencesBeforeItExisted() {
        let t = item(kind: .task, 7, 0, rec: .daily, miss: .high, created: now) // 7:00 already passed today
        let rings = fireTimes(plan([t]), from: now, to: at(2026, 12, 22, 8))
        XCTAssertEqual(rings.first, at(2026, 12, 22, 7), "no catch-up re-rings for this morning")
    }

    func testMediumTaskAndHighAlarmDoNotReRing() {
        let a = item("a", kind: .task, rec: .once(LocalDate(year: 2026, month: 12, day: 21)), miss: .medium)
        let b = item("b", kind: .alarm, rec: .once(LocalDate(year: 2026, month: 12, day: 21)), miss: .high)
        XCTAssertEqual(plan([a, b]).alerts.count, 2)
    }

    func testReRingsWaitOutAPause() {
        var folder = work
        folder.pausedUntil = at(2026, 12, 21, 18)
        let t = item(folder: folder, kind: .task, 9, 0, rec: .once(LocalDate(year: 2026, month: 12, day: 21)),
                     miss: .high, created: at(2026, 12, 1))
        let later = at(2026, 12, 21, 10)
        let rings = fireTimes(plan([t], folders: [folder], now: later), from: later, to: .distantFuture)
        XCTAssertEqual(rings, [at(2026, 12, 21, 21), at(2026, 12, 22, 1), at(2026, 12, 22, 5)])
    }

    // MARK: Re-remind actions

    func testReRemindActions() {
        var a = item(rec: .once(LocalDate(year: 2026, month: 12, day: 21)))
        let ring = at(2026, 12, 21, 9)
        a.remindAgain(inHours: 4, now: ring)
        a.remindTomorrowSameTime(ringTime: ring, calendar: ny)
        XCTAssertEqual(fireTimes(plan([a], now: at(2026, 12, 21, 9, 1)), from: ring, to: .distantFuture),
                       [at(2026, 12, 21, 13), at(2026, 12, 22, 9)])
    }

    func testDailyUntilDone() {
        var a = item(rec: .once(LocalDate(year: 2026, month: 12, day: 21)), miss: .low)
        a.remindDailyUntilDone()
        let later = at(2026, 12, 21, 10)
        XCTAssertEqual(fireTimes(plan([a], now: later), from: later, to: .distantFuture),
                       [at(2026, 12, 22, 9), at(2026, 12, 23, 9), at(2026, 12, 24, 9)])
        XCTAssertTrue(plan([a], now: later).alerts.allSatisfy { $0.channel == .notification })
        a.markDone(now: later, calendar: ny)
        XCTAssertTrue(plan([a], now: later).alerts.isEmpty)
    }

    func testMarkingOneOffDoneEarlyCancelsIt() {
        var a = item(kind: .task, rec: .once(LocalDate(year: 2026, month: 12, day: 24)), miss: .high)
        a.markDone(now: now, calendar: ny)
        XCTAssertTrue(plan([a]).alerts.isEmpty)
    }

    // MARK: Time zones and DST

    func testDSTSpringForwardKeepsWallClockTime() {
        // US DST starts Sun 2027-03-14.
        var t = item(kind: .alarm, 9, 0, rec: .once(LocalDate(year: 2027, month: 3, day: 13)))
        t.remindTomorrowSameTime(ringTime: at(2027, 3, 13, 9), calendar: ny)
        let p = plan([t], now: at(2027, 3, 13, 8))
        XCTAssertEqual(fireTimes(p, from: at(2027, 3, 13), to: .distantFuture), [at(2027, 3, 13, 9), at(2027, 3, 14, 9)])
        XCTAssertEqual(ny.component(.hour, from: at(2027, 3, 14, 9)), 9)
    }

    func testDailyAlarmAcrossDSTStaysAtNine() {
        let d = item("d", 9, 0, rec: .daily)
        let occ = d.occurrences(from: at(2027, 3, 12), to: at(2027, 3, 17), calendar: ny)
        XCTAssertEqual(occ.map { ny.component(.hour, from: $0) }, [9, 9, 9, 9, 9])
    }

    func testTimeZoneChangeKeepsLocalTime() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let i = item(rec: .once(LocalDate(year: 2026, month: 12, day: 24)))
        let p = Planner(calendar: tokyo).plan(Snapshot(folders: [work], items: [i]), now: now)
        XCTAssertEqual(p.alerts.first?.nextFire, at(2026, 12, 24, 9, 0, tokyo), "9:00 in the new zone")
    }

    // MARK: System limits

    func testOverLimitKeepsSoonestAndReportsDropped() {
        var s = Settings(); s.maxAlarmKitAlarms = 3
        let items = (1...5).map { item("i\($0)", 9 + $0, 0, rec: .once(LocalDate(year: 2026, month: 12, day: 21))) }
        let p = plan(items, settings: s)
        XCTAssertEqual(p.alerts.map(\.title), ["i1", "i2", "i3"])
        XCTAssertEqual(p.dropped.map(\.title), ["i4", "i5"])
    }

    func testRepeatingNotificationCostsOneSlotPerWeekday() {
        var s = Settings(); s.maxNotifications = 10
        let p = plan([item("a", miss: .low), item("b", 10, 0, miss: .low)], settings: s) // 7 + 7
        XCTAssertEqual(p.alerts.count, 1)
        XCTAssertEqual(p.dropped.count, 1)
    }

    func testIDsAreStableAndChangeWithContent() {
        let i = item()
        XCTAssertEqual(plan([i]).alerts.map(\.id), plan([i]).alerts.map(\.id))
        var renamed = i; renamed.title = "Standup!"
        XCTAssertNotEqual(plan([i]).alerts.map(\.id), plan([renamed]).alerts.map(\.id))
        var moved = i; moved.time = LocalTime(hour: 9, minute: 5)
        XCTAssertNotEqual(plan([i]).alerts.map(\.id), plan([moved]).alerts.map(\.id))
    }
}
