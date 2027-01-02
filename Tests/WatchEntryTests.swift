import IOICore
import IOIWire
import XCTest
@testable import IOIApp

/// Watch entries that were logged while the watch belonged to another iPhone.
@MainActor
final class WatchEntryTests: XCTestCase {
    /// What another iPhone had the watch write for alice, then for bob.
    private func otherPhonesStamps() async throws -> (alice: String, bob: String) {
        let phone = AppDataTests.Phone()
        phone.device.ids = 500
        let model = await phone.launch()
        try await phone.signIn(model)
        let alice = try XCTUnwrap(model.watchStamp)
        try await model.signOut()
        try await phone.signIn(model, "bob")
        return (alice, try XCTUnwrap(model.watchStamp))
    }

    // Logged for alice on one iPhone. The account was then deleted on another, which the watch moved to.
    func testAnotherPhonesStampDoesNotBringAnErasedAccountBack() async throws {
        let stamps = try await otherPhonesStamps()
        let phone = AppDataTests.Phone()
        var model = await phone.launch()
        try await phone.signIn(model)
        try await model.deleteAccount()
        model = await phone.launch()
        phone.device.time += 60
        model.receive(try phone.watchEntry("a", at: phone.device.time, stamp: stamps.alice))
        XCTAssertFalse(phone.disk.files.keys.contains { $0.hasPrefix("accounts/") || $0.hasPrefix("local/") })
        // Confirmed, or the watch would send it for ever.
        XCTAssertEqual(phone.device.confirmed, ["a"])
        // Nobody has erased bob, who hasn't signed in here yet.
        model.receive(try phone.watchEntry("b", at: phone.device.time, stamp: stamps.bob))
        try await phone.signIn(model, "bob")
        XCTAssertEqual(model.entries.map(\.id.raw), ["b"])
    }

    // The server still had the account, and alice signed in to it again.
    func testAnAccountBackAfterAnEraseGetsItsEntriesFromAnotherPhone() async throws {
        let stamps = try await otherPhonesStamps()
        let phone = AppDataTests.Phone()
        let model = await phone.launch()
        try await phone.signIn(model)
        try await model.deleteAccount()
        try await phone.signIn(model)
        phone.device.time += 60
        model.receive(try phone.watchEntry("a", at: phone.device.time, stamp: stamps.alice))
        XCTAssertEqual(model.entries.map(\.id.raw), ["a"])
        try await model.signOut()
        try await phone.signIn(model, "bob")
        phone.device.time += 60
        model.receive(try phone.watchEntry("later", at: phone.device.time, stamp: stamps.alice))
        XCTAssertTrue(model.entries.isEmpty)
        try await model.signOut()
        try await phone.signIn(model)
        XCTAssertEqual(Set(model.entries.map(\.id.raw)), ["a", "later"])
    }
}
