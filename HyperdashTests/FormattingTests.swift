import XCTest
@testable import Hyperdash

final class FormattingTests: XCTestCase {

    func testAbbreviatedUSDShortensAxisScaleValues() {
        XCTAssertEqual(Format.abbreviatedUSD(0), "$0")
        XCTAssertEqual(Format.abbreviatedUSD(750), "$750")
        XCTAssertEqual(Format.abbreviatedUSD(1_500), "$1.5K")
        XCTAssertEqual(Format.abbreviatedUSD(25_000), "$25K")
        XCTAssertEqual(Format.abbreviatedUSD(75_000), "$75K")
        XCTAssertEqual(Format.abbreviatedUSD(1_200_000), "$1.2M")
        XCTAssertEqual(Format.abbreviatedUSD(48_000_000), "$48M")
        XCTAssertEqual(Format.abbreviatedUSD(2_400_000_000), "$2.4B")
    }

    func testAbbreviatedUSDSignsNegatives() {
        XCTAssertEqual(Format.abbreviatedUSD(-25_000), "-$25K")
        XCTAssertEqual(Format.abbreviatedUSD(-400), "-$400")
    }

    func testAbbreviatedUSDKeepsCentsOnSmallOddAmounts() {
        XCTAssertEqual(Format.abbreviatedUSD(4.25), "$4.25")
        XCTAssertEqual(Format.abbreviatedUSD(4), "$4")
    }

    func testPriceFormatsTinyValuesWithSubscriptZeroCount() {
        XCTAssertEqual(Format.price(0.00000346), "$0.0₅346")
        XCTAssertEqual(Format.price(0.000003462), "$0.0₅3462")
        XCTAssertEqual(Format.price(0.0000123), "$0.0₄123")
        XCTAssertEqual(Format.price(0.0000099999), "$0.0₄100")
        XCTAssertEqual(Format.price(0.000099999), "$0.000100")
        XCTAssertEqual(Format.price(0.000346), "$0.000346")
        XCTAssertEqual(Format.price(0.00346), "$0.00346")
        XCTAssertEqual(Format.price(0), "$0.00000")
        XCTAssertEqual(Format.signedPrice(0.00000346), "+$0.0₅346")
        XCTAssertEqual(Format.signedPrice(-0.00000346), "-$0.0₅346")
    }

    func testFundingRateFormatsSignedHourlyPercentAndAvoidsNegativeZero() {
        XCTAssertEqual(Format.fundingRate(0.0000125), "+0.00125%")
        XCTAssertEqual(Format.fundingRate(-0.000021), "-0.00210%")
        XCTAssertEqual(Format.fundingRate(0), "0.00000%")
        XCTAssertEqual(Format.fundingRate(-0.000000001), "0.00000%")
    }

    func testEditablePricePreservesTinyDecimalsWithoutScientificNotation() {
        XCTAssertEqual(Format.editablePrice(0.00000346), "0.00000346")
        XCTAssertEqual(Format.editablePrice(0.00346), "0.00346")
        XCTAssertEqual(Format.editablePrice(1900), "1900")
        XCTAssertEqual(Format.editablePrice(47269.5), "47269.5")
    }
}
