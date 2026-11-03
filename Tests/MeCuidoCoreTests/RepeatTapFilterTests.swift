import XCTest
@testable import MeCuidoCore

final class RepeatTapFilterTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testFirstTapIsAccepted() {
        var filter = RepeatTapFilter()
        XCTAssertTrue(filter.accepts(at: start))
    }

    func testDoubleTapIsIgnored() {
        var filter = RepeatTapFilter(interval: 1)
        XCTAssertTrue(filter.accepts(at: start))
        XCTAssertFalse(filter.accepts(at: start.addingTimeInterval(0.2)))
        XCTAssertFalse(filter.accepts(at: start.addingTimeInterval(0.99)))
    }

    func testIgnoredTapsDoNotExtendTheWait() {
        var filter = RepeatTapFilter(interval: 1)
        XCTAssertTrue(filter.accepts(at: start))
        XCTAssertFalse(filter.accepts(at: start.addingTimeInterval(0.9)))
        XCTAssertTrue(filter.accepts(at: start.addingTimeInterval(1)))
    }

    func testClockGoingBackwardsDoesNotBlock() {
        var filter = RepeatTapFilter(interval: 1)
        XCTAssertTrue(filter.accepts(at: start))
        XCTAssertTrue(filter.accepts(at: start.addingTimeInterval(-3_600)))
    }
}
