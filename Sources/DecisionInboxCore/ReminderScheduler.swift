import Foundation

public final class ReminderScheduler {
    public var onRemind: ((DecisionItem, String) -> Void)?
    public var onDigest: (([DecisionItem], String) -> Void)?
    public var onError: ((Error) -> Void)?
    public private(set) var pendingDigestAfterDND = false

    private let store: InboxStore
    private let settingsProvider: () -> AppSettings
    private var timer: Timer?
    private var digestDay: Date?
    private var sent = Set<String>()

    public init(store: InboxStore, settingsProvider: @escaping () -> AppSettings) {
        self.store = store
        self.settingsProvider = settingsProvider
    }

    public convenience init(store: InboxStore, settings: AppSettings = AppSettings()) {
        self.init(store: store) { settings }
    }

    public static func shouldSuppressPopup(for item: DecisionItem, frontmostBundleId: String?, settings: AppSettings) -> Bool {
        guard settings.suppressWhenSourceFocused, let frontmostBundleId else { return false }
        if item.source.isDingTalk { return frontmostBundleId == "com.alibaba.DingTalkMac" }
        switch item.source {
        case .agyDesktop: return frontmostBundleId == "com.google.antigravity"
        case .agyCLI: return frontmostBundleId == item.jump.bundleId
        default: return false
        }
    }

    public func start(interval: TimeInterval = 15) {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit { stop() }

    public func tick(now: Date = Date()) {
        do { try process(now, settingsProvider()) }
        catch {
            if let onError { onError(error) }
            else { NSLog("DecisionInbox reminders: %@", error.localizedDescription) }
        }
    }

    private func process(_ now: Date, _ settings: AppSettings) throws {
        let woken = try store.wakeExpiredSnoozed(now: now)
        if let until = settings.dndUntil, until > now {
            pendingDigestAfterDND = true
            return
        }
        let pending = try store.listItems(filter: InboxFilter(status: .pending))
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)
        if day != digestDay {
            sent.removeAll()
            digestDay = day
        }
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let slots = settings.dailyDigestTimes.filter { slot in
            let parts = slot.split(separator: ":")
            guard !sent.contains(slot), parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
                  (0..<24).contains(h), (0..<60).contains(m) else { return false }
            return (0...4).contains(minute - h * 60 - m)
        }
        if pendingDigestAfterDND {
            pendingDigestAfterDND = false
            if !pending.isEmpty {
                sent.formUnion(slots)
                onDigest?(pending, "dnd_ended")
                for item in pending where item.priority != .p2 { try store.markReminded(id: item.id, at: now) }
            }
            return
        }

        let wokenIDs = Set(woken.map(\.id))
        for item in pending {
            let reason: String
            if wokenIDs.contains(item.id) {
                reason = "snooze_expired"
            } else {
                guard item.priority != .p2 else { continue }
                let urgent = item.priority == .p0
                let interval = Double(urgent ? settings.p0NudgeMinutes : settings.p1NudgeMinutes) * 60
                let reference = max(item.createdAt, item.lastRemindedAt ?? item.createdAt)
                guard now.timeIntervalSince(reference) >= interval else { continue }
                reason = urgent ? "nudge_p0" : "nudge_p1"
            }
            try store.markReminded(id: item.id, at: now)
            onRemind?(item, reason)
        }
        if !pending.isEmpty {
            for slot in slots where sent.insert(slot).inserted {
                onDigest?(pending, "daily_digest:\(slot)")
            }
        }
    }
}
