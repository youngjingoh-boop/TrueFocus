import FamilyControls
import SwiftUI
import TrueFocusKit

/// "Open an app" on the focus screen: research in an app you block, for this task only.
/// It closes again when you finish, stop or switch tasks.
struct OpenAppButton: View {
    @Environment(FocusController.self) private var focus
    @State private var picking = false
    @State private var draft = FamilyActivitySelection()

    private var shield: ScreenTimeGuard { ScreenTimeGuard.shared }

    var body: some View {
        let open = shield.openedApps(in: focus.snapshot)
        if shield.canOpenApps(in: focus.snapshot) {
            Button {
                TFHaptics.tap()
                draft = open
                picking = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: open.applicationTokens.isEmpty ? "lock.open" : "lock.open.fill")
                    Text(title(open.applicationTokens.count))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(TF.Palette.nightInk2)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens a blocked app until you finish or switch tasks")
            .familyActivityPicker(headerText: "Pick the apps you need for this task, one by one.",
                                  isPresented: $picking, selection: $draft)
            .onChange(of: picking) { _, isOpen in
                if !isOpen { shield.openApps(draft, in: focus.snapshot) }
            }
        }
    }

    private func title(_ count: Int) -> String {
        switch count {
        case 0: return "Open an app for this task"
        case 1: return "1 app open for this task"
        default: return "\(count) apps open for this task"
        }
    }
}
