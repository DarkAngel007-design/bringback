import Core
import Foundation

/// What this Mac notices about itself, once a second.
public struct GuardSample: Equatable, Sendable {
    public var isLocked: Bool
    /// Seconds since somebody last used the keyboard, the trackpad or a mouse.
    public var idle: TimeInterval
    public var hasPower: Bool
    public var isLidOpen: Bool
    /// Since the last right one. Nil if macOS does not say.
    public var wrongPasswords: Int?
    /// The phone sees and controls this Mac right now, so its fingers are not a stranger's.
    public var isPhoneInside: Bool
    /// How many keys were pressed since the Mac was started. Only the number, and never which.
    public var keys: Int

    public init(
        isLocked: Bool, idle: TimeInterval, hasPower: Bool, isLidOpen: Bool, wrongPasswords: Int?, isPhoneInside: Bool,
        keys: Int = 0
    ) {
        self.isLocked = isLocked
        self.idle = idle
        self.hasPower = hasPower
        self.isLidOpen = isLidOpen
        self.wrongPasswords = wrongPasswords
        self.isPhoneInside = isPhoneInside
        self.keys = keys
    }
}

/// Decides what is worth an alert. It only compares, so all of it can be tested without a Mac to steal.
struct Watchman {
    /// Whoever locks the Mac still has a hand on it, and may close the lid or take the charger along.
    static let leaving: TimeInterval = 10
    /// One visit is one alert, and not one for every key.
    static let visit: TimeInterval = 60
    /// Nobody needs more photos than that, and a cat may sleep on the keyboard.
    static let most = 30

    /// A password has at least four letters. A finger on the sensor, or an Apple Watch, needs no key, or one to
    /// wake the display.
    static let password = 4
    /// Nobody takes longer than this to type one.
    static let typing: TimeInterval = 60

    enum Verdict: Equatable {
        case alert(GuardAlert.What)
        /// The owner's finger has unlocked it, so whoever touched it just before was the owner, too.
        case owner
    }

    private var last: GuardSample?
    /// How many keys there were at each look, for as long as a password takes.
    private var keys: [(date: Date, count: Int)] = []
    private var quietUntil = Date.distantPast
    private var lastTouch = Date.distantPast
    private var alerts = 0

    mutating func look(at now: GuardSample, date: Date) -> Verdict? {
        defer { last = now }
        keys.removeAll { date.timeIntervalSince($0.date) > Self.typing }
        defer { keys.append((date, now.keys)) }
        guard let last else { return nil }
        guard now.isLocked else {
            guard last.isLocked, !now.isPhoneInside, !last.isPhoneInside else { return nil }
            let typed = now.keys - (keys.first?.count ?? now.keys)
            return typed < Self.password ? .owner : .alert(.unlocked)
        }
        if !last.isLocked {
            alerts = 0
            lastTouch = .distantPast
            // What was typed before it was locked is no password.
            keys = []
        }
        if !last.isLocked || now.isPhoneInside { quietUntil = date + Self.leaving }
        guard date >= quietUntil, alerts < Self.most, let what = difference(last, now, date) else { return nil }
        alerts += 1
        // A password is typed with a hand, too.
        if what == .touched || what == .wrongPassword { lastTouch = date }
        return .alert(what)
    }

    private func difference(_ last: GuardSample, _ now: GuardSample, _ date: Date) -> GuardAlert.What? {
        if let before = last.wrongPasswords, let wrong = now.wrongPasswords, wrong > before { return .wrongPassword }
        if last.hasPower, !now.hasPower { return .unplugged }
        if last.isLidOpen != now.isLidOpen { return now.isLidOpen ? .lidOpened : .lidClosed }
        return now.idle < 2 && date.timeIntervalSince(lastTouch) >= Self.visit ? .touched : nil
    }
}
