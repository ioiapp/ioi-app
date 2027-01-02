import IOIBackend
import IOICore
import IOIWire
import XCTest
@testable import IOIApp

/// Coming back to the app: friends' data is not downloaded again within a minute of a full fetch.
@MainActor
final class ReturnTests: XCTestCase {
    private func signedIn(_ phone: AppDataTests.Phone) async throws -> AppModel {
        let model = await phone.launch()
        try await phone.signIn(model)
        await model.refresh()
        phone.backend.sent = []
        return model
    }

    /// How often the feed was asked for since the last look.
    private func fetches(_ phone: AppDataTests.Phone) -> Int {
        defer { phone.backend.sent = [] }
        return phone.backend.sent.filter { $0 == "feed" }.count
    }

    func testAQuickReturnDoesNotFetchFriendsAgain() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        phone.device.time += 59
        await model.refresh(returning: true)
        XCTAssertTrue(phone.backend.sent.contains("myProfile"), "the account is still checked")
        XCTAssertEqual(fetches(phone), 0)
        phone.device.time += 1
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 1)
        // The clock was set back.
        phone.device.time -= 3600
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 1)
    }

    func testPullingToRefreshAlwaysFetches() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        await model.refresh()
        XCTAssertEqual(fetches(phone), 1)
        await model.refreshSocial()
        XCTAssertEqual(fetches(phone), 1)
    }

    func testAPartialFetchIsRepeatedOnReturn() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        phone.backend.failing = ["requests"]
        await model.refreshSocial()
        phone.backend.failing = []
        _ = fetches(phone)
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 1)
    }

    func testPostingIsFollowedByAFetchOnReturn() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        _ = model.log()
        await model.upload()
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 1, "the scores count what was logged")
        let posted = await model.postDay(model.today)
        XCTAssertTrue(posted)
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 1)
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 0)
    }

    func testAnEntryDeletedOnAnotherPhoneIsFollowedByAFetchOnReturn() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        guard case .logged(let entry) = model.log(),
              case .logged(let kept) = model.log(at: phone.device.time - 60) else { return XCTFail("log") }
        await model.refresh()
        _ = fetches(phone)
        // By another phone of the same account.
        try await phone.backend.delete(entry.id)
        await model.refresh(returning: true)
        XCTAssertEqual(model.entries.map(\.id), [kept.id])
        XCTAssertEqual(fetches(phone), 1)
        // The server names it every time; it is only news once.
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 0)
    }

    func testAcceptingAndBlockingFetchAtOnce() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        try await model.answerRequest(from: UserID(raw: "bob"), accept: true)
        XCTAssertEqual(fetches(phone), 1)
        try await model.block(UserID(raw: "bob"))
        XCTAssertEqual(fetches(phone), 1)
    }

    func testAnotherAccountFetchesAtOnce() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        try await model.signOut()
        try await phone.signIn(model, "carol")
        XCTAssertGreaterThan(fetches(phone), 0)
    }

    func testANewDayFetchesOnReturn() async throws {
        let phone = AppDataTests.Phone()
        // 03:59:30 UTC, half a minute before the day turns.
        phone.device.time = 20811 * 86400 + 4 * 3600 - 30
        let model = try await signedIn(phone)
        phone.device.time += 40
        await model.refresh(returning: true)
        XCTAssertEqual(fetches(phone), 1)
    }
}
