import Foundation
import XCTest
@testable import FinderBreck

final class WindowFillTests: XCTestCase {
    func testDoubleClickFillsVisibleFrameAndTogglesBack() {
        let screen = NSRect(x: 0, y: 70, width: 1728, height: 1010)
        let original = NSRect(x: 120, y: 140, width: 1200, height: 760)

        let filled = WindowFillGeometry.nextFrame(current: original, visibleFrame: screen, savedRestore: nil)
        XCTAssertEqual(filled.target, screen)
        XCTAssertEqual(filled.updatedSavedRestore, original)

        let restored = WindowFillGeometry.nextFrame(current: filled.target, visibleFrame: screen, savedRestore: filled.updatedSavedRestore)
        XCTAssertEqual(restored.target, original)
        XCTAssertNil(restored.updatedSavedRestore)
    }

    func testRestoreClampsSavedFrameWhenScreenShrinks() {
        let smallerScreen = NSRect(x: 0, y: 50, width: 1280, height: 750)
        let hugePrior = NSRect(x: 900, y: 600, width: 1600, height: 900)

        let restored = WindowFillGeometry.nextFrame(current: smallerScreen, visibleFrame: smallerScreen, savedRestore: hugePrior)
        XCTAssertLessThanOrEqual(restored.target.width, smallerScreen.width)
        XCTAssertLessThanOrEqual(restored.target.height, smallerScreen.height)
        XCTAssertGreaterThanOrEqual(restored.target.minX, smallerScreen.minX)
        XCTAssertGreaterThanOrEqual(restored.target.minY, smallerScreen.minY)
        XCTAssertLessThanOrEqual(restored.target.maxX, smallerScreen.maxX)
        XCTAssertLessThanOrEqual(restored.target.maxY, smallerScreen.maxY)
    }

    func testRestoreFromAlreadyFilledWithoutPriorUsesCenteredDefault() {
        let screen = NSRect(x: 0, y: 70, width: 1728, height: 1010)
        let restored = WindowFillGeometry.nextFrame(current: screen, visibleFrame: screen, savedRestore: nil)
        XCTAssertLessThan(restored.target.width, screen.width)
        XCTAssertLessThan(restored.target.height, screen.height)
        XCTAssertEqual(restored.target.midX, screen.midX, accuracy: 1.0)
        XCTAssertEqual(restored.target.midY, screen.midY, accuracy: 1.0)
    }
}
