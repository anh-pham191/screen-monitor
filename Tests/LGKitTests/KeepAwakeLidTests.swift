import Testing
import Foundation
import LGKit

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func inputs(timerEnd: Date? = nil, untilStopped: Bool = false, lidRuleOn: Bool = false,
                    tooHot: Bool = false, awayFromMac: Bool = false, onBattery: Bool = false,
                    batteryPercent: Int? = nil) -> KeepAwakeInputs {
    KeepAwakeInputs(timerEnd: timerEnd, now: t0, awayFromMac: awayFromMac, awayRuleOn: true,
                    onBattery: onBattery, batteryPercent: batteryPercent, batteryThreshold: 20,
                    awaySince: t0, untilStopped: untilStopped, lidRuleOn: lidRuleOn, tooHot: tooHot)
}

// MARK: - Until stopped

@Test func untilStoppedHolds() {
    let d = KeepAwakePolicy.evaluate(inputs(untilStopped: true))
    #expect(d == KeepAwakeDecision(hold: true, reason: .untilStopped, clearTimer: false, stopped: nil))
}

@Test func untilStoppedEndsOnLowBattery() {
    let d = KeepAwakePolicy.evaluate(inputs(untilStopped: true, onBattery: true, batteryPercent: 10))
    #expect(d == KeepAwakeDecision(hold: false, reason: nil, clearTimer: true, stopped: .lowBattery(threshold: 20)))
}

@Test func untilStoppedIgnoresBatteryWhenPluggedIn() {
    let d = KeepAwakePolicy.evaluate(inputs(untilStopped: true, onBattery: false, batteryPercent: 10))
    #expect(d.hold && d.reason == .untilStopped)
}

// MARK: - Lid

@Test func lidHeldForTimerOrUntilStoppedWithRuleOn() {
    #expect(KeepAwakePolicy.evaluate(inputs(timerEnd: t0 + 60, lidRuleOn: true)).holdLid)
    #expect(KeepAwakePolicy.evaluate(inputs(untilStopped: true, lidRuleOn: true)).holdLid)
}

@Test func lidNotHeldWithRuleOff() {
    #expect(!KeepAwakePolicy.evaluate(inputs(timerEnd: t0 + 60)).holdLid)
    #expect(!KeepAwakePolicy.evaluate(inputs(untilStopped: true)).holdLid)
}

@Test func lidNotHeldByAwayRuleOrWhenIdle() {
    let away = KeepAwakePolicy.evaluate(inputs(lidRuleOn: true, awayFromMac: true))
    #expect(away.hold && away.reason == .otherInput && !away.holdLid)
    #expect(!KeepAwakePolicy.evaluate(inputs(lidRuleOn: true)).holdLid)
}

@Test func lidReleasedWhenTimerEnds() {
    let d = KeepAwakePolicy.evaluate(inputs(timerEnd: t0, lidRuleOn: true))
    #expect(d == KeepAwakeDecision(hold: false, reason: nil, clearTimer: true, stopped: .timerFinished))
}

// MARK: - Heat

@Test func tooHotEndsLidSession() {
    let stopped = KeepAwakeDecision(hold: false, reason: nil, clearTimer: true, stopped: .tooHot)
    #expect(KeepAwakePolicy.evaluate(inputs(timerEnd: t0 + 60, lidRuleOn: true, tooHot: true)) == stopped)
    #expect(KeepAwakePolicy.evaluate(inputs(untilStopped: true, lidRuleOn: true, tooHot: true)) == stopped)
}

@Test func tooHotIgnoredWithLidRuleOff() {
    let d = KeepAwakePolicy.evaluate(inputs(timerEnd: t0 + 60, tooHot: true))
    #expect(d.hold && !d.holdLid)
}

@Test func tooHotLeavesAwayRuleHolding() {
    let d = KeepAwakePolicy.evaluate(inputs(timerEnd: t0 + 60, lidRuleOn: true, tooHot: true, awayFromMac: true))
    #expect(d == KeepAwakeDecision(hold: true, reason: .otherInput, clearTimer: true, stopped: nil))
}

@Test func lowBatteryBeatsHeat() {
    let d = KeepAwakePolicy.evaluate(inputs(timerEnd: t0 + 60, lidRuleOn: true, tooHot: true,
                                            onBattery: true, batteryPercent: 5))
    #expect(d.stopped == .lowBattery(threshold: 20))
}

// MARK: - State

@Test func untilStoppedBadgeAndLabel() {
    let d = KeepAwakeDecision(hold: true, reason: .untilStopped, clearTimer: false, stopped: nil)
    #expect(KeepAwakeState.badgeText(for: d, port: nil) == "∞")
    #expect(KeepAwakeState.reasonLabel(.untilStopped) == "No limit")
}

@Test func tooHotStopIsKeptForThePanel() {
    let d = KeepAwakeDecision(hold: false, reason: nil, clearTimer: true, stopped: .tooHot)
    #expect(KeepAwakeState.nextLastStop(current: nil, decision: d) == .tooHot)
}

@Test func untilStoppedNeedsTickForBatteryAndHeat() {
    #expect(KeepAwakeState.needsTick(timerEnd: nil, awayRuleOn: false, awayFromMac: false,
                                     awaySince: nil, now: t0, untilStopped: true))
    #expect(!KeepAwakeState.needsTick(timerEnd: nil, awayRuleOn: false, awayFromMac: false,
                                      awaySince: nil, now: t0, untilStopped: false))
}

// MARK: - Lid hold bookkeeping

@Test func lidHoldFailedResendStillRestoresOnRelease() {
    var hold = LidHold(mayBeDisabled: false)
    hold.hold(onBattery: true) { true }
    hold.hold(onBattery: false) { false }
    #expect(!hold.isHeld)
    var restored = false
    hold.release { restored = true; return true }
    #expect(restored)
    #expect(!hold.mayBeDisabled)
}

@Test func lidHoldFailedFirstSendStillRestoresOnRelease() {
    var hold = LidHold(mayBeDisabled: false)
    hold.hold(onBattery: true) { false }
    var restored = false
    hold.release { restored = true; return true }
    #expect(restored)
}

@Test func lidHoldFailedRestoreRetriesOnNextRelease() {
    var hold = LidHold(mayBeDisabled: false)
    hold.hold(onBattery: true) { true }
    hold.release { false }
    #expect(hold.mayBeDisabled)
    var calls = 0
    hold.release { calls += 1; return true }
    hold.release { calls += 1; return true }
    #expect(calls == 1)
    #expect(!hold.mayBeDisabled)
}

@Test func lidHoldReleaseSendsNothingWhenNeverDisabled() {
    var hold = LidHold(mayBeDisabled: false)
    var calls = 0
    hold.release { calls += 1; return true }
    #expect(calls == 0)
}

@Test func lidHoldClearsLeftoverSettingOnFirstRelease() {
    var hold = LidHold(mayBeDisabled: true)
    var calls = 0
    hold.release { calls += 1; return true }
    hold.release { calls += 1; return true }
    #expect(calls == 1)
}

@Test func lidHoldWithinIntervalResendsOnlyWhenPowerSourceChanges() {
    var hold = LidHold(mayBeDisabled: false)
    var sends = 0
    hold.hold(onBattery: true, now: t0) { sends += 1; return true }
    hold.hold(onBattery: true, now: t0 + 1) { sends += 1; return true }
    hold.hold(onBattery: false, now: t0 + 2) { sends += 1; return true }
    #expect(sends == 2)
    #expect(hold.heldOnBattery == false)
}

// macOS's power daemon shares the lid setting and turns it off on its own (after a wake, a display
// change or a charger change), so the hold has to be sent again rather than trusted.

@Test func lidHoldResendsPeriodicallyWhileHeld() {
    var hold = LidHold(mayBeDisabled: false)
    var sends = 0
    #expect(hold.hold(onBattery: true, now: t0) { sends += 1; return true } == .first)
    #expect(hold.hold(onBattery: true, now: t0 + LidHold.resendInterval - 1) { sends += 1; return true } == nil)
    #expect(hold.hold(onBattery: true, now: t0 + LidHold.resendInterval) { sends += 1; return true } == .periodic)
    #expect(sends == 2)
}

@Test func lidHoldResendsAtOnceAfterPowerSourceChange() {
    var hold = LidHold(mayBeDisabled: false)
    hold.hold(onBattery: false, now: t0) { true }
    #expect(hold.hold(onBattery: true, now: t0 + 1) { true } == .powerChanged)
}

@Test func lidHoldResendsAtOnceAfterInvalidate() {
    var hold = LidHold(mayBeDisabled: false)
    hold.hold(onBattery: true, now: t0) { true }
    hold.invalidate()
    #expect(hold.isHeld)
    #expect(hold.hold(onBattery: true, now: t0 + 1) { true } == .refresh)
    #expect(hold.hold(onBattery: true, now: t0 + 2) { true } == nil)
}

@Test func lidHoldInvalidateWhenNotHeldDoesNothing() {
    var hold = LidHold(mayBeDisabled: false)
    hold.invalidate()
    #expect(!hold.isHeld)
    #expect(hold.hold(onBattery: true, now: t0) { true } == .first)
}

@Test func lidHoldFailedResendRetriesOnNextCall() {
    var hold = LidHold(mayBeDisabled: false)
    hold.hold(onBattery: true, now: t0) { true }
    hold.invalidate()
    #expect(hold.hold(onBattery: true, now: t0 + 1) { false } == nil)
    #expect(hold.hold(onBattery: true, now: t0 + 2) { true } != nil)
}

// MARK: - Display under a closed lid

@Test func displayAssertionDroppedOnlyWhileLidSessionHasLidClosed() {
    let lidSession = KeepAwakeDecision(hold: true, reason: .untilStopped, clearTimer: false, stopped: nil, holdLid: true)
    let plain = KeepAwakeDecision(hold: true, reason: .timer(remaining: 60), clearTimer: false, stopped: nil)
    #expect(!KeepAwakeState.holdsDisplay(lidSession, lidClosed: true))
    #expect(KeepAwakeState.holdsDisplay(lidSession, lidClosed: false))
    #expect(KeepAwakeState.holdsDisplay(plain, lidClosed: true))
    #expect(!KeepAwakeState.holdsDisplay(.idle, lidClosed: false))
}

@Test func screenCanSleepDropsDisplayButKeepsTheMacAwake() {
    let timer = KeepAwakeDecision(hold: true, reason: .timer(remaining: 60), clearTimer: false, stopped: nil)
    #expect(!KeepAwakeState.holdsDisplay(timer, lidClosed: false, screenCanSleep: true))
    #expect(KeepAwakeState.holdsDisplay(timer, lidClosed: false, screenCanSleep: false))
    #expect(timer.hold)
}

// MARK: - Heat threshold

@Test func onlyCriticalHeatCountsAsTooHot() {
    #expect(!KeepAwakePolicy.isTooHot(.nominal))
    #expect(!KeepAwakePolicy.isTooHot(.fair))
    #expect(!KeepAwakePolicy.isTooHot(.serious))
    #expect(KeepAwakePolicy.isTooHot(.critical))
}
