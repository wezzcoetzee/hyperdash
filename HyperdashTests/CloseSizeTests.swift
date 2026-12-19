import XCTest
@testable import Hyperdash

/// The review promises the exact size it signs and what is left afterwards,
/// so the rounding and the fill read-back are worth pinning down.
final class CloseSizeTests: XCTestCase {

    func testPartialRoundsDownToTheSizeStep() throws {
        // 0.123 × 25% = 0.03075, which must not round up to 0.031.
        let close = try XCTUnwrap(CloseSize(positionSize: 0.123, fraction: 0.25, szDecimals: 3))
        XCTAssertEqual(close.size, 0.030, accuracy: 1e-12)
        XCTAssertEqual(close.remaining, 0.093, accuracy: 1e-12)
        XCTAssertFalse(close.closesWholePosition)
    }

    func testExactProductsDoNotFloorAStepShort() throws {
        // 0.3 × 0.5 × 10⁴ is 1499.999… in floating point.
        let close = try XCTUnwrap(CloseSize(positionSize: 0.3, fraction: 0.5, szDecimals: 4))
        XCTAssertEqual(close.size, 0.15, accuracy: 1e-12)
    }

    func testFullCloseSendsTheWholePositionAndLeavesNothing() throws {
        let close = try XCTUnwrap(CloseSize(positionSize: -1.23456, fraction: 1, szDecimals: 2))
        XCTAssertEqual(close.size, 1.23456)
        XCTAssertEqual(close.remaining, 0)
        XCTAssertTrue(close.closesWholePosition)
    }

    func testShareThatRoundsToNothingIsRejected() {
        XCTAssertNil(CloseSize(positionSize: 0.003, fraction: 0.25, szDecimals: 3))
        XCTAssertNil(CloseSize(positionSize: 1, fraction: 0, szDecimals: 3))
    }

    func testFillOutcomesFollowTheExchangeReport() throws {
        let order = try XCTUnwrap(CloseSize(positionSize: 2, fraction: 0.5, szDecimals: 3))

        let full = CloseFill(order: order, filled: 1, averagePrice: 100)
        XCTAssertEqual(full.outcome, .filled)
        XCTAssertEqual(try XCTUnwrap(full.remainingPosition), 1, accuracy: 1e-12)
        XCTAssertFalse(full.closedPosition)

        let partial = CloseFill(order: order, filled: 0.4, averagePrice: 100)
        XCTAssertEqual(partial.outcome, .partiallyFilled)
        XCTAssertEqual(try XCTUnwrap(partial.remainingPosition), 1.6, accuracy: 1e-12)

        XCTAssertEqual(CloseFill(order: order, filled: nil, averagePrice: nil).outcome, .unknown)
    }

    func testUnreadableReportsAreUnknownNotUnchanged() throws {
        let order = try XCTUnwrap(CloseSize(positionSize: 2, fraction: 0.5, szDecimals: 3))
        let unreadable: [[ActionStatus]] = [
            [],
            [.other("unrecognized status")],
            [.resting(oid: 1)],
            [.filled(oid: 1, totalSz: "0", avgPx: "0")],   // a filled status missing its fields
            [.filled(oid: 1, totalSz: "1", avgPx: "100"), .other("unrecognized status")]
        ]
        for statuses in unreadable {
            let fill = CloseFill(order: order, statuses: statuses)
            XCTAssertEqual(fill.outcome, .unknown, "\(statuses)")
            XCTAssertNil(fill.remainingPosition)
            XCTAssertFalse(fill.closedPosition)
        }

        let read = CloseFill(order: order, statuses: [.filled(oid: 1, totalSz: "0.4", avgPx: "100"),
                                                      .filled(oid: 2, totalSz: "0.6", avgPx: "110")])
        XCTAssertEqual(read.outcome, .filled)
        XCTAssertEqual(try XCTUnwrap(read.averagePrice), 106, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(read.remainingPosition), 1, accuracy: 1e-12)
    }

    func testFullFillClosesThePosition() throws {
        let order = try XCTUnwrap(CloseSize(positionSize: 2, fraction: 1, szDecimals: 3))
        XCTAssertTrue(CloseFill(order: order, filled: 2, averagePrice: 100).closedPosition)
    }
}
