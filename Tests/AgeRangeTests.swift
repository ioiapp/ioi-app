import IOIBackend
import IOIWire
import XCTest
@testable import IOIApp

@MainActor
final class AgeRangeTests: XCTestCase {
    func testSharedRanges() {
        XCTAssertEqual(ageBand(lower: nil, upper: 13), .under14)
        XCTAssertEqual(ageBand(lower: 13, upper: 15), .teen, "never adult; the birth date keeps out a 13 year old")
        XCTAssertEqual(ageBand(lower: nil, upper: 17), .teen)
        XCTAssertNil(ageBand(lower: 13, upper: nil))
        XCTAssertEqual(ageBand(lower: 14, upper: 17), .teen)
        XCTAssertEqual(ageBand(lower: 16, upper: nil), .teen)
        XCTAssertEqual(ageBand(lower: 18, upper: nil), .adult)
        XCTAssertNil(ageBand(lower: nil, upper: nil))
        // The ranges of Apple's sandbox, which are also those of the state laws.
        XCTAssertEqual(ageBand(lower: nil, upper: 12), .under14)
        XCTAssertEqual(ageBand(lower: 16, upper: 17), .teen)
    }

    private func launch() async -> AppModel {
        let device = StubDevice()
        let model = AppModel(backend: FakeBackend(server: FakeServer(now: { device.time })), disk: MemoryDisk(),
                             coder: testCoder(), device: device)
        await model.start()
        return model
    }

    private func signIn(_ model: AppModel) async throws {
        try await model.sendCode(email: "alice@example.com", creating: true)
        try await model.verify(email: "alice@example.com", code: FakeServer.code)
    }

    private func assertRefused(_ model: AppModel, birthDate: String, _ band: AgeBand?, line: UInt = #line) async {
        do {
            try await model.createProfile(name: "alice", birthDate: birthDate, systemBand: band)
            XCTFail("signed up", line: line)
        } catch {
            XCTAssertEqual(error as? BackendError, .rejected, line: line)
        }
    }

    func testDecliningDoesNotTakeBackAnEarlierAnswer() async throws {
        let model = await launch()
        try await signIn(model)
        await assertRefused(model, birthDate: "2000-01-01", .teen)
        await assertRefused(model, birthDate: "2000-01-01", nil)
        // A new answer does.
        try await model.createProfile(name: "alice", birthDate: "2000-01-01", systemBand: .adult)
        XCTAssertNotNil(model.ageCheckSubject)
    }

    func testAnAdultAnswerDoesNotRaiseATeenagersBirthDate() async throws {
        let model = await launch()
        try await signIn(model)
        await assertRefused(model, birthDate: "2010-01-01", .adult)
        XCTAssertFalse(model.isAdult)
        await assertRefused(model, birthDate: "2010-01-01", nil)
    }

    func testAnAdultAnswerAtFirstLaunchOutlastsARelaunchAndADeletedAccount() async throws {
        let device = StubDevice()
        let disk = MemoryDisk()
        let backend = FakeBackend(server: FakeServer(now: { device.time }))
        func launch() async -> AppModel {
            let model = AppModel(backend: backend, disk: disk, coder: testCoder(), device: device)
            await model.start()
            return model
        }
        var model = await launch()
        await model.systemAnswered(.adult)
        model = await launch()
        try await signIn(model)
        await assertRefused(model, birthDate: "2010-01-01", nil)
        try await model.createProfile(name: "alice", birthDate: "2000-01-01", systemBand: nil)
        try await model.deleteAccount()
        model = await launch()
        try await signIn(model)
        await assertRefused(model, birthDate: "2010-01-01", nil)
        // A new answer replaces it.
        try await model.createProfile(name: "alice", birthDate: "2010-01-01", systemBand: .teen)
    }

    func testAnAnswerAtFirstLaunchHoldsSignUpUntilItChanges() async throws {
        let model = await launch()
        XCTAssertEqual(model.ageCheckSubject, "", "asked before an email is typed")
        await model.systemAnswered(.under14)
        XCTAssertTrue(model.isAgeHeld)
        XCTAssertFalse(model.isUnderAge)
        await model.systemAnswered(.teen)
        XCTAssertFalse(model.isAgeHeld)
        try await signIn(model)
        XCTAssertNil(model.ageCheckSubject, "the end of sign-up asks")
        await assertRefused(model, birthDate: "2000-01-01", nil)
        try await model.createProfile(name: "alice", birthDate: "2010-01-01", systemBand: nil)
    }

    func testAnAnswerGivenSignedOutReachesAnExistingAccountBeforeItsFriendsShow() async throws {
        let phone = AppDataTests.Phone()
        let model = await phone.launch()
        phone.backend.friendList = [Profile(id: UserID(raw: "bob"), name: "bob")]
        try await phone.signIn(model)
        XCTAssertEqual(model.friends.map(\.name), ["bob"])
        try await model.signOut()
        await model.systemAnswered(.teen)
        phone.backend.ageAgrees = false
        phone.backend.failing = ["reportAgeBand"]
        phone.backend.sent = []
        try await phone.signIn(model)
        // The server can't be told: nobody is shown, asked for or invited, not even those kept for offline.
        XCTAssertTrue(model.friends.isEmpty)
        XCTAssertNil(model.socialUpdatedAt)
        XCTAssertFalse(phone.backend.sent.contains("friends"))
        do {
            _ = try await model.createInvite()
            XCTFail("invited")
        } catch {}
        XCTAssertFalse(phone.backend.sent.contains("createInvite"))
        // Told after a relaunch. The fetch that follows fails, and the old friends still don't show.
        phone.backend.failing = ["friends"]
        phone.backend.sent = []
        let again = await phone.launch()
        XCTAssertTrue(again.isAgeDisputed)
        XCTAssertTrue(again.friends.isEmpty)
        let told = try XCTUnwrap(phone.backend.sent.firstIndex(of: "reportAgeBand teen"))
        let asked = try XCTUnwrap(phone.backend.sent.firstIndex(of: "friends"))
        XCTAssertLessThan(told, asked)
    }

    func testEachAccountIsToldTheAnswerOnce() async throws {
        let phone = AppDataTests.Phone()
        let model = await phone.launch()
        func reports() -> [String] {
            defer { phone.backend.sent = [] }
            return phone.backend.sent.filter { $0.hasPrefix("reportAgeBand") }
        }
        try await phone.signIn(model)
        try await model.signOut()
        try await phone.signIn(model, "carol")
        try await model.signOut()
        await model.systemAnswered(.adult)
        XCTAssertEqual(reports(), [])
        try await phone.signIn(model)
        XCTAssertEqual(reports(), ["reportAgeBand adult"])
        // Not again, which could undo what another phone has said since.
        try await model.signOut()
        try await phone.signIn(model)
        let again = await phone.launch()
        XCTAssertEqual(reports(), [])
        XCTAssertNotNil(again.socialUpdatedAt)
        try await again.signOut()
        try await phone.signIn(again, "carol")
        XCTAssertEqual(reports(), ["reportAgeBand adult"])
        // Erasing an account forgets which one was told, not the answer.
        try await again.deleteAccount()
        try await phone.signIn(again)
        XCTAssertEqual(reports(), ["reportAgeBand adult"])
    }

    func testAnAnswerThatCouldNotBeSentIsSentLater() async throws {
        let phone = AppDataTests.Phone()
        let model = await phone.launch()
        try await phone.signIn(model)
        phone.backend.ageAgrees = false
        phone.backend.networkDown = true
        await model.systemAnswered(.teen)
        XCTAssertNil(model.socialUpdatedAt)
        phone.backend.networkDown = false
        await model.refreshSocial()
        XCTAssertTrue(model.isAgeDisputed)
        XCTAssertNotNil(model.socialUpdatedAt)
    }

    func testATypedBirthDateUnderFourteenIsNotAskedAbout() async {
        let model = await launch()
        XCTAssertFalse(model.checkBirthDate("2020-01-01"))
        XCTAssertNil(model.ageCheckSubject)
    }
}
