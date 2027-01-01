import SwiftUI
import TrueFocusKit

/// How TrueFocus paces you and talks to you. Shared by iPhone and Mac settings;
/// a platform can append its own sections with `extra`.
struct FlowSettingsView<Extra: View>: View {
    @Environment(FocusController.self) private var controller
    private let extra: Extra

    init(@ViewBuilder extra: () -> Extra) {
        self.extra = extra()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                voice
                CustomRemindersSection()
                rhythm
                SoundSettingsSection()
                scrolling
                web
                SyncSettingsSection()
                #if os(macOS)
                LoginItemSection()
                #endif
                #if os(iOS)
                AppIconSection()
                #endif
                extra
            }
            .padding(.horizontal, TF.Space.page)
            .padding(.vertical, TF.Space.xl)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .tfPage()
    }

    // MARK: Voice

    private var voice: some View {
        SettingsSection("Voice", footnote: "How hard the nudges hit when a rest runs long or you drift. Direct is the default; Savage uses strong language.") {
            HStack(spacing: 8) {
                ForEach(NudgeTone.allCases, id: \.self) { tone in
                    toneButton(tone)
                }
            }
            let sample = Copy(settings: controller.settings).restOver(level: 3, next: "Investor update")
            VStack(alignment: .leading, spacing: 3) {
                Text(sample.title).font(.tf(.headline)).foregroundStyle(TF.Palette.ink)
                Text(sample.body).font(.tf(.subheadline)).foregroundStyle(TF.Palette.ink2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: TF.Radius.control).fill(TF.Palette.surface2))
        }
    }

    private func toneButton(_ tone: NudgeTone) -> some View {
        let selected = controller.settings.tone == tone
        return Button {
            TFHaptics.tap()
            controller.updateSettings { $0.tone = tone }
        } label: {
            VStack(spacing: 2) {
                Text(tone.label).font(.system(size: TFZoom.pt(15), weight: selected ? .semibold : .regular))
                Text(tone.note)
                    .font(.tfCaption)
                    .opacity(0.7)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? TF.Palette.paper : TF.Palette.ink)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: TF.Radius.control).fill(selected ? TF.Palette.ink : TF.Palette.surface2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tone.fullLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Rhythm

    private var rhythm: some View {
        SettingsSection("Rhythm", footnote: "Rests scale with the task: a quick email earns seconds, a long build a few minutes.") {
            SliderRow(title: "Base micro-rest",
                      value: controller.binding(\.restBaseSeconds),
                      range: 10...120, step: 5,
                      format: { "\(Int($0))s" })
            ToggleRow(title: "Scale rest with task length", isOn: controller.binding(\.adaptiveRest))
            ToggleRow(title: "Start the next task when rest ends", isOn: controller.binding(\.autoContinue))
            StepperRow(title: "Stuck check-in after",
                       value: Binding(get: { Int(controller.settings.thinkNudgeMinutes) },
                                      set: { value in controller.updateSettings { $0.thinkNudgeMinutes = Double(value) } }),
                       range: 1...30, unit: "min")
            ToggleRow(title: "Check in after 75 minutes of focus", isOn: controller.binding(\.focusCheckIn))
            StepperRow(title: "Tasks you can juggle", value: controller.binding(\.juggleLimit), range: 1...Juggle.maxLimit, unit: "")
        }
    }

    // MARK: Doom-scroll

    /// The one rule for feeds, the same on iPhone, Mac and in the browser.
    private var scrolling: some View {
        SettingsSection("Feeds: one rule everywhere",
                        footnote: "On a task, Instagram, TikTok, Facebook, LinkedIn, YouTube and X close on your iPhone, Mac and browser, Reels and Shorts too. Messages stay open: DMs on the web, a Message button on iPhone. Pause, rest or stop and everything opens, Reels included.") {
            ToggleRow(title: "Close feeds on a task", isOn: controller.binding(\.shieldDuringFocus))
            ToggleRow(title: "Reminders off a task",
                      subtitle: "Off: silence while no task is running. On: nudges to get back to work, and a reminder after a while in a feed.",
                      isOn: controller.binding(\.offTaskReminders))
            ToggleRow(title: "Lock me out off a task",
                      subtitle: "After a set time in a feed you're booted out for a while.",
                      isOn: controller.binding(\.lockOutAtLimit))
            if controller.settings.offTaskReminders || controller.settings.lockOutAtLimit {
                StepperRow(title: controller.settings.lockOutAtLimit ? "Lock me out after" : "Remind me after",
                           value: controller.binding(\.scrollBudgetMinutes), range: 1...120, unit: "min")
            }
            if controller.settings.lockOutAtLimit {
                HStack(spacing: 8) {
                    preset("Gentle", .gentle)
                    preset("Standard", .standard)
                    preset("Ruthless", .ruthless)
                }
            }
        }
    }

    private func preset(_ title: String, _ config: DoomScrollConfig) -> some View {
        let selected = controller.settings.doomScroll == config
        return Button {
            TFHaptics.tap()
            controller.updateSettings { $0.doomScroll = config }
        } label: {
            VStack(spacing: 2) {
                Text(title).font(.system(size: TFZoom.pt(15), weight: selected ? .semibold : .regular))
                Text("\(config.burstStrokes) swipes/min").font(.tfCaption).opacity(0.7)
            }
            .foregroundStyle(selected ? TF.Palette.paper : TF.Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: TF.Radius.control).fill(selected ? TF.Palette.ink : TF.Palette.surface2))
        }
        .buttonStyle(.plain)
    }

    // MARK: Web

    /// On = this platform is open for work, with its feeds hidden. The same switch as the
    /// platform's Mac app under Guard ▸ Feed apps.
    private func workPlatform(_ name: String) -> Binding<Bool> {
        Binding(
            get: { controller.settings.workPlatforms.contains(name) },
            set: { on in controller.updateSettings { $0.setOpenForWork(name, on) } }
        )
    }

    private var web: some View {
        SettingsSection("Open for work on a task", footnote: "A platform you use for work stays open during tasks, on every device, with a quick check after two minutes of scrolling: working or scrolling? Reels and Shorts stay closed.") {
            ToggleRow(title: "YouTube for work",
                      subtitle: "Watch, search, channels and Studio stay open, even in focus. The home feed, suggested videos and end screens are hidden; Shorts stay gone.",
                      isOn: workPlatform("YouTube"))
            ToggleRow(title: "Instagram for work",
                      subtitle: "Profiles, posts, search and DMs stay open, even in focus. The home feed and suggestions are hidden; Reels and Explore stay gone.",
                      isOn: workPlatform("Instagram"))
            ToggleRow(title: "X for work",
                      subtitle: "Profiles, posts, search, messages and posting stay open, even in focus. The home timeline and trends are hidden.",
                      isOn: workPlatform("X"))
            ToggleRow(title: "Facebook for work",
                      subtitle: "Pages, posting, groups, Ads Manager and Messenger stay open, even in focus. Only the News Feed is hidden.",
                      isOn: workPlatform("Facebook"))
            SiteListEditor(rule: .allow)
            SiteListEditor(rule: .block)
        }
    }
}

extension FlowSettingsView where Extra == EmptyView {
    init() {
        self.extra = EmptyView()
    }
}

// MARK: - Building blocks

/// A titled settings group without the generic grouped-form look.
struct SettingsSection<Content: View>: View {
    var title: String
    var footnote: String?
    @ViewBuilder var content: Content

    init(_ title: String, footnote: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footnote = footnote
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).tfEyebrowStyle()
            VStack(alignment: .leading, spacing: 14) {
                content
            }
            if let footnote {
                Text(footnote)
                    .font(.tf(.footnote))
                    .foregroundStyle(TF.Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ToggleRow: View {
    var title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.tf(.body)).foregroundStyle(TF.Palette.ink)
                if let subtitle {
                    Text(subtitle).font(.tf(.footnote)).foregroundStyle(TF.Palette.ink2)
                }
            }
        }
        .toggleStyle(.switch)
        .tint(TF.Palette.signal)
    }
}

struct StepperRow: View {
    var title: String
    @Binding var value: Int
    var range: ClosedRange<Int>
    var unit: String

    var body: some View {
        HStack {
            Text(title).font(.tf(.body)).foregroundStyle(TF.Palette.ink)
            Spacer()
            Text(unit.isEmpty ? "\(value)" : "\(value) \(unit)")
                .font(.tf(.body).monospacedDigit())
                .foregroundStyle(TF.Palette.ink2)
                .contentTransition(.numericText())
            Stepper("", value: $value, in: range)
                .labelsHidden()
        }
    }
}

struct SliderRow: View {
    var title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.tf(.body)).foregroundStyle(TF.Palette.ink)
                Spacer()
                Text(format(value))
                    .font(.tf(.body).monospacedDigit())
                    .foregroundStyle(TF.Palette.ink2)
            }
            Slider(value: $value, in: range, step: step)
                .tint(TF.Palette.signal)
        }
    }
}

#if os(iOS)
import UIKit

/// Ember (the default) or Paper, the alternate icon from the brand kit for light Home Screens.
private struct AppIconSection: View {
    @State private var current: String? = UIApplication.shared.alternateIconName
    @State private var failed = false

    var body: some View {
        SettingsSection("App icon", footnote: failed ? "iOS didn't change the icon. Try again in a moment." : "Paper suits a light Home Screen.") {
            HStack(spacing: 14) {
                option(name: nil, title: "Ember", dark: true)
                option(name: "AppIconPaper", title: "Paper", dark: false)
            }
        }
    }

    private func option(name: String?, title: String, dark: Bool) -> some View {
        let selected = current == name
        return Button {
            guard UIApplication.shared.supportsAlternateIcons, !selected else { return }
            UIApplication.shared.setAlternateIconName(name) { error in
                Task { @MainActor in
                    failed = error != nil
                    if error == nil { current = name }
                }
            }
        } label: {
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(dark ? TF.Palette.night : Color(tfHex: 0xF4F3EE))
                    .frame(width: 64, height: 64)
                    .overlay(TFMark(size: 40, onDark: dark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(selected ? TF.Palette.signal : TF.Palette.hairline, lineWidth: selected ? 2 : 1)
                    )
                Text(title)
                    .font(.tfCaption)
                    .foregroundStyle(selected ? TF.Palette.ink : TF.Palette.ink2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) app icon")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
