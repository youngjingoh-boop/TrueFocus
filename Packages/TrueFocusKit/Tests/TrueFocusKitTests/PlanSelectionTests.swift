import XCTest
@testable import TrueFocusKit

final class PlanSelectionTests: XCTestCase {
    private let ids = (0..<6).map { _ in UUID() }

    // MARK: Clicking

    func testCommandClickAddsAndRemovesOneTask() {
        var selection = PlanSelection()
        selection.click(ids[1], extend: .toggle, order: ids)
        selection.click(ids[3], extend: .toggle, order: ids)
        XCTAssertEqual(selection.ids, [ids[1], ids[3]])
        selection.click(ids[1], extend: .toggle, order: ids)
        XCTAssertEqual(selection.ids, [ids[3]])
    }

    func testShiftClickSelectsTheRunFromTheLastClick() {
        var selection = PlanSelection()
        selection.click(ids[1], extend: .toggle, order: ids)
        selection.click(ids[4], extend: .range, order: ids)
        XCTAssertEqual(selection.ids, Set(ids[1...4]))
        // Shift-clicking back up re-draws the run from the same anchor.
        selection.click(ids[0], extend: .range, order: ids)
        XCTAssertEqual(selection.ids, Set(ids[0...1]))
    }

    func testShiftClickWithNothingSelectedSelectsJustThatTask() {
        var selection = PlanSelection()
        selection.click(ids[2], extend: .range, order: ids)
        XCTAssertEqual(selection.ids, [ids[2]])
    }

    func testTasksThatAreGoneDropOutOfTheSelection() {
        var selection = PlanSelection()
        selection.click(ids[1], extend: .toggle, order: ids)
        selection.click(ids[2], extend: .toggle, order: ids)
        selection.keep(only: [ids[2], ids[5]])
        XCTAssertEqual(selection.ids, [ids[2]])
    }

    func testTheSelectionIsReadInPlanOrder() {
        var selection = PlanSelection()
        selection.click(ids[4], extend: .toggle, order: ids)
        selection.click(ids[0], extend: .toggle, order: ids)
        XCTAssertEqual(selection.ordered(in: ids), [ids[0], ids[4]])
    }

    // MARK: Dragging a group

    func testDraggingASelectedTaskCarriesTheWholeSelection() {
        let a = UUID(), b = UUID(), c = UUID()
        let rows = PlanLayout.rows([(a, .today), (b, .today), (c, .today)])
        // rows: a b c newTask(today) heading(tomorrow) newTask(tomorrow) heading(later) newTask(later)
        let source = PlanLayout.dragSource(rows, dragged: IndexSet(integer: 0), selected: [a, c])
        XCTAssertEqual(source, IndexSet([0, 2]))
        let tomorrowLine = rows.firstIndex(of: .newTask(.tomorrow))!
        let plan = PlanLayout.move(rows, fromOffsets: source, toOffset: tomorrowLine)
        XCTAssertEqual(plan.map(\.id), [b, a, c])
        XCTAssertEqual(plan.map(\.bucket), [.today, .tomorrow, .tomorrow])
    }

    func testDraggingAnUnselectedTaskMovesOnlyThatTask() {
        let a = UUID(), b = UUID(), c = UUID()
        let rows = PlanLayout.rows([(a, .today), (b, .today), (c, .today)])
        XCTAssertEqual(PlanLayout.dragSource(rows, dragged: IndexSet(integer: 1), selected: [a, c]),
                       IndexSet(integer: 1))
    }
}

final class RecordChangesTests: XCTestCase {
    func testOnlyWhatChangedIsKept() {
        let kept = UUID(), edited = UUID(), added = UUID(), removed = UUID()
        let changes = RecordChanges.diff(before: [kept: "a", edited: "b", removed: "c"],
                                         after: [kept: "a", edited: "B", added: "d"])
        XCTAssertEqual(changes.count, 3)
        XCTAssertEqual(changes[edited]?.before, "b")
        XCTAssertEqual(changes[edited]?.after, "B")
        XCTAssertEqual(changes[added]?.before, .some(nil))
        XCTAssertEqual(changes[added]?.after, "d")
        XCTAssertEqual(changes[removed]?.after, .some(nil))
        XCTAssertNil(changes[kept])
    }
}
