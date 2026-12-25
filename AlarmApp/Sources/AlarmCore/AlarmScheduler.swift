import Foundation

/// What the system currently has scheduled for this app.
public struct ScheduledState: Sendable, Equatable {
    public var alarmKit: Set<UUID>
    public var notifications: Set<UUID>
    /// AlarmKit alarms ringing right now. Never cancelled by reconcile: an edit
    /// must not silence an alarm mid-ring.
    public var alerting: Set<UUID>

    public init(alarmKit: Set<UUID> = [], notifications: Set<UUID> = [], alerting: Set<UUID> = []) {
        self.alarmKit = alarmKit; self.notifications = notifications; self.alerting = alerting
    }
}

public struct Changes: Sendable, Equatable {
    public struct Cancel: Hashable, Sendable {
        public let id: UUID
        public let channel: Channel
    }
    public var cancel: [Cancel]
    public var schedule: [PlannedAlert]
    public var isEmpty: Bool { cancel.isEmpty && schedule.isEmpty }
}

public enum Reconciler {
    /// Set diff between what should be scheduled and what is.
    public static func diff(desired: [PlannedAlert], actual: ScheduledState) -> Changes {
        let wantAK = Set(desired.filter { $0.channel == .alarmKit }.map(\.id))
        let wantN = Set(desired.filter { $0.channel == .notification }.map(\.id))
        var cancel = actual.alarmKit.subtracting(wantAK).subtracting(actual.alerting)
            .map { Changes.Cancel(id: $0, channel: .alarmKit) }
        cancel += actual.notifications.subtracting(wantN).map { Changes.Cancel(id: $0, channel: .notification) }
        cancel.sort { $0.id.uuidString < $1.id.uuidString }
        let schedule = desired.filter { a in
            a.channel == .alarmKit ? !actual.alarmKit.contains(a.id) : !actual.notifications.contains(a.id)
        }
        return Changes(cancel: cancel, schedule: schedule)
    }
}

/// The system side: AlarmKit + UserNotifications in the app, a fake in tests.
public protocol AlertBackend: Sendable {
    func currentState() async throws -> ScheduledState
    func schedule(_ alert: PlannedAlert) async throws
    func cancel(id: UUID, channel: Channel) async throws
}

/// The single source of truth for scheduling: stored state in, system brought in line.
/// Call `reconcile` on launch, after every edit, on background refresh, and on
/// time-zone / clock changes.
public actor AlarmScheduler {
    public struct Report: Sendable {
        public var changes: Changes
        /// Wanted but over a system limit.
        public var dropped: [PlannedAlert]
        public var failures: [(id: UUID, error: String)]
    }

    private let backend: AlertBackend
    private let planner: Planner

    public init(backend: AlertBackend, planner: Planner = Planner()) {
        self.backend = backend
        self.planner = planner
    }

    @discardableResult
    public func reconcile(_ snapshot: Snapshot, now: Date = Date()) async throws -> Report {
        let plan = planner.plan(snapshot, now: now)
        let changes = Reconciler.diff(desired: plan.alerts, actual: try await backend.currentState())
        var failures: [(UUID, String)] = []
        // Cancel first so freed slots count toward the limits.
        for c in changes.cancel {
            do { try await backend.cancel(id: c.id, channel: c.channel) } catch { failures.append((c.id, "\(error)")) }
        }
        for a in changes.schedule {
            do { try await backend.schedule(a) } catch { failures.append((a.id, "\(error)")) }
        }
        return Report(changes: changes, dropped: plan.dropped, failures: failures.map { (id: $0.0, error: $0.1) })
    }
}
