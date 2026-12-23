# Alarm app — AlarmCore

Scheduling brain for the alarm/reminder app (handoff: `alarm-app-handoff.md`, build-order step 2).
Plain Swift + Foundation, so it builds and is tested on Linux as well as in the iOS app.

## App identity

- Apple Developer team: Cognitive Efficiency, Inc.
- Bundle ID: `com.cognitivesingularities.alarms` (approved 2026-12-23; permanent from the first TestFlight upload)
- Display name: not decided yet

## What's here

| File | What it does |
|---|---|
| `Models.swift` | Items, folders, settings, miss levels, recurrence (value types; the app maps SwiftData to these) |
| `Occurrences.swift` | When an item rings, in wall-clock time (DST and time-zone safe) |
| `Planner.swift` | Stored state + now → everything that should be scheduled. Pure function. |
| `AlarmScheduler.swift` | Diffs the plan against what the system has, then cancels/schedules. Single source of truth. |
| `Actions.swift` | Re-remind (4 h / tomorrow / daily until done), mark done, pause/resume folder |

## Design rules encoded

- **Pause = cancel + book the comeback now.** While a folder is paused, its repeating alarm is replaced by one-off alarms for the first `resumeLookaheadDays` (default 7) after the pause, so it comes back without the app being opened. The app converts back to a repeating alarm on the next reconcile.
- **Re-rings are booked before they're needed.** iOS doesn't tell the app when an alarm is swiped away, so a 🔴 task's next few re-rings (`reRingLookahead`, default 3) always exist in advance and are cancelled only by "Mark done".
- **Alarm ids come from the alarm's content.** The same state always gives the same ids, and editing anything gives new ones, so reconcile is a simple set difference and running it twice changes nothing.
- **A ringing alarm is never cancelled by reconcile.**
- **Limits:** soonest alerts win; the rest are reported as `dropped` so the UI can warn. The AlarmKit cap (40) is a placeholder until the device spike measures the real one.

## Run the tests

```sh
swift test                                                          # macOS
docker run --rm -v "$PWD":/w -w /w swift:6.1-noble swift test       # Linux
```

34 tests, including 500 random pause scenarios checking that a paused folder always rings at its first post-pause time and never during the pause.
