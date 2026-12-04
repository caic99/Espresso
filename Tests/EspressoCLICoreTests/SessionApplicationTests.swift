import XCTest
@testable import EspressoCLICore

final class SessionApplicationTests: XCTestCase {
    func testRepeatedStopRetriesFailedCleanupUntilPhysicalBlockIsReleased() throws {
        let sessions = SharedSessions()
        var physicallyHeld = false
        var remainingFailures = 4
        let application = SessionApplication { snapshot in
            if !snapshot.isActive && remainingFailures > 0 {
                remainingFailures -= 1
                throw CLIError("release failed")
            }
            physicallyHeld = snapshot.isActive
        }
        sessions.start(id: "default", minutes: nil, blockLid: nil)
        try application.reconcile(sessions)
        sessions.stop(id: nil)
        XCTAssertThrowsError(try application.reconcile(sessions, force: true))
        XCTAssertTrue(physicallyHeld)
        XCTAssertNotNil(application.pendingError)
        sessions.stop(id: nil)
        XCTAssertThrowsError(try application.reconcile(sessions, force: true))
        XCTAssertTrue(physicallyHeld)
        try application.reconcile(sessions, force: true)
        XCTAssertFalse(physicallyHeld)
        XCTAssertNil(application.pendingError)
    }

    func testLastForcedJobReturnsLidPolicyToMenuPreference() {
        let sessions = SharedSessions()
        sessions.start(id: "normal", minutes: nil, blockLid: nil)
        sessions.start(id: "forced", minutes: nil, blockLid: true)
        XCTAssertTrue(sessions.snapshot.shouldBlockLid(preference: false))
        sessions.stop(id: "forced")
        XCTAssertFalse(sessions.snapshot.shouldBlockLid(preference: false))
        XCTAssertTrue(sessions.snapshot.shouldBlockLid(preference: true))
        XCTAssertFalse(sessions.snapshot.shouldBlockLid(preference: true, allowed: false))
        sessions.stop(id: nil)
        XCTAssertFalse(sessions.snapshot.shouldBlockLid(preference: true))
    }
}
