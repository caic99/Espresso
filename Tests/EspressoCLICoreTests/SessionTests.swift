import XCTest
@testable import EspressoCLICore

private final class Assertion: SleepPreventing {
    var held = false
    var acquisitions = 0
    var fail = false
    func acquire() throws {
        if fail { throw NSError(domain: "power", code: 1) }
        held = true
        acquisitions += 1
    }
    func release() { held = false }
}

final class SessionTests: XCTestCase {
    func testStartHoldsAssertionAndStopReleasesIt() throws {
        let power = Assertion()
        let session = try Session(minutes: 30, now: Date(timeIntervalSince1970: 0), assertion: power)
        XCTAssertTrue(power.held)
        XCTAssertFalse(session.isStopped)
        XCTAssertEqual(session.endDate, Date(timeIntervalSince1970: 1800))
        session.stop()
        session.stop()
        XCTAssertFalse(power.held)
        XCTAssertTrue(session.isStopped)
        XCTAssertEqual(power.acquisitions, 1)
    }

    func testTimedSessionHoldsAssertionUntilDeadlineThenStops() throws {
        let power = Assertion()
        let session = try Session(minutes: 1, now: Date(timeIntervalSince1970: 0), assertion: power)
        session.tick(now: Date(timeIntervalSince1970: 59))
        XCTAssertFalse(session.isStopped)
        XCTAssertTrue(power.held)
        session.tick(now: Date(timeIntervalSince1970: 60))
        XCTAssertTrue(session.isStopped)
        XCTAssertFalse(power.held)
    }

    func testFailedAssertionPreventsSessionCreation() {
        let power = Assertion()
        power.fail = true
        XCTAssertThrowsError(try Session(minutes: nil, assertion: power))
        XCTAssertFalse(power.held)
    }

    func testSessionDestructionReleasesPowerAssertion() throws {
        let power = Assertion()
        var session: Session? = try Session(minutes: nil, assertion: power)
        XCTAssertFalse(session!.isStopped)
        session = nil
        XCTAssertFalse(power.held)
    }
}
