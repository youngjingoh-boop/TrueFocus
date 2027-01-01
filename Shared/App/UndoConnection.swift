import SwiftUI

extension View {
    /// Hands the window's undo manager to the controller, so the changes you make to tasks
    /// (done, delete, move, rename, …) come back with ⌘Z on the Mac and shake to undo on iPhone.
    func connectsUndo() -> some View {
        modifier(UndoConnection())
    }
}

private struct UndoConnection: ViewModifier {
    @Environment(FocusController.self) private var controller
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content
            .onAppear { controller.undoManager = undoManager }
            .onChange(of: undoManager) { _, manager in controller.undoManager = manager }
    }
}
