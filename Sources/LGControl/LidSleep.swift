import Foundation
import IOKit
import IOKit.pwr_mgt
import LGKit
import os

/// Stops closing the MacBook lid from sleeping the Mac, through the IOPMrootDomain user client.
/// It needs no admin rights. It only works alongside a held PreventUserIdleSystemSleep assertion,
/// which `PowerAssertion` provides.
///
/// The call succeeds without changing the `AppleClamshellCausesSleep` registry property, so that
/// property can't confirm it worked; `isHeld` reports what was last sent successfully.
///
/// powerd writes the same kernel flag (kClamshellSleepDisablePowerd) and clears it on its own after
/// a wake, a display change or a charger change, so `LidHold` sends it again on those and every few
/// seconds. If powerd clears it while the lid is already shut, the kernel sleeps at once; an app
/// can't prevent that.
final class LidSleep {
    /// True on a Mac with a lid: IOPMrootDomain only reports a clamshell state when there is one.
    static let isSupported: Bool = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString,
                                               kCFAllocatorDefault, 0)?.takeRetainedValue() != nil
    }()

    /// True while the lid is shut. Read fresh each time; the model checks it on every tick.
    static var isClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString,
                                               kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    private var connection: io_connect_t = 0
    // Starts as "may be disabled" so the first release clears a setting left by a crash or force
    // quit: closing the connection or quitting isn't known to restore lid sleep.
    private var state = LidHold(mayBeDisabled: LidSleep.isSupported)

    var isHeld: Bool { state.isHeld }

    private static let log = Logger(subsystem: "LGControl", category: "LidSleep")

    /// Call on every tick of a lid session. Sends the setting when `LidHold` says it's due; a
    /// failure leaves it not held, so the next call retries.
    func hold(onBattery: Bool, now: Date = Date()) {
        let sent = state.hold(onBattery: onBattery, now: now) { open() && send(disabled: true) }
        switch sent {
        case .periodic: Self.log.debug("Lid hold resent (periodic)")
        case let reason?: Self.log.info("Lid hold sent (\(String(describing: reason), privacy: .public))")
        case nil: break
        }
    }

    /// The setting may have been cleared by macOS (after a wake or a display change); the next
    /// `hold` sends it at once.
    func invalidate() { state.invalidate() }

    /// Restores normal lid sleep whenever it may be off, including after a failed send, then
    /// closes the connection. Safe to call when not held.
    func release() {
        state.release { open() && send(disabled: false) }
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    deinit { release() }

    private func open() -> Bool {
        if connection != 0 { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return false }
        connection = conn
        return true
    }

    private func send(disabled: Bool) -> Bool {
        guard connection != 0 else { return false }
        var value: UInt64 = disabled ? 1 : 0
        return IOConnectCallScalarMethod(connection, UInt32(kPMSetClamshellSleepState),
                                         &value, 1, nil, nil) == KERN_SUCCESS
    }
}
