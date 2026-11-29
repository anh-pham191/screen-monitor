import Foundation
import IOKit
import IOKit.pwr_mgt
import LGKit

/// Stops closing the MacBook lid from sleeping the Mac, through the IOPMrootDomain user client.
/// It needs no admin rights. It only works alongside a held PreventUserIdleSystemSleep assertion,
/// which `PowerAssertion` provides.
///
/// The call succeeds without changing the `AppleClamshellCausesSleep` registry property, so that
/// property can't confirm it worked; `isHeld` reports what was last sent successfully.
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

    /// Idempotent. Sends the setting again when the power source has changed, because plugging in
    /// or unplugging the charger can drop it on Apple Silicon. A failure leaves it not held, so
    /// the next call retries.
    func hold(onBattery: Bool) {
        state.hold(onBattery: onBattery) { open() && send(disabled: true) }
    }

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
