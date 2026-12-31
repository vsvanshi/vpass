import Foundation
import XCTest
@testable import VPassApp

final class AutoLockTests: XCTestCase {
    private let lastActivity = Date(timeIntervalSince1970: 1_800_000_000)

    private func locks(after seconds: TimeInterval, minutes: Int) -> Bool {
        AppAuthenticator.shouldAutoLock(
            afterMinutes: minutes,
            lastActivityAt: lastActivity,
            now: lastActivity.addingTimeInterval(seconds)
        )
    }

    @MainActor
    func testDefaultStaysUnlockedForOneDay() {
        let minutes = AppAuthenticator.autoLockMinutesDefault

        XCTAssertFalse(locks(after: 24 * 60 * 60 - 1, minutes: minutes))
        XCTAssertTrue(locks(after: 24 * 60 * 60, minutes: minutes))
    }

    func testShorterChoiceStillApplies() {
        XCTAssertFalse(locks(after: 599, minutes: 10))
        XCTAssertTrue(locks(after: 600, minutes: 10))
    }

    func testNeverDoesNotLock() {
        XCTAssertFalse(locks(after: 365 * 24 * 60 * 60, minutes: 0))
    }
}
