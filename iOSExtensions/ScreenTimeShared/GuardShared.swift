import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import TrueFocusKit

// Shared by the app and the Monitor, ShieldConfiguration and ShieldAction extensions.
// Everything here talks to Screen Time through named stores and the App Group, so any
// process can pick up where another left off.

extension ManagedSettingsStore.Name {
    /// Up while a focus or think segment runs (or a TrueFocus Focus filter is on).
    static let focus = Self("tf.focus")
    /// Up after the daily scroll budget is spent, for the cooldown.
    static let scrollBudget = Self("tf.scrollBudget")
    /// Up while you've turned the block on yourself, task or no task.
    static let manual = Self("tf.manual")
    /// The adult-content web filter.
    static let adultFilter = Self("tf.adultFilter")
}

extension DeviceActivityName {
    /// Repeats every day, 00:00–23:59. Its event is the first budget of the day.
    static let scrollBudget = Self("tf.scrollBudget")
    /// One-off, from the end of a cooldown to midnight: a fresh budget counted from zero.
    static let budgetRestart = Self("tf.budgetRestart")
    /// One-off: how long a boot-out lasts.
    static let cooldown = Self("tf.cooldown")
    /// One-off: a short pass to post or answer messages in a reply app.
    static let replyPass = Self("tf.replyPass")
    /// One-off: ends when a requested adult-filter turn-off takes effect.
    static let adultCoolOff = Self("tf.adultCoolOff")
}

extension DeviceActivityEvent.Name {
    static let budgetReached = Self("tf.budgetReached")
    /// The n-th "time to get out" reminder off a task, without "Lock me out": n × the limit.
    static func feedReminder(_ n: Int) -> Self { Self("tf.feedReminder.\(n)") }
    var isFeedReminder: Bool { rawValue.hasPrefix("tf.feedReminder.") }
    static let replyPassUsed = Self("tf.replyPassUsed")
    /// A couple of minutes before `budgetReached`: "Still scrolling? 2 minutes left."
    static let budgetWarning = Self("tf.budgetWarning")
    /// A minute before `replyPassUsed`.
    static let replyPassWarning = Self("tf.replyPassWarning")
}

/// What "Block apps now" covers.
enum BlockScope: String, Codable, CaseIterable {
    /// The scroll and reply apps you picked.
    case picked
    /// Every app, except the ones you always allow.
    case everything
}

/// What the guard shields and its live state, persisted in the App Group.
struct GuardConfig: Codable {
    /// Feeds you lose time in: Instagram, YouTube, TikTok, X…
    var scrollSelection = FamilyActivitySelection()
    /// Apps you still need to answer messages in. They're shielded too, but the shield
    /// offers a Post or reply pass.
    var replySelection = FamilyActivitySelection()
    /// Apps that are never shielded, even when their category is (a booking or banking app in
    /// Social or Sports, say), and even in focus.
    var allowedSelection = FamilyActivitySelection()
    /// Apps currently let through on a Post or reply pass.
    var passTokens: Set<ApplicationToken> = []
    /// When the current pass began and how long it was granted for, so a stale report from
    /// Screen Time can't close it early and a pass whose time is up always closes.
    var passStartedAt: Date?
    var passMinutes: Int?
    var passesUsed = 0
    var passesDay: Date?
    /// Mirrors of what the stores are doing, so extensions can re-apply consistently.
    var focusShieldActive = false
    /// The block you turned on yourself. Nil: off. Stays until you turn it off.
    var manualBlock: BlockScope?
    /// Apps opened for one task (research), and the task they're open for.
    var openedApps: Set<ApplicationToken> = []
    var openedForTask: UUID?
    var budgetShieldActive = false
    var budgetShieldUntil: Date?
    /// When the current boot-out began, to tell whether it crossed midnight.
    var budgetShieldSince: Date?
    /// Fingerprint of the selection and budget the daily monitor was started with.
    var monitoringSignature: String?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scrollSelection = (try? c.decodeIfPresent(FamilyActivitySelection.self, forKey: .scrollSelection)) ?? FamilyActivitySelection()
        replySelection = (try? c.decodeIfPresent(FamilyActivitySelection.self, forKey: .replySelection)) ?? FamilyActivitySelection()
        allowedSelection = (try? c.decodeIfPresent(FamilyActivitySelection.self, forKey: .allowedSelection)) ?? FamilyActivitySelection()
        passTokens = (try? c.decodeIfPresent(Set<ApplicationToken>.self, forKey: .passTokens)) ?? []
        passStartedAt = try? c.decodeIfPresent(Date.self, forKey: .passStartedAt)
        passMinutes = try? c.decodeIfPresent(Int.self, forKey: .passMinutes)
        passesUsed = (try? c.decodeIfPresent(Int.self, forKey: .passesUsed)) ?? 0
        passesDay = try? c.decodeIfPresent(Date.self, forKey: .passesDay)
        focusShieldActive = (try? c.decodeIfPresent(Bool.self, forKey: .focusShieldActive)) ?? false
        manualBlock = try? c.decodeIfPresent(BlockScope.self, forKey: .manualBlock)
        openedApps = (try? c.decodeIfPresent(Set<ApplicationToken>.self, forKey: .openedApps)) ?? []
        openedForTask = try? c.decodeIfPresent(UUID.self, forKey: .openedForTask)
        budgetShieldActive = (try? c.decodeIfPresent(Bool.self, forKey: .budgetShieldActive)) ?? false
        budgetShieldUntil = try? c.decodeIfPresent(Date.self, forKey: .budgetShieldUntil)
        budgetShieldSince = try? c.decodeIfPresent(Date.self, forKey: .budgetShieldSince)
        monitoringSignature = try? c.decodeIfPresent(String.self, forKey: .monitoringSignature)
    }

    // MARK: Derived

    /// Every app the guard shields: scroll apps plus reply apps, minus the ones you always allow.
    var shieldedApps: Set<ApplicationToken> {
        scrollSelection.applicationTokens.union(replySelection.applicationTokens).subtracting(allowedApps)
    }

    /// Apps you always allow. Category shields leave them out too.
    var allowedApps: Set<ApplicationToken> {
        allowedSelection.applicationTokens
    }

    var categories: Set<ActivityCategoryToken> {
        scrollSelection.categoryTokens
    }

    var webDomains: Set<WebDomainToken> {
        scrollSelection.webDomainTokens.union(replySelection.webDomainTokens)
    }

    var hasSelection: Bool {
        !shieldedApps.isEmpty || !categories.isEmpty || !webDomains.isEmpty
    }

    var replyApps: Set<ApplicationToken> {
        replySelection.applicationTokens
    }

    var selectionCount: Int {
        scrollSelection.applicationTokens.count + scrollSelection.categoryTokens.count + scrollSelection.webDomainTokens.count
    }

    /// Apps let through on a pass right now: none once the pass's clock-time window is over,
    /// even if the end of the pass was never reported.
    func livePassTokens(now: Date = Date()) -> Set<ApplicationToken> {
        GuardTiming.passWindowOver(startedAt: passStartedAt, pass: passMinutes ?? 1, now: now) ? [] : passTokens
    }

    /// Apps opened for the task you're working on right now. None off that task.
    func liveOpenedApps(_ snapshot: LiveSnapshot) -> Set<ApplicationToken> {
        snapshot.isWorking(on: openedForTask) ? openedApps : []
    }

    /// Whether this app's shield offers a Message pass: reply apps always; during a task,
    /// every app you picked, so business messaging never waits.
    func offersPass(_ token: ApplicationToken) -> Bool {
        isReplyApp(token) || (focusShieldActive && scrollSelection.applicationTokens.contains(token))
    }

    func isReplyApp(_ token: ApplicationToken) -> Bool {
        replySelection.applicationTokens.contains(token)
    }

    /// Effectively endless when message passes are unlimited (the default).
    static let unlimitedPasses = 999

    /// Passes left today (a TruFocus day: 4 am to 4 am).
    func passesRemaining(settings: TFSettings, now: Date = Date()) -> Int {
        if settings.messagePassesUnlimited { return GuardConfig.unlimitedPasses }
        return max(0, settings.respondPassesPerDay - GuardTiming.passesUsed(passesUsed, countedOn: passesDay, now: now))
    }

    mutating func consumePass(now: Date = Date()) {
        let today = Calendar.current.tfDayStart(for: now)
        if passesDay != today {
            passesDay = today
            passesUsed = 0
        }
        passesUsed += 1
    }

    /// Changes whenever the daily budget monitor needs restarting.
    func signature(settings: TFSettings) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let scroll = (try? encoder.encode(scrollSelection)) ?? Data()
        let reply = (try? encoder.encode(replySelection)) ?? Data()
        // "v3": reminders moved onto the daily monitor, so monitors started before it restart once.
        // The events differ with "Lock me out", so it's part of the signature.
        return "v3|\(settings.scrollBudgetMinutes)|\(settings.lockOutAtLimit)|\(GuardConfig.stableHash(scroll))|\(GuardConfig.stableHash(reply))"
    }

    /// FNV-1a. `hashValue` is seeded per launch, so it can't be persisted.
    static func stableHash(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

/// Load/save for `GuardConfig`. Each process reads fresh: the extensions and the app
/// all write to it.
enum GuardStore {
    private static let key = "tf.guard.v1"

    static func load() -> GuardConfig {
        guard let data = SharedStore.shared.defaults.data(forKey: key),
              let config = try? JSONDecoder().decode(GuardConfig.self, from: data) else {
            return GuardConfig()
        }
        return config
    }

    static func save(_ config: GuardConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        SharedStore.shared.defaults.set(data, forKey: key)
    }

    /// Read-modify-write in one step.
    @discardableResult
    static func update(_ change: (inout GuardConfig) -> Void) -> GuardConfig {
        var config = load()
        change(&config)
        save(config)
        return config
    }
}

extension Set {
    /// `nil` for an empty set — ManagedSettings treats nil as "not set".
    var tfNilIfEmpty: Set? { isEmpty ? nil : self }
}
