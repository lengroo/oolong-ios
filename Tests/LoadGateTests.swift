import XCTest
@testable import Oolong

/// A reload asked for mid-load must run afterwards, and the load that was
/// in flight must not apply its (now stale) result.
final class LoadGateTests: XCTestCase {

    func testReloadRunsImmediatelyWhenIdle() {
        var gate = LoadGate()
        XCTAssertTrue(gate.requestReload(isLoading: false))
        XCTAssertFalse(gate.consumePendingReload())
    }

    func testReloadDuringLoadIsRemembered() {
        var gate = LoadGate()
        let inFlight = gate.generation
        XCTAssertFalse(gate.requestReload(isLoading: true))
        // The in-flight load's result is stale now.
        XCTAssertFalse(gate.isCurrent(inFlight))
        // And the reload is waiting for it to finish, exactly once.
        XCTAssertTrue(gate.consumePendingReload())
        XCTAssertFalse(gate.consumePendingReload())
    }

    func testRepeatedChangesCollapseIntoOneReload() {
        var gate = LoadGate()
        XCTAssertFalse(gate.requestReload(isLoading: true))
        XCTAssertFalse(gate.requestReload(isLoading: true))
        XCTAssertFalse(gate.requestReload(isLoading: true))
        XCTAssertTrue(gate.consumePendingReload())
        XCTAssertFalse(gate.consumePendingReload())
    }

    func testLoadAfterReloadIsCurrent() {
        var gate = LoadGate()
        _ = gate.requestReload(isLoading: true)
        XCTAssertTrue(gate.consumePendingReload())
        // The pending reload itself registers, then its load captures the
        // new generation and may apply its result.
        XCTAssertTrue(gate.requestReload(isLoading: false))
        XCTAssertTrue(gate.isCurrent(gate.generation))
    }
}
