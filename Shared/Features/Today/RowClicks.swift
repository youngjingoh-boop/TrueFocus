#if os(macOS)
import AppKit
import SwiftUI
import TrueFocusKit

extension View {
    /// Calls `pick` on a ⌘- or ⇧-click anywhere in this row, and `plain` on any other press.
    ///
    /// A reorderable list takes the mouse press for its drag, so a SwiftUI tap gesture on the
    /// row never fires; this watches the press on its way into the window instead. Titles step
    /// aside while a pick key is held (`PickKeys`), so a pick never starts an edit.
    func onRowClick(pick: @escaping (PlanSelection.Extend) -> Void, plain: @escaping () -> Void) -> some View {
        background { RowClickArea(pick: pick, plain: plain) }
    }

    /// A button in a row, or something drawn over the plan: presses on it aren't for the row.
    func coversRows() -> some View {
        background { RowCoverArea() }
    }
}

/// The key held for picking rows: ⌘ adds or removes one, ⇧ picks a run.
///
/// Titles stop taking clicks while it's down. Ignoring the click isn't enough: a list that
/// finds a title under the press puts the cursor there a moment later, like a file name in
/// Finder, whatever the title does with the click.
@MainActor @Observable
final class PickKeys {
    static let shared = PickKeys()

    private(set) var held: PlanSelection.Extend?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resign: NSObjectProtocol?

    fileprivate func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.update(event.modifierFlags)
            return event
        }
        // Switching apps with ⌘Tab: the release goes to the other app.
        resign = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update([]) }
        }
    }

    fileprivate func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
        update([])
    }

    private func update(_ flags: NSEvent.ModifierFlags) {
        // While you type, ⇧ is for capitals.
        let isTyping = NSApp.keyWindow?.firstResponder is NSText
        let next: PlanSelection.Extend? = flags.contains(.command) ? .toggle
            : flags.contains(.shift) && !isTyping ? .range : nil
        if held != next { held = next }
    }
}

private struct RowClickArea: NSViewRepresentable {
    var pick: (PlanSelection.Extend) -> Void
    var plain: () -> Void

    func makeNSView(context: Context) -> RowClickView { RowClickView() }

    func updateNSView(_ view: RowClickView, context: Context) {
        view.pick = pick
        view.plain = plain
    }
}

private struct RowCoverArea: NSViewRepresentable {
    func makeNSView(context: Context) -> RowCoverView { RowCoverView() }
    func updateNSView(_ view: RowCoverView, context: Context) {}
}

/// Marks an area of the window for the shared monitor below; takes no clicks itself.
private class PressAreaView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func contains(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
        let point = convert(event.locationInWindow, from: nil)
        // Both: a view that doesn't clip can report more visible than its own bounds.
        return bounds.contains(point) && visibleRect.contains(point)
    }
}

private final class RowClickView: PressAreaView {
    var pick: (PlanSelection.Extend) -> Void = { _ in }
    var plain: () -> Void = {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { RowClickMonitor.shared.remove(self) } else { RowClickMonitor.shared.add(self) }
    }
}

private final class RowCoverView: PressAreaView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { RowClickMonitor.shared.covers.remove(self) } else { RowClickMonitor.shared.covers.add(self) }
    }
}

/// One listener for every row, only while there are rows on screen.
@MainActor
private final class RowClickMonitor {
    static let shared = RowClickMonitor()

    let covers = NSHashTable<RowCoverView>.weakObjects()
    private let rows = NSHashTable<RowClickView>.weakObjects()
    private var monitor: Any?

    func add(_ row: RowClickView) {
        rows.add(row)
        PickKeys.shared.start()
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, !self.covers.allObjects.contains(where: { $0.contains(event) }),
                  let row = self.rows.allObjects.first(where: { $0.contains(event) }) else { return event }
            guard let extend = PickKeys.shared.held else {
                row.plain()
                return event
            }
            // Finish any title being edited, so Esc and ⌘Z go to the plan and not the text.
            event.window?.makeFirstResponder(nil)
            row.pick(extend)
            return event
        }
    }

    func remove(_ row: RowClickView) {
        rows.remove(row)
        guard rows.allObjects.isEmpty, let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        PickKeys.shared.stop()
    }
}
#endif
