import FamilyControls
import SwiftUI
import TrueFocusKit
import UIKit

/// The Guard tab: what gets shielded, how much scrolling is allowed, the adult filter,
/// and the few one-time switches iOS needs you to flip yourself.
struct GuardView: View {
    @Environment(FocusController.self) private var focus

    @State private var pickingScroll = false
    @State private var pickingReply = false
    @State private var pickingAllowed = false
    @State private var allowedDraft = FamilyActivitySelection()
    @State private var confirmUnlock = false
    @State private var pickingOpened = false
    @State private var openedDraft = FamilyActivitySelection()
    @State private var scrollDraft = FamilyActivitySelection()
    @State private var replyDraft = FamilyActivitySelection()
    @State private var confirmFilterOff = false
    @State private var expandedGuide: Int?

    private var shield: ScreenTimeGuard { ScreenTimeGuard.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                statusCard
                    .padding(.top, TF.Space.xl)
                if !shield.isAuthorized {
                    accessCard
                        .padding(.top, TF.Space.l)
                }
                blockSection
                shieldedSection
                budgetSection
                adultSection
                setupSection
            }
            .padding(.horizontal, TF.Space.page)
            .padding(.top, TF.Space.l)
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .tfPage()
        .familyActivityPicker(isPresented: $pickingScroll, selection: $scrollDraft)
        .onChange(of: pickingScroll) { _, isOpen in
            if !isOpen { shield.setScrollSelection(scrollDraft) }
        }
        .onChange(of: pickingReply) { _, isOpen in
            if !isOpen { shield.setReplySelection(replyDraft) }
        }
        .onChange(of: pickingAllowed) { _, isOpen in
            if !isOpen { shield.setAllowedSelection(allowedDraft) }
        }
        .confirmationDialog("Unlock your scroll apps now?", isPresented: $confirmUnlock, titleVisibility: .visible) {
            Button("Unlock now", role: .destructive) { shield.unlockEarly() }
            Button("Stay locked", role: .cancel) {}
        } message: {
            Text("It counts as one more boot-out today, and your scroll budget starts again from zero. To keep one app open for good, add it to Always allowed instead.")
        }
        .confirmationDialog("Turn off the adult filter?", isPresented: $confirmFilterOff, titleVisibility: .visible) {
            Button("Start the \(coolOffHours)-hour cool-off", role: .destructive) {
                shield.requestAdultFilterOff()
            }
            Button("Keep it on", role: .cancel) {}
        } message: {
            Text("It stays on for \(coolOffHours) hours, then turns off. You can cancel any time before then.")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: TF.Space.s) {
            Text("Guard").tfEyebrowStyle()
            Text("Cut the feed.")
                .font(.tfDisplay)
                .foregroundStyle(TF.Palette.ink)
            Text("Blocked while you work. Off a task, it's up to you.")
                .font(.body)
                .foregroundStyle(TF.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Status

    private enum Status {
        case off, up, budget(Date?), blocked(BlockScope), down
    }

    private var status: Status {
        guard shield.isAuthorized else { return .off }
        if shield.config.focusShieldActive { return .up }
        if shield.config.budgetShieldActive { return .budget(shield.config.budgetShieldUntil) }
        if let scope = shield.config.manualBlock { return .blocked(scope) }
        return .down
    }

    private var statusCard: some View {
        let snapshot = focus.snapshot
        let settings = focus.settings
        return VStack(alignment: .leading, spacing: TF.Space.l) {
            HStack(spacing: 8) {
                statusDot
                Text(statusEyebrow).tfEyebrowStyle(statusTint)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(statusHeadline)
                    .font(.tfHeadline)
                    .foregroundStyle(TF.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(statusDetail(snapshot: snapshot))
                    .font(.callout)
                    .foregroundStyle(TF.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .budget = status {
                Button("Unlock now") { confirmUnlock = true }
                    .buttonStyle(QuietButtonStyle())
            }
            Hairline()
            HStack(alignment: .top, spacing: TF.Space.l) {
                StatTile(value: "\(snapshot.bootsToday)", label: "Boot-outs")
                StatTile(value: settings.messagePassesUnlimited ? "∞" : "\(shield.passesRemaining(settings: settings))",
                         label: "Messages")
                if settings.lockOutAtLimit || settings.offTaskReminders {
                    StatTile(value: "\(settings.scrollBudgetMinutes)m", label: settings.lockOutAtLimit ? "Limit" : "Reminder")
                }
            }
        }
        .padding(TF.Space.xl)
        .tfCard(tint: shield.config.focusShieldActive ? TF.Palette.signal : nil)
    }

    @ViewBuilder
    private var statusDot: some View {
        switch status {
        case .up: ModeDot(mode: .focus)
        case .blocked: Circle().fill(TF.Palette.signal).frame(width: 8, height: 8)
        case .budget: Circle().fill(TF.Palette.alarm).frame(width: 8, height: 8)
        case .down: Circle().fill(TF.Palette.rest).frame(width: 8, height: 8)
        case .off: Circle().strokeBorder(TF.Palette.ink3, lineWidth: 1.5).frame(width: 8, height: 8)
        }
    }

    private var statusTint: Color {
        switch status {
        case .up, .blocked: return TF.Palette.signal
        case .budget: return TF.Palette.alarm
        case .down: return TF.Palette.rest
        case .off: return TF.Palette.ink2
        }
    }

    private var statusEyebrow: String {
        switch status {
        case .up: return "Shields up"
        case .blocked: return "Blocked by you"
        case .budget: return "Locked out"
        case .down: return "Shields down"
        case .off: return "Guard off"
        }
    }

    private var statusHeadline: String {
        switch status {
        case .up: return "Feeds are out of reach."
        case .blocked(let scope): return scope == .everything ? "Every app is blocked." : "Your apps are blocked."
        case .budget: return "Scroll budget spent."
        case .down: return shield.config.hasSelection ? "Your apps are open." : "Nothing to guard yet."
        case .off: return "Give TruFocus the keys."
        }
    }

    private func statusDetail(snapshot: LiveSnapshot) -> String {
        switch status {
        case .up:
            if let task = snapshot.taskTitle, snapshot.mode.isWorking {
                return "Shielded until you finish “\(task)”. They come back for your rest."
            }
            return "Your Focus is on, so the shields are too."
        case .budget(let until):
            if let until, until > Date() {
                return "Back at \(until.formatted(date: .omitted, time: .shortened)). Use the time."
            }
            return "Back shortly. Use the time."
        case .blocked:
            return "Until you turn it off below. A task doesn't change it."
        case .down:
            if shield.config.hasSelection {
                if focus.settings.lockOutAtLimit {
                    return "Open until you start a task. \(focus.settings.scrollBudgetMinutes) minutes in your feed apps, then a \(focus.settings.scrollCooldownMinutes)-minute lockout."
                }
                if focus.settings.offTaskReminders {
                    return "Open until you start a task, with a reminder after \(focus.settings.scrollBudgetMinutes) minutes in your feed apps."
                }
                return "Open until you start a task, or until you block them yourself."
            }
            return "Pick the apps that eat your day. They'll be shielded while you work."
        case .off:
            return "Screen Time access lets TruFocus shield apps and filter the web on this iPhone. Nothing leaves your device."
        }
    }

    private var accessCard: some View {
        VStack(alignment: .leading, spacing: TF.Space.m) {
            Button {
                Task { await shield.requestAuthorization() }
            } label: {
                HStack(spacing: 8) {
                    if shield.isRequesting { ProgressView().tint(TF.Palette.onSignal) }
                    Text(shield.authorization == .denied ? "Try again" : "Allow Screen Time access")
                }
            }
            .buttonStyle(PrimaryButtonStyle(tint: TF.Palette.signal, foreground: TF.Palette.onSignal))
            .disabled(shield.isRequesting)

            if let error = shield.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(TF.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Sections

    /// The switch in your hands: block off a task too, or open one app during a task.
    private var blockSection: some View {
        let config = shield.config
        return GuardSection(title: "Block",
                            footnote: "On a task the block is on by itself. This switch is for the rest of the day, on this iPhone only.") {
            GuardToggleRow(title: "Block apps now",
                           caption: "Stays on until you turn it off, task or no task.",
                           isOn: Binding(get: { shield.config.manualBlock != nil },
                                         set: { on in
                                             TFHaptics.tap()
                                             withAnimation(TF.Motion.snappy) {
                                                 shield.setBlock(on ? (shield.config.hasSelection ? .picked : .everything) : nil)
                                             }
                                         }))
                .disabled(!shield.isAuthorized)
            if config.manualBlock != nil {
                VStack(alignment: .leading, spacing: TF.Space.m) {
                    Picker("What to block", selection: Binding(get: { shield.config.manualBlock ?? .picked },
                                                               set: { shield.setBlock($0) })) {
                        Text("Apps I picked").tag(BlockScope.picked)
                        Text("Every app").tag(BlockScope.everything)
                    }
                    .pickerStyle(.segmented)
                    Text(blockNote(config))
                        .font(.footnote)
                        .foregroundStyle(TF.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, TF.Space.l)
            }
            if shield.canOpenApps(in: focus.snapshot) {
                Hairline()
                SelectionRow(
                    title: "Open for this task",
                    caption: "Researching in an app you block? Pick it here, one app at a time. It stays open until you finish, stop or switch tasks.",
                    selection: shield.openedApps(in: focus.snapshot),
                    enabled: true
                ) {
                    openedDraft = shield.openedApps(in: focus.snapshot)
                    pickingOpened = true
                }
                .familyActivityPicker(headerText: "Pick the apps you need for this task, one by one.",
                                      isPresented: $pickingOpened, selection: $openedDraft)
                .onChange(of: pickingOpened) { _, isOpen in
                    if !isOpen { shield.openApps(openedDraft, in: focus.snapshot) }
                }
            }
            Hairline()
        }
    }

    private func blockNote(_ config: GuardConfig) -> String {
        if config.manualBlock == .everything {
            return "Everything iOS lets TruFocus block, except your Always allowed apps. Add the ones you can't be without there first."
        }
        return config.hasSelection ? "Your scroll and reply apps, below." : "You haven't picked any apps yet. Choose them below."
    }

    private var shieldedSection: some View {
        GuardSection(title: "What gets shielded",
                     footnote: "Reply apps are shielded too, but their shield offers a Post or reply pass: a few minutes to post or answer DMs.") {
            SelectionRow(
                title: "Scroll apps",
                caption: "Instagram, YouTube, TikTok, X — whatever you open on autopilot. Whole categories work too.",
                selection: shield.config.scrollSelection,
                enabled: shield.isAuthorized
            ) {
                scrollDraft = shield.config.scrollSelection
                pickingScroll = true
            }
            Hairline()
            SelectionRow(
                title: "Reply apps",
                caption: "Apps you still need for messages. Pick them one by one, not by category.",
                selection: shield.config.replySelection,
                enabled: shield.isAuthorized
            ) {
                replyDraft = shield.config.replySelection
                pickingReply = true
            }
            Hairline()
            SelectionRow(
                title: "Always allowed",
                caption: "Apps you need even when their category is shielded: booking, banking, maps. Never shielded, in focus or after the budget.",
                selection: shield.config.allowedSelection,
                enabled: shield.isAuthorized
            ) {
                allowedDraft = shield.config.allowedSelection
                pickingAllowed = true
            }
            // Each picker hangs off its own view: two presentations on one view can clash.
            .familyActivityPicker(isPresented: $pickingAllowed, selection: $allowedDraft)
            Hairline()
        }
        .familyActivityPicker(isPresented: $pickingReply, selection: $replyDraft)
    }

    /// One rule, the same on iPhone, Mac and in the browser: closed on a task (with a Message
    /// button), open off a task.
    private var budgetSection: some View {
        GuardSection(title: "The rule",
                     footnote: "The same on your iPhone, Mac and browser. Pause, rest or stop and everything opens, unless you turned on Block apps now. iPhone can't see inside other apps, so off a task it can only count time in them.") {
            GuardToggleRow(title: "Close feeds on a task",
                           caption: focus.settings.instagramMessagesOnly
                               ? "Your scroll and reply apps are blocked while a task runs. Each has a Message button, except Instagram: its DMs open in Safari, without Reels."
                               : "Your scroll and reply apps are blocked while a task runs. Each one you picked has a Message button.",
                           isOn: focus.binding(\.shieldDuringFocus))
            Hairline()
            GuardToggleRow(title: "Message as often as you need",
                           caption: "No daily limit on Message passes, for business messaging.",
                           isOn: focus.binding(\.messagePassesUnlimited))
            Hairline()
            GuardStepper(title: "Message opens an app for",
                         caption: "You're told a minute before it closes again.",
                         value: focus.binding(\.respondPassMinutes), range: 1...15)
            if !focus.settings.messagePassesUnlimited {
                Hairline()
                GuardStepper(title: "Passes per day",
                             value: focus.binding(\.respondPassesPerDay), range: 0...20, unit: "passes")
            }
            Hairline()
            GuardToggleRow(title: "Reminders off a task",
                           caption: "Off: silence while no task is running. On: nudges to get back to work, and a reminder when you've been in your feed apps a while.",
                           isOn: focus.binding(\.offTaskReminders))
            Hairline()
            GuardToggleRow(title: "Lock me out off a task",
                           caption: "After a set time in your feed apps, they lock for a while.",
                           isOn: focus.binding(\.lockOutAtLimit))
            if focus.settings.offTaskReminders || focus.settings.lockOutAtLimit {
                Hairline()
                GuardStepper(title: focus.settings.lockOutAtLimit ? "Lock me out after" : "Remind me after",
                             caption: "Minutes in your feed apps, off a task.",
                             value: focus.binding(\.scrollBudgetMinutes), range: 1...120)
            }
            if focus.settings.lockOutAtLimit {
                Hairline()
                GuardStepper(title: "Lock for",
                             caption: "iOS needs at least 15 minutes.",
                             value: focus.binding(\.scrollCooldownMinutes), range: 15...120, step: 5)
            }
            Hairline()
        }
    }

    private var coolOffHours: Int { Int(focus.settings.adultFilterCoolOffHours.rounded()) }

    private var adultSection: some View {
        GuardSection(title: "Adult filter") {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                adultFilterBody(now: context.date)
            }
            Hairline()
        }
    }

    @ViewBuilder
    private func adultFilterBody(now: Date) -> some View {
        let settings = focus.settings
        let active = settings.adultFilterActive(now: now)
        let pendingOff = active && settings.adultFilterOffRequestedAt != nil

        VStack(alignment: .leading, spacing: TF.Space.m) {
            HStack(spacing: 8) {
                Circle()
                    .fill(active ? (pendingOff ? TF.Palette.alarm : TF.Palette.rest) : TF.Palette.ink3)
                    .frame(width: 8, height: 8)
                Text(active ? (pendingOff ? "On · turning off" : "On") : "Off")
                    .tfEyebrowStyle(active ? (pendingOff ? TF.Palette.alarm : TF.Palette.rest) : TF.Palette.ink2)
            }
            Text(active ? "Adult sites are blocked on this iPhone." : "Adult sites aren't filtered.")
                .font(.tfTitle)
                .foregroundStyle(TF.Palette.ink)
            Text("Covers Safari and every app that shows web pages: Apple's automatic filter plus TruFocus's own list. Turning it off waits \(coolOffHours) hours, so the decision is never made in a weak moment.")
                .font(.footnote)
                .foregroundStyle(TF.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if !shield.isAuthorized {
                Text("Needs Screen Time access.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(TF.Palette.signalText)
            } else if pendingOff, let end = settings.adultFilterOffEffectiveAt {
                Text("Turns off \(end.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(TF.Palette.ink)
                Button("Keep it on") { shield.keepAdultFilterOn() }
                    .buttonStyle(PrimaryButtonStyle(tint: TF.Palette.ink, foreground: TF.Palette.paper))
            } else if active {
                Button("Turn off…") { confirmFilterOff = true }
                    .buttonStyle(QuietButtonStyle(foreground: TF.Palette.ink2))
            } else {
                Button("Turn it back on") { shield.keepAdultFilterOn() }
                    .buttonStyle(PrimaryButtonStyle(tint: TF.Palette.ink, foreground: TF.Palette.paper))
            }
        }
        .padding(.vertical, TF.Space.l)
    }

    private var setupSection: some View {
        GuardSection(title: "Finish setup",
                     footnote: "These live in iOS Settings, so only you can flip them.") {
            guide(1,
                  title: "Turn on the Safari extension",
                  summary: "Strips Reels and Shorts, counts your swipes, boots you out of doom-scrolls.",
                  steps: [
                    "Open Settings ▸ Apps ▸ Safari ▸ Extensions.",
                    "Tap TruFocus and switch it on.",
                    "Set All Websites to Allow.",
                  ])
            Hairline()
            guide(2,
                  title: "Link your Focus",
                  summary: "One switch silences notifications on iPhone and Mac and raises the shields.",
                  steps: [
                    "Open Settings ▸ Focus ▸ Work (or make a “Deep Work” Focus).",
                    "Under Focus Filters, tap Add Filter ▸ TruFocus and turn on Deep Work shields.",
                    "Allow notifications only from TruFocus and the people who matter.",
                    "Back in Focus, turn on Share Across Devices.",
                  ])
            Hairline()
            guide(3,
                  title: "Instagram without the feed",
                  summary: "Answer DMs without falling into Reels.",
                  steps: [
                    "Instagram's app can't have Reels removed, so keep it in your scroll apps.",
                    "For messages, use instagram.com in Safari: with the extension on it opens straight to your inbox, with Reels and Explore gone.",
                    "To post or reply in the app, add Instagram as a reply app: its shield offers a Post or reply pass, and you're warned a minute before it closes.",
                  ],
                  opensSettings: false)
            Hairline()
            guide(4,
                  title: "Run ads, skip the feed",
                  summary: "Ads Manager and Business Suite stay open while Facebook and Instagram are blocked.",
                  steps: [
                    "Shield the Facebook and Instagram apps. Leave Meta Business Suite and Ads Manager out of your scroll apps.",
                    "Don't add facebook.com or instagram.com as websites here: Screen Time would block business.facebook.com with them.",
                    "In Safari the extension already closes the feeds and leaves Ads Manager, Business Suite and the Ad Library alone.",
                  ],
                  opensSettings: false)
            Hairline()
            guide(5,
                  title: "Add Apple's own adult filter",
                  summary: "A second wall that works even without TruFocus.",
                  steps: [
                    "Open Settings ▸ Screen Time ▸ Content & Privacy Restrictions and switch it on.",
                    "Tap App Store, Media, Web & Games ▸ Web Content.",
                    "Choose Limit Adult Websites.",
                  ])
            Hairline()
        }
    }

    private func guide(_ number: Int, title: String, summary: String, steps: [String], opensSettings: Bool = true) -> some View {
        GuideRow(
            number: number,
            title: title,
            summary: summary,
            steps: steps,
            actionTitle: opensSettings ? "Open Settings" : nil,
            action: opensSettings ? { openSettings() } : nil,
            expanded: Binding(
                get: { expandedGuide == number },
                set: { expandedGuide = $0 ? number : nil }
            )
        )
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
