import XCTest
import SwiftUI
@testable import Hyperdash

@MainActor
final class AppLockTests: XCTestCase {

    func testBackgroundingRelocks() async {
        let lock = AppLock(authenticate: { _ in true })
        await lock.unlock()

        lock.handleScenePhase(.inactive)
        XCTAssertTrue(lock.isUnlocked)

        lock.handleScenePhase(.background)
        XCTAssertFalse(lock.isUnlocked)

        lock.handleScenePhase(.active)
        XCTAssertFalse(lock.isUnlocked)
    }

    func testOnUnlockRunsBeforeIsUnlockedFlipsAndSkipsOnFailure() async {
        var sawUnlockedInsideCallback: Bool?
        var lock: AppLock!
        lock = AppLock(authenticate: { _ in true }, onUnlock: {
            sawUnlockedInsideCallback = lock.isUnlocked
        })

        await lock.unlock()
        XCTAssertEqual(sawUnlockedInsideCallback, false)
        XCTAssertTrue(lock.isUnlocked)

        var calledOnFailure = false
        let failing = AppLock(authenticate: { _ in false }, onUnlock: {
            calledOnFailure = true
        })
        await failing.unlock()
        XCTAssertFalse(calledOnFailure)
        XCTAssertFalse(failing.isUnlocked)
    }
}
