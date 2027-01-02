import XCTest
@testable import TrueFocusKit

/// Off a task nothing nags you, unless you ask for it; and apps opened for a task close with it.
final class OffTaskTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let task = UUID()

    private func plan(_ mode: FlowMode, restEnd: Date? = nil, paused: Bool = false, stopped: Bool = false,
                      reminders: Bool = false) -> [Nudge] {
        NudgePlanner.plan(NudgeContext(mode: mode, modeStartedAt: t0, plannedRestEnd: restEnd,
                                       taskTitle: "Deck", nextTaskTitle: "Pricing page", openTaskCount: 3,
                                       paused: paused, stopped: stopped, tone: .savage,
                                       offTaskReminders: reminders, now: t0))
    }

    /// Finish a task, put the phone away, go to the gym: the rest runs over, and stays quiet.
    func testNothingFiresOffATask() {
        XCTAssertTrue(plan(.rest, restEnd: t0.addingTimeInterval(45)).isEmpty, "rest over")
        XCTAssertTrue(plan(.idle).isEmpty, "nothing running")
        XCTAssertTrue(plan(.idle, paused: true).isEmpty, "paused")
        XCTAssertTrue(plan(.idle, stopped: true).isEmpty, "stopped")
    }

    func testOnATaskStuckStillNudges() {
        XCTAssertEqual(plan(.think).count, 3)
    }

    func testRemindersOffATaskCanBeTurnedOn() {
        XCTAssertFalse(plan(.rest, restEnd: t0.addingTimeInterval(45), reminders: true).isEmpty)
        XCTAssertFalse(plan(.idle, reminders: true).isEmpty)
        XCTAssertFalse(plan(.idle, paused: true, reminders: true).isEmpty)
    }

    func testRemindersOffATaskAreOffByDefaultAndForSavedSettings() throws {
        XCTAssertFalse(TFSettings().offTaskReminders)
        let old = try JSONDecoder().decode(TFSettings.self, from: Data(#"{"tone":"savage"}"#.utf8))
        XCTAssertFalse(old.offTaskReminders)
        var on = TFSettings()
        on.offTaskReminders = true
        XCTAssertTrue(try JSONDecoder().decode(TFSettings.self, from: JSONEncoder().encode(on)).offTaskReminders)
    }

    func testAppsOpenedForATaskAreOpenOnlyWhileYouWorkOnIt() {
        XCTAssertTrue(LiveSnapshot(mode: .focus, taskID: task).isWorking(on: task))
        XCTAssertTrue(LiveSnapshot(mode: .think, taskID: task).isWorking(on: task))
        XCTAssertFalse(LiveSnapshot(mode: .focus, taskID: UUID()).isWorking(on: task))
        XCTAssertFalse(LiveSnapshot(mode: .idle, nextTaskID: task, pausedAt: t0).isWorking(on: task))
        XCTAssertFalse(LiveSnapshot(mode: .focus, taskID: nil).isWorking(on: nil))
    }

    func testAppsOpenedForATaskSurviveAPauseButNotTheEnd() {
        XCTAssertTrue(LiveSnapshot(mode: .focus, taskID: task).holds(task))
        XCTAssertTrue(LiveSnapshot(mode: .idle, nextTaskID: task, pausedAt: t0).holds(task), "paused on it")
        XCTAssertTrue(LiveSnapshot(mode: .rest, nextTaskID: task).holds(task), "a break from it")
        XCTAssertFalse(LiveSnapshot(mode: .rest, plannedRestEnd: t0, nextTaskID: task).holds(task), "done, resting")
        XCTAssertFalse(LiveSnapshot(mode: .idle, nextTaskID: task).holds(task), "stopped")
        XCTAssertFalse(LiveSnapshot(mode: .focus, taskID: UUID(), nextTaskID: task).holds(task), "switched")
    }
}
