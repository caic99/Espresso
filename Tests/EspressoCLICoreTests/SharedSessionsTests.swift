import XCTest
@testable import EspressoCLICore

final class SharedSessionsTests: XCTestCase {
    let epoch = Date(timeIntervalSince1970: 0)

    func testDefaultStartReplacesMenuSessionAndBareStopEndsEverything() throws {
        let sessions = SharedSessions()
        sessions.start(id: "default", minutes: 30, blockLid: nil, now: epoch)
        sessions.start(id: "default", minutes: 60, blockLid: nil, now: epoch)
        XCTAssertEqual(sessions.snapshot.count, 1)
        XCTAssertEqual(sessions.snapshot.endDate, Date(timeIntervalSince1970: 3600))
        sessions.start(id: "job", minutes: nil, blockLid: nil, now: epoch)
        XCTAssertNil(sessions.snapshot.endDate)
        sessions.stop(id: nil)
        XCTAssertFalse(sessions.snapshot.isActive)
    }

    func testNamedCompletionPreservesOtherJobAndLidPolicy() throws {
        let sessions = SharedSessions()
        sessions.start(id: "one", minutes: 1, blockLid: false, now: epoch)
        sessions.start(id: "two", minutes: 2, blockLid: true, now: epoch)
        XCTAssertEqual(sessions.snapshot.blockLid, true)
        sessions.stop(id: "two")
        XCTAssertTrue(sessions.snapshot.isActive)
        XCTAssertEqual(sessions.snapshot.blockLid, false)
        XCTAssertEqual(sessions.snapshot.endDate, Date(timeIntervalSince1970: 60))
        sessions.tick(now: Date(timeIntervalSince1970: 60))
        XCTAssertFalse(sessions.snapshot.isActive)
    }

    func testOldRunCannotFinishReplacementOrRenewReplacedToken() throws {
        let sessions = SharedSessions(isOwnerAlive: { _ in true })
        let owner = ProcessIdentity(pid: 42, seconds: 1, microseconds: 0)
        try sessions.begin(id: "job", token: "old", owner: owner, now: epoch)
        XCTAssertThrowsError(try sessions.begin(id: "job", token: "duplicate", owner: owner, now: epoch))
        sessions.start(id: "job", minutes: 30, blockLid: nil, now: epoch)
        XCTAssertFalse(sessions.contains(id: "job", token: "old"))
        sessions.finish(id: "job", token: "old")
        XCTAssertTrue(sessions.snapshot.isActive)
    }

    func testDeadRunOwnerIsReapedWithoutAffectingManualSession() throws {
        var alive = true
        let sessions = SharedSessions(isOwnerAlive: { _ in alive })
        let owner = ProcessIdentity(pid: 42, seconds: 1, microseconds: 0)
        try sessions.begin(id: "job", token: "token", owner: owner, now: epoch)
        sessions.start(id: "default", minutes: 10, blockLid: nil, now: epoch)
        alive = false
        sessions.tick(now: epoch)
        XCTAssertEqual(sessions.snapshot.count, 1)
        XCTAssertFalse(sessions.contains(id: "job", token: "token"))
        XCTAssertEqual(sessions.snapshot.endDate, Date(timeIntervalSince1970: 600))
    }
}
