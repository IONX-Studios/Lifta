import StoreKit
import StoreKitTest
import XCTest
@testable import LiftLog

/// Lifta Pro against the local StoreKit file, so no App Store account is needed.
@MainActor final class ProTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        session = try SKTestSession(configurationFileNamed: "Lifta")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }
    override func tearDown() async throws {
        session.clearTransactions()
        await ProStore.shared.refresh()
    }

    private func pro() async throws -> ProStore {
        let p = ProStore()
        await p.start()
        XCTAssertNotNil(p.product, "the StoreKit file didn't load")
        return p
    }

    func testBuyThenRestoreOnAFreshInstall() async throws {
        let p = try await pro()
        XCTAssertFalse(p.isPro)
        let problem = await p.buy()
        XCTAssertNil(problem)
        XCTAssertTrue(p.isPro)
        // A new install knows nothing until it asks the App Store.
        UserDefaults.standard.removeObject(forKey: "isPro")
        let fresh = ProStore()
        let said = await fresh.restore()
        XCTAssertTrue(fresh.isPro, said)
    }

    func testCancelledRenewalStaysProUntilItExpires() async throws {
        let p = try await pro()
        _ = await p.buy()
        let t = try XCTUnwrap(session.allTransactions().first)
        try session.disableAutoRenewForTransaction(identifier: t.identifier)
        await p.refresh()
        XCTAssertTrue(p.isPro)
        try session.expireSubscription(productIdentifier: ProStore.productID)
        await p.refresh()
        XCTAssertFalse(p.isPro)
    }

    func testRefundEndsPro() async throws {
        let p = try await pro()
        _ = await p.buy()
        let t = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: t.identifier)
        await p.refresh()
        XCTAssertFalse(p.isPro)
    }

    func testBackingOutOfThePurchaseSaysNothing() async throws {
        let p = try await pro()
        try await session.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)
        let problem = await p.buy()
        XCTAssertNil(problem)
        XCTAssertFalse(p.isPro)
        try await session.setSimulatedError(nil, forAPI: .purchase)
    }
}
