import Foundation

/// Tasks picked on the plan to move or act on together. ⌘-click adds or removes one task;
/// ⇧-click selects the run from the last ⌘-click.
public struct PlanSelection: Equatable, Sendable {
    public enum Extend: Sendable {
        /// ⌘-click: add or remove this task.
        case toggle
        /// ⇧-click: everything from the last clicked task to this one.
        case range
    }

    public private(set) var ids: Set<UUID> = []
    /// Where a ⇧-click run starts: the task last ⌘-clicked.
    private var anchor: UUID?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public var count: Int { ids.count }
    public func contains(_ id: UUID) -> Bool { ids.contains(id) }

    /// `order`: the tasks as the plan lists them.
    public mutating func click(_ id: UUID, extend: Extend, order: [UUID]) {
        switch extend {
        case .toggle:
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            anchor = id
        case .range:
            guard let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: id) else {
                ids = [id]
                anchor = id
                return
            }
            ids = Set(order[min(from, to)...max(from, to)])
        }
    }

    public mutating func clear() {
        ids = []
        anchor = nil
    }

    /// Drops tasks that left the plan (done, deleted, or gone through sync).
    public mutating func keep(only present: Set<UUID>) {
        ids.formIntersection(present)
        if let anchor, !present.contains(anchor) { self.anchor = nil }
    }

    /// The selected tasks, in plan order.
    public func ordered(in order: [UUID]) -> [UUID] {
        order.filter(ids.contains)
    }
}

extension PlanLayout {
    /// What a drag carries: a dragged task that's selected brings the rest of the selection
    /// with it; an unselected one moves alone.
    public static func dragSource(_ rows: [Row], dragged: IndexSet, selected: Set<UUID>) -> IndexSet {
        let draggedSelected = dragged.contains { index in
            guard rows.indices.contains(index), case .task(let id) = rows[index] else { return false }
            return selected.contains(id)
        }
        guard draggedSelected else { return dragged }
        var source = dragged
        for (index, row) in rows.enumerated() {
            if case .task(let id) = row, selected.contains(id) { source.insert(index) }
        }
        return source
    }
}

/// What one change did to a set of records, for undo: each record it touched, as it was before
/// and after. `nil` means the record didn't exist (it was added, or removed).
public enum RecordChanges {
    public struct Change<State: Equatable>: Equatable {
        public var before: State?
        public var after: State?
    }

    public static func diff<State: Equatable>(before: [UUID: State], after: [UUID: State]) -> [UUID: Change<State>] {
        var changes: [UUID: Change<State>] = [:]
        for id in Set(before.keys).union(after.keys) where before[id] != after[id] {
            changes[id] = Change(before: before[id], after: after[id])
        }
        return changes
    }
}
