import XCTest
@testable import Edison

final class PNGFileNameTests: XCTestCase {
    func testPlainNameGetsOneExtension() {
        XCTAssertEqual(PNGFileName.make(from: "Shot"), "Shot.png")
    }

    func testNameAlreadyEndingInPNGIsNotDoubled() {
        XCTAssertEqual(PNGFileName.make(from: "Shot.png"), "Shot.png")
        XCTAssertEqual(PNGFileName.make(from: "Shot.PNG"), "Shot.png")
        XCTAssertEqual(PNGFileName.make(from: "Shot.png.png"), "Shot.png")
    }

    func testSlashAndColonAreReplaced() {
        XCTAssertEqual(PNGFileName.make(from: "a/b:c"), "a-b.c.png")
    }

    func testEmptyNameFallsBack() {
        XCTAssertEqual(PNGFileName.make(from: "  "), "Edison Screenshot.png")
        XCTAssertEqual(PNGFileName.make(from: ".png"), "Edison Screenshot.png")
    }

    func testSuggestedDragNameHasNoExtension() {
        XCTAssertEqual(PNGFileName.stem(from: "Edison Screenshot 2026-12-03 13.13.50"), "Edison Screenshot 2026-12-03 13.13.50")
        XCTAssertEqual(PNGFileName.stem(from: "Shot.png"), "Shot")
        XCTAssertEqual(PNGFileName.stem(from: "  "), "Edison Screenshot")
    }
}
