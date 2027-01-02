#if WALK_BY
import Foundation
import IOICore
import IOIWire
import WalkBy
import XCTest
@testable import IOIApp

/// The Mutual mark: who sets it, how long it lasts, and that it never leaves the phone.
@MainActor
final class MutualTests: XCTestCase {
    private struct NotLogged: Error {}
    private let file = "accounts/alice/mutual"

    private func match(_ byte: UInt8, practice: Bool = false) -> Match {
        Match(id: Data(repeating: byte, count: 16), at: Date(), isPractice: practice)
    }

    private func signedIn(_ phone: AppDataTests.Phone) async throws -> AppModel {
        let app = await phone.launch()
        try await phone.signIn(app)
        return app
    }

    private func logged(_ app: AppModel) throws -> IOIID {
        guard case .logged(let entry) = app.log() else { throw NotLogged() }
        return entry.id
    }

    private func text(_ bytes: [UInt8]?) throws -> String {
        String(decoding: try XCTUnwrap(bytes), as: UTF8.self)
    }

    private func marks(_ phone: AppDataTests.Phone) throws -> Set<IOIID> {
        let bytes = try XCTUnwrap(phone.disk.files[file])
        return try XCTUnwrap(phone.coder.decode(Set<IOIID>.self, from: bytes))
    }

    func testTheMarkIsSavedInASealedFileAndReloaded() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        XCTAssertFalse(app.isMutual(id))
        // Long after Undo has gone.
        phone.device.time += 600
        XCTAssertTrue(app.setMutual(id, true))
        XCTAssertEqual(phone.disk.kinds[file], .sealed)
        XCTAssertEqual(try marks(phone), [id])
        let again = await phone.launch()
        XCTAssertTrue(again.isMutual(id))

        // Taken back after the 48 hours too.
        phone.device.time += 3 * 86400
        XCTAssertTrue(again.setMutual(id, false))
        XCTAssertFalse(again.isMutual(id))
    }

    func testAPhoneFromBeforeTheMarkStillLoads() async throws {
        let phone = AppDataTests.Phone()
        let id = try logged(try await signedIn(phone))
        XCTAssertNil(phone.disk.files[file])
        let again = await phone.launch()
        XCTAssertEqual(again.entries.map(\.id), [id])
        XCTAssertFalse(again.isMutual(id))
        XCTAssertTrue(again.setMutual(id, true))
    }

    func testAnUnsavedEntryIsSavedBeforeItsMark() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        phone.disk.full = true
        let id = try logged(app)
        XCTAssertTrue(app.sync.saveFailed)
        XCTAssertFalse(app.setMutual(id, true))
        phone.disk.full = false
        // A kill between the two leaves an entry without a mark, never a mark without its entry.
        var written: [String] = []
        phone.disk.onWrite = { written.append($0) }
        XCTAssertTrue(app.setMutual(id, true))
        phone.disk.onWrite = nil
        XCTAssertEqual(written, ["accounts/alice/state", file])
        XCTAssertFalse(app.sync.saveFailed)
    }

    func testALockedFileIsNeverWrittenOver() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let first = try logged(app)
        XCTAssertTrue(app.setMutual(first, true))
        let before = phone.disk.files[file]
        phone.device.time += 60
        let second = try logged(app)

        phone.disk.locked = [file]
        app.forgetContacts()
        XCTAssertFalse(app.isMutual(first))
        XCTAssertFalse(app.setMutual(second, true))
        XCTAssertFalse(app.setMutual(first, false))
        app.delete(first)
        await app.upload()
        XCTAssertEqual(phone.disk.files[file], before)

        // The deleted entry's mark goes at the next upload that can read the file.
        phone.disk.locked = []
        XCTAssertTrue(app.setMutual(second, true))
        await app.upload()
        XCTAssertEqual(try marks(phone), [second])
    }

    func testTheMarkGoesWithItsEntryAndWithTheAccount() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        // Undo on the logged screen and Delete on the detail screen are the same call.
        let id = try logged(app)
        XCTAssertTrue(app.setMutual(id, true))
        app.delete(id)
        XCTAssertEqual(try marks(phone), [])
        XCTAssertFalse(app.setMutual(id, true), "a deleted entry can't be marked")

        // Undone on the watch.
        phone.device.time += 60
        let at = phone.device.time
        let watched = IOIID(raw: "w1")
        app.receive(try phone.watchEntry("w1", at: at))
        XCTAssertTrue(app.setMutual(watched, true))
        app.receive(try phone.watchEntry("w1", at: at, deleted: true))
        XCTAssertEqual(try marks(phone), [])

        phone.device.time += 60
        let last = try logged(app)
        XCTAssertTrue(app.setMutual(last, true))
        try await app.deleteAccount()
        XCTAssertNil(phone.disk.files[file])
    }

    func testTheMarkIsInNothingThatIsSentOrBackedUp() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        XCTAssertTrue(app.setMutual(id, true))
        app.answer(id, approached: .yes)
        await app.postDay(app.today)
        await app.refresh()

        XCTAssertTrue(phone.backend.sent.contains { $0.hasPrefix("upsert") })
        XCTAssertFalse(phone.backend.sent.contains { $0.lowercased().contains("mutual") })
        // The entry goes between iPhone and Watch; its shared form to the server, friends and the recap.
        let entry = try XCTUnwrap(app.entries.first)
        let shared = try XCTUnwrap(entry.shared)
        let state = try XCTUnwrap(phone.disk.files["accounts/alice/state"])
        for bytes in [try phone.coder.encode(entry), try phone.coder.encode(shared), state] {
            XCTAssertFalse(try text(bytes).lowercased().contains("mutual"))
        }
    }

    func testATeenCanMarkNothingAndSeesNoMark() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        XCTAssertTrue(app.setMutual(id, true))
        phone.backend.ageBand = .teen
        await app.refresh()
        XCTAssertFalse(app.isMutual(id))
        XCTAssertFalse(app.setMutual(id, true))
        XCTAssertNil(WalkByModel(app: app, entry: id))
    }

    func testOnlySameOnBothMarksTheEntryWalkByWasOpenedFrom() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        let walk = try XCTUnwrap(WalkByModel(app: app, entry: id))
        defer { walk.stop() }
        XCTAssertFalse(walk.engine.isOn, "opening it switches nothing on")
        XCTAssertNil(walk.engine.pressUntil)

        walk.matched(match(1, practice: true))
        walk.compared(same: true)
        XCTAssertFalse(app.isMutual(id), "practice")

        walk.matched(match(2))
        XCTAssertEqual(walk.found?.canLog, false, "it is logged already")
        XCTAssertFalse(app.isMutual(id), "a match alone marks nothing")
        walk.compared(same: false)
        walk.compared(same: true)
        XCTAssertFalse(app.isMutual(id), "don't mark it")

        // Opened again from the list.
        walk.found = WalkByModel.Found(match: match(2))
        walk.compared(same: true)
        XCTAssertFalse(app.isMutual(id), "an old match")

        walk.matched(match(3))
        phone.disk.full = true
        walk.compared(same: true)
        XCTAssertFalse(app.isMutual(id))
        XCTAssertEqual(walk.found?.markFailed, true)
        phone.disk.full = false
        walk.compared(same: true)
        XCTAssertTrue(app.isMutual(id))
    }

    func testAnAnswerForAnEntrySwitchesWalkByOff() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        for entry in [id, nil] {
            let walk = try XCTUnwrap(WalkByModel(app: app, entry: entry))
            defer { walk.stop() }
            walk.confirmAdult()
            // In the background the radios never start, so iOS asks for nothing here.
            walk.isInBackground = true
            walk.send(.setOn(true))
            walk.matched(match(1))
            XCTAssertTrue(walk.engine.isOn, "the other iPhone may still be waiting to hear")
            walk.found?.entry = id
            walk.compared(same: true)
            XCTAssertEqual(walk.engine.isOn, entry == nil)
        }
    }

    func testAnAnswerLetsTheLastMessageOutBeforeSwitchingOff() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        let walk = try XCTUnwrap(WalkByModel(app: app, entry: id))
        defer { walk.stop() }
        walk.confirmAdult()
        // In the background the radios never start, so iOS asks for nothing here.
        walk.isInBackground = true
        var sending = true
        walk.isSending = { sending }
        func answer() {
            sending = true
            walk.send(.setOn(true))
            walk.matched(match(1))
            walk.compared(same: false)
        }

        answer()
        walk.beat()
        XCTAssertTrue(walk.engine.isOn, "the message is still waiting")
        sending = false
        walk.beat()
        XCTAssertFalse(walk.engine.isOn, "sent")

        answer()
        // "Don't mark it" also leaves the page, which must not start the wait again.
        walk.finish()
        XCTAssertTrue(walk.engine.isOn)
        walk.beat(at: Date() + 2)
        XCTAssertFalse(walk.engine.isOn, "never sent")

        answer()
        walk.send(.setOn(false))
        XCTAssertFalse(walk.engine.isOn, "switched off by hand")
        walk.send(.setOn(true))
        walk.beat(at: Date() + 2)
        XCTAssertTrue(walk.engine.isOn, "switched on again by hand")

        answer()
        walk.isInBackground = true
        XCTAssertFalse(walk.engine.isOn, "left the app")

        answer()
        walk.stop()
        XCTAssertFalse(walk.engine.isOn, "closed")
    }

    func testAMatchWithNoEntryMarksOnlyWhatItLogs() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let earlier = try logged(app)
        phone.device.time += 60
        let walk = try XCTUnwrap(WalkByModel(app: app))
        defer { walk.stop() }

        walk.matched(match(1))
        walk.compared(same: true)
        XCTAssertFalse(app.isMutual(earlier))
        walk.log()
        let new = try XCTUnwrap(app.entries.first?.id)
        XCTAssertNotEqual(new, earlier)
        walk.compared(same: true)
        XCTAssertTrue(app.isMutual(new))
        XCTAssertFalse(app.isMutual(earlier))
    }

    func testAPressWaitsForBluetoothAndClosingTakesItBack() async throws {
        let phone = AppDataTests.Phone()
        let app = try await signedIn(phone)
        let id = try logged(app)
        let walk = try XCTUnwrap(WalkByModel(app: app, entry: id))
        walk.confirmAdult()
        let left = walk.engine.pressesLeft(at: Date())
        // In the background the radios never start, so iOS asks for nothing here.
        walk.isInBackground = true
        walk.press()
        XCTAssertTrue(walk.engine.isOn)
        XCTAssertTrue(walk.pressWaiting)
        XCTAssertNil(walk.engine.pressUntil)
        XCTAssertEqual(walk.engine.pressesLeft(at: Date()), left, "waiting uses none up")
        walk.isInBackground = true
        XCTAssertFalse(walk.pressWaiting, "leaving the app drops it")
        walk.press()
        XCTAssertTrue(walk.pressWaiting)
        walk.stop()
        XCTAssertFalse(walk.pressWaiting)

        // The practice person needs no Bluetooth.
        walk.practiceOn = true
        walk.press()
        XCTAssertFalse(walk.pressWaiting)
        XCTAssertNotNil(walk.engine.pressUntil)
        walk.stop()
        XCTAssertNil(walk.engine.pressUntil)
        XCTAssertFalse(walk.engine.isOn)
    }
}
#endif
