import XCTest
@testable import AlarmCore

final class SchedulerTests: XCTestCase {
    let now = at(2026, 12, 21, 8)

    func scheduler(_ backend: FakeBackend) -> AlarmScheduler {
        AlarmScheduler(backend: backend, planner: Planner(calendar: ny))
    }

    func testFirstReconcileSchedulesEverythingSecondDoesNothing() async throws {
        let backend = FakeBackend()
        let s = scheduler(backend)
        let snap = Snapshot(folders: [work], items: [item("a"), item("b", miss: .low)])
        let r1 = try await s.reconcile(snap, now: now)
        XCTAssertEqual(r1.changes.schedule.count, 2)
        let r2 = try await s.reconcile(snap, now: now)
        XCTAssertTrue(r2.changes.isEmpty, "reconcile is idempotent")
        let ak = await backend.alarmKit.count, n = await backend.notifications.count
        XCTAssertEqual([ak, n], [1, 1])
    }

    func testEditReplacesOldAlarm() async throws {
        let backend = FakeBackend()
        let s = scheduler(backend)
        var i = item()
        try await s.reconcile(Snapshot(folders: [work], items: [i]), now: now)
        let oldIDs = Set(await backend.alarmKit.keys)
        i.time = LocalTime(hour: 10, minute: 0)
        let r = try await s.reconcile(Snapshot(folders: [work], items: [i]), now: now)
        XCTAssertEqual(Set(r.changes.cancel.map(\.id)), oldIDs)
        XCTAssertEqual(r.changes.schedule.count, 1)
        let got = await backend.alarmKit.count
        XCTAssertEqual(got, 1)
    }

    func testMissLevelChangeMovesChannel() async throws {
        let backend = FakeBackend()
        let s = scheduler(backend)
        var i = item(miss: .low)
        try await s.reconcile(Snapshot(folders: [work], items: [i]), now: now)
        i.missLevel = .high
        try await s.reconcile(Snapshot(folders: [work], items: [i]), now: now)
        let ak = await backend.alarmKit.count, n = await backend.notifications.count
        XCTAssertEqual([ak, n], [1, 0])
    }

    func testPauseThenResumeRoundTrip() async throws {
        let backend = FakeBackend()
        let s = scheduler(backend)
        var folder = work
        let i = item(folder: folder)
        try await s.reconcile(Snapshot(folders: [folder], items: [i]), now: now)
        folder.pause(untilDay: LocalDate(year: 2026, month: 12, day: 24), calendar: ny)
        try await s.reconcile(Snapshot(folders: [folder], items: [i]), now: now)
        let paused = await backend.alarmKit.values
        XCTAssertTrue(paused.allSatisfy { $0.purpose == .resume })
        XCTAssertEqual(paused.map(\.nextFire).min(), at(2026, 12, 24, 9))
        // Opened again after the pause ended: back to one repeating alarm.
        try await s.reconcile(Snapshot(folders: [folder], items: [i]), now: at(2026, 12, 24, 12))
        let got = await backend.alarmKit.values.map(\.purpose)
        XCTAssertEqual(got, [.main])
    }

    func testDeletedItemIsCancelledButRingingAlarmIsLeftAlone() async throws {
        let backend = FakeBackend()
        let s = scheduler(backend)
        let ringing = UUID(), stale = UUID()
        await backend.preload(alarmKit: [ringing, stale])
        await backend.setAlerting([ringing])
        let r = try await s.reconcile(Snapshot(folders: [work], items: []), now: now)
        XCTAssertEqual(r.changes.cancel.map(\.id), [stale])
        let got = Set(await backend.alarmKit.keys)
        XCTAssertEqual(got, [ringing])
    }

    func testLimitErrorsAreReportedNotThrown() async throws {
        let backend = FakeBackend()
        await backend.setLimit(1)
        let s = scheduler(backend)
        let r = try await s.reconcile(Snapshot(folders: [work], items: [item("a"), item("b", 10, 0)]), now: now)
        XCTAssertEqual(r.failures.count, 1)
        let got = await backend.alarmKit.count
        XCTAssertEqual(got, 1)
    }
}
