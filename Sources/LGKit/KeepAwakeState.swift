import Foundation

/// The bookkeeping the app's Keep Awake model does around `KeepAwakePolicy`, kept here so it's
/// tested: the app layer only wires these to IOKit, timers and SwiftUI.
public enum KeepAwakeState {
    public static func badgeText(for decision: KeepAwakeDecision, port: String?) -> String? {
        guard decision.hold else { return nil }
        switch decision.reason {
        case .timer(let remaining): return KeepAwakePolicy.shortText(remaining)
        case .untilStopped: return "∞"
        case .otherInput: return port ?? "Input"
        case nil: return nil
        }
    }

    /// Whether Keep Awake also keeps the screens on. Not when the user lets them sleep, and not
    /// under a closed lid during a lid session, where it would keep the built-in screen lit.
    public static func holdsDisplay(_ decision: KeepAwakeDecision, lidClosed: Bool,
                                    screenCanSleep: Bool = false) -> Bool {
        decision.hold && !screenCanSleep && !(decision.holdLid && lidClosed)
    }

    public static func reasonLabel(_ reason: KeepAwakeReason?) -> String? {
        switch reason {
        case .timer: return "Timer"
        case .untilStopped: return "No limit"
        case .otherInput: return "Other input"
        case nil: return nil
        }
    }

    /// Idle means no tick at all: nothing can change without an input switch or a setting
    /// change, and both re-evaluate on their own. Past the away cap the rule can't hold again
    /// until the input changes, so ticking on would only burn wake-ups. An until-stopped session
    /// has no end time but still ticks, so battery and heat keep being checked.
    public static func needsTick(timerEnd: Date?, awayRuleOn: Bool, awayFromMac: Bool,
                                 awaySince: Date?, now: Date, untilStopped: Bool = false) -> Bool {
        if timerEnd != nil || untilStopped { return true }
        guard awayRuleOn, awayFromMac else { return false }
        guard let since = awaySince else { return true }
        return now.timeIntervalSince(since) < KeepAwakePolicy.awayCap
    }

    /// Keeps the first moment the screen was seen away from the Mac, so the 8-hour cap counts from there.
    public static func nextAwaySince(current: Date?, awayFromMac: Bool, now: Date) -> Date? {
        guard awayFromMac else { return nil }
        return current ?? now
    }

    /// Only a battery or heat stop is worth telling the user about; a finished timer is what they asked for.
    public static func nextLastStop(current: KeepAwakeStop?, decision: KeepAwakeDecision) -> KeepAwakeStop? {
        if decision.hold { return nil }
        switch decision.stopped {
        case .lowBattery, .tooHot: return decision.stopped
        case .timerFinished, nil: return current
        }
    }
}

/// What the app knows about the lid-sleep setting it sends to the kernel. "Held" (sent and
/// confirmed under one power source) is kept apart from "may be disabled": a failed send can
/// still have taken effect, and an earlier successful send stays in force until a later one
/// undoes it, so release keeps trying to restore lid sleep until a send of it succeeds.
public struct LidHold: Equatable {
    /// Why a hold sent the setting.
    public enum Send: Equatable { case first, powerChanged, refresh, periodic }

    /// macOS's power daemon shares the setting and turns it off on its own (after a wake, a display
    /// change, a charger change), and nothing reports that. So while held it is sent again this often.
    public static let resendInterval: TimeInterval = 5

    /// The power source the setting was last confirmed under; nil means not held.
    public private(set) var heldOnBattery: Bool?
    /// True when lid sleep may be off in the kernel and has not been confirmed restored since.
    public private(set) var mayBeDisabled: Bool
    private var lastSent: Date?
    private var stale = false

    /// Pass true at launch, so the first release clears a setting left by a crash or force quit.
    public init(mayBeDisabled: Bool) {
        self.mayBeDisabled = mayBeDisabled
    }

    public var isHeld: Bool { heldOnBattery != nil }

    /// Marks a held setting as possibly cleared by macOS, so the next hold sends it at once.
    public mutating func invalidate() {
        if isHeld { stale = true }
    }

    /// Sends the setting when not yet held, when the power source has changed, after `invalidate`,
    /// or when `resendInterval` has passed. `disable` opens the connection and returns whether the
    /// send succeeded. A failure leaves it not held, so the next call retries. Returns why it sent,
    /// or nil when it didn't send or the send failed.
    @discardableResult
    public mutating func hold(onBattery: Bool, now: Date = Date(), disable: () -> Bool) -> Send? {
        let reason: Send
        if heldOnBattery == nil {
            reason = .first
        } else if heldOnBattery != onBattery {
            reason = .powerChanged
        } else if stale {
            reason = .refresh
        } else if let last = lastSent, now.timeIntervalSince(last) >= Self.resendInterval {
            reason = .periodic
        } else {
            return nil
        }
        mayBeDisabled = true
        guard disable() else {
            heldOnBattery = nil
            lastSent = nil
            stale = false
            return nil
        }
        heldOnBattery = onBattery
        lastSent = now
        stale = false
        return reason
    }

    /// Restores lid sleep when it may be off. `restore` returns whether the send succeeded; on a
    /// failure `mayBeDisabled` stays true so the next release tries again.
    public mutating func release(restore: () -> Bool) {
        heldOnBattery = nil
        lastSent = nil
        stale = false
        if mayBeDisabled, restore() { mayBeDisabled = false }
    }
}
