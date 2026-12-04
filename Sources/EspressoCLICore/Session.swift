import Foundation

protocol SleepPreventing: AnyObject {
    func acquire() throws
    func release()
}

/// State shared by foreground command wrappers and background hook sessions.
/// A session keeps awake until stopped, expired, or destroyed.
final class Session {
    private let assertion: SleepPreventing
    private(set) var isStopped = false
    let endDate: Date?

    init(minutes: Int?, now: Date = Date(), assertion: SleepPreventing) throws {
        self.assertion = assertion
        endDate = minutes.map { now.addingTimeInterval(Double($0) * 60) }
        try assertion.acquire()
    }

    func stop() {
        guard !isStopped else { return }
        assertion.release()
        isStopped = true
    }

    func tick(now: Date = Date()) {
        if let endDate, now >= endDate { stop() }
    }

    deinit { assertion.release() }
}
