import Foundation
import IOKit.pwr_mgt

@MainActor
final class SystemKeepAwake {
    private var assertionID: IOPMAssertionID?

    func setEnabled(_ enabled: Bool) -> Bool {
        if !enabled {
            if let assertionID {
                IOPMAssertionRelease(assertionID)
                self.assertionID = nil
            }
            return false
        }
        if assertionID != nil { return true }

        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "PaperClip Keep Awake" as CFString,
            &id
        )
        guard result == kIOReturnSuccess else { return false }
        assertionID = id
        return true
    }

    deinit {
        if let assertionID { IOPMAssertionRelease(assertionID) }
    }
}
