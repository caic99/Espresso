import Foundation
import IOKit.pwr_mgt

/// Process-owned assertions disappear even on SIGKILL; no global power settings.
final class PowerAssertion: SleepPreventing {
    private var assertionID: IOPMAssertionID?
    private let name: String

    init(id: String) { name = "Espresso CLI session: \(id)" }

    func acquire() throws {
        guard assertionID == nil else { return }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), name as CFString, &id)
        guard result == kIOReturnSuccess else {
            throw CLIError("Could not prevent idle sleep (IOKit error \(result)).")
        }
        assertionID = id
    }

    func release() {
        if let assertionID {
            IOPMAssertionRelease(assertionID)
            self.assertionID = nil
        }
    }

    deinit { release() }
}
