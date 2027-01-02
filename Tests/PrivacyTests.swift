import IOIBackend
import IOICore
import IOIPrivate
import IOIWire
import XCTest
@testable import IOIApp

/// What must never leave the phone, reach another account or outlast a deletion.
@MainActor
final class PrivacyTests: XCTestCase {
    private struct NotLogged: Error {}
    private let alice = UserID(raw: "alice")
    private let bob = Profile(id: UserID(raw: "bob"), name: "Bobby Tables")

    private func signedIn(_ phone: AppDataTests.Phone) async throws -> AppModel {
        let model = await phone.launch()
        try await phone.signIn(model)
        return model
    }

    private func logged(_ result: LogResult) throws -> IOIID {
        guard case .logged(let entry) = result else { throw NotLogged() }
        return entry.id
    }

    private func text(_ phone: AppDataTests.Phone, _ path: String) throws -> String {
        String(decoding: try XCTUnwrap(phone.disk.files[path], path), as: UTF8.self)
    }

    private func bobsEntry(_ phone: AppDataTests.Phone) -> FeedItem {
        FeedItem(owner: bob.id, entry: SharedIOI(id: IOIID(raw: "bobs-entry"), occurredAt: phone.device.time,
                                                 loggedAt: phone.device.time, utcOffset: 0, approached: false, posted: true))
    }

    // MARK: - On this phone only

    // Everything but `.state` stays out of backups, and a sealed file can't be read while the phone is locked.
    func testSelfiesAreSealedAndFriendsStayOutOfTheBackedUpFile() async throws {
        let phone = AppDataTests.Phone()
        phone.backend.friendList = [bob]
        let model = try await signedIn(phone)
        let id = try logged(model.log())
        XCTAssertTrue(model.setSelfie(id, jpeg: [1]))
        let selfie = try XCTUnwrap(model.selfiePath(model.entries[0]))
        XCTAssertEqual(phone.disk.kinds[selfie], .sealed)
        XCTAssertEqual(phone.disk.kinds["accounts/alice/social"], .friends)
        XCTAssertTrue(try text(phone, "accounts/alice/social").contains(bob.name))
        XCTAssertFalse(try text(phone, "accounts/alice/state").contains(bob.name))
    }

    // Not even a request without the answer in it: its time would tell that there was one.
    func testPrivateAnswersSendNothingAtAll() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        let id = try logged(model.log())
        await model.upload()
        func quietly(_ what: String, _ act: () -> Bool) async {
            let before = phone.backend.sent
            XCTAssertTrue(act(), what)
            await model.upload()
            XCTAssertEqual(phone.backend.sent, before, what)
        }
        await quietly("guess") { model.guess(id, expected: 3) }
        XCTAssertTrue(model.answer(id, approached: .yes))
        await model.upload()
        XCTAssertEqual(phone.backend.server[alice]?[id]?.approached, true)
        await quietly("rating") { model.rate(id, was: 2) }
        await quietly("got contact") { model.answer(id, gotContact: .yes) }
        await quietly("contact") { model.setContact(id, .number, "5550100200") == .saved }
        await quietly("selfie") { model.setSelfie(id, jpeg: [1]) }
        await quietly("no selfie") { model.deleteSelfie(id) }
        #if WALK_BY
        await quietly("mutual") { model.setMutual(id, true) }
        #endif
        await quietly("no contact") { model.answer(id, gotContact: .no) }
    }

    func testNoContactOrASkipErasesTheContact() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        let id = try logged(model.log())
        let path = "accounts/alice/contacts"
        XCTAssertTrue(model.answer(id, approached: .yes))
        XCTAssertEqual(model.setContact(id, .instagram, "canary"), .saved)
        XCTAssertTrue(model.answer(id, gotContact: .no))
        XCTAssertFalse(try text(phone, path).contains("canary"), "not in contact")

        XCTAssertEqual(model.setContact(id, .instagram, "canary"), .saved)
        XCTAssertTrue(model.answer(id, approached: .unanswered))
        XCTAssertFalse(try text(phone, path).contains("canary"), "skipped")
        XCTAssertEqual(model.entries.first?.gotContact, .unanswered)

        // The file can't be written now: erased at the next upload that can.
        XCTAssertTrue(model.answer(id, approached: .yes))
        XCTAssertEqual(model.setContact(id, .instagram, "canary"), .saved)
        phone.disk.locked = [path]
        XCTAssertTrue(model.answer(id, gotContact: .no))
        await model.upload()
        XCTAssertTrue(try text(phone, path).contains("canary"))
        phone.disk.locked = []
        await model.upload()
        XCTAssertFalse(try text(phone, path).contains("canary"), "locked at the time")
    }

    // MARK: - Teens and adults

    func testNobodyIsShownOrAnsweredUntilTheServerHasHeardTheAgeRange() async throws {
        let phone = AppDataTests.Phone()
        phone.backend.friendList = [bob]
        phone.backend.feedList = [bobsEntry(phone)]
        phone.backend.statList = [FriendStats(user: bob, iois: 1, approaches: 0)]
        let model = try await signedIn(phone)
        phone.backend.reactionList = [RecapReaction(owner: alice, day: model.today, from: bob.id, kind: .fire)]
        await model.refreshSocial()
        XCTAssertEqual([model.feed.count, model.week.count, model.allTime.count], [1, 1, 1])
        XCTAssertEqual(model.reactionsToMe(day: model.today).count, 1)

        phone.backend.failing = ["reportAgeBand"]
        await model.systemAnswered(.teen)
        XCTAssertTrue(model.feed.isEmpty)
        XCTAssertTrue(model.week.isEmpty)
        XCTAssertTrue(model.allTime.isEmpty)
        XCTAssertTrue(model.reactionsToMe(day: model.today).isEmpty)
        do {
            try await model.redeemInvite(code: "ABCDEFGHJK")
            XCTFail("asked to be friends")
        } catch {}
        do {
            try await model.answerRequest(from: bob.id, accept: true)
            XCTFail("accepted")
        } catch {}
        XCTAssertFalse(phone.backend.sent.contains { $0.hasPrefix("redeem") || $0.hasPrefix("answer") })

        phone.backend.sent = []
        phone.backend.failing = []
        try await model.answerRequest(from: bob.id, accept: true)
        let told = try XCTUnwrap(phone.backend.sent.firstIndex(of: "reportAgeBand teen"))
        let answered = try XCTUnwrap(phone.backend.sent.firstIndex(of: "answer bob"))
        XCTAssertLessThan(told, answered)
        XCTAssertEqual(model.feed.count, 1)
    }

    func testTheAgeRangeIsToldBeforeADayIsPosted() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        _ = try logged(model.log())
        await model.upload()
        phone.backend.networkDown = true
        await model.systemAnswered(.teen)
        await model.upload()
        phone.backend.networkDown = false
        phone.backend.sent = []
        await model.postDay(model.today)
        await model.upload()
        let told = try XCTUnwrap(phone.backend.sent.firstIndex(of: "reportAgeBand teen"))
        let posted = try XCTUnwrap(phone.backend.sent.firstIndex { $0.hasPrefix("post ") })
        XCTAssertLessThan(told, posted)
    }

    // MARK: - One account at a time

    func testRequestsAndBlockedPeopleAreNotLeftOnScreen() async throws {
        let device = StubDevice()
        let server = FakeServer(now: { device.time })
        func person(_ name: String) async throws -> (FakeBackend, UserID) {
            let backend = FakeBackend(server: server)
            try await backend.sendCode(email: "\(name)@example.com", creating: true)
            let id = try await backend.verify(email: "\(name)@example.com", code: FakeServer.code)
            _ = try await backend.createProfile(name: name, birthDate: "2000-01-01", systemBand: nil)
            return (backend, id)
        }
        let (ben, benID) = try await person("ben")
        let (_, danID) = try await person("dan")
        let line = FakeBackend(server: server)
        let model = AppModel(backend: line, disk: MemoryDisk(), coder: testCoder(), device: device)
        await model.start()
        try await model.sendCode(email: "alice@example.com", creating: true)
        try await model.verify(email: "alice@example.com", code: FakeServer.code)
        try await model.createProfile(name: "alice", birthDate: "2000-01-01", systemBand: nil)
        let code = try await model.createInvite()
        try await ben.redeemInvite(code: code)
        try await model.block(danID)
        await model.refreshSocial()
        XCTAssertEqual(model.requests.map(\.id), [benID])
        XCTAssertEqual(model.blocked.map(\.id), [danID])

        // Perhaps an adult's request on a teenager's phone, and the server can't be asked.
        await line.setMode(.offline)
        await model.systemAnswered(.teen)
        XCTAssertTrue(model.requests.isEmpty)
        await line.setMode(.online)
        await model.systemAnswered(.adult)
        XCTAssertEqual(model.requests.map(\.id), [benID])

        try await model.signOut()
        XCTAssertTrue(model.requests.isEmpty)
        XCTAssertTrue(model.blocked.isEmpty)
        try await model.sendCode(email: "alice@example.com", creating: false)
        try await model.verify(email: "alice@example.com", code: FakeServer.code)
        XCTAssertEqual(model.requests.map(\.id), [benID])
        XCTAssertEqual(model.blocked.map(\.id), [danID])

        // The session becomes carol's without a sign-out here, and then there is no connection.
        try await line.sendCode(email: "carol@example.com", creating: true)
        _ = try await line.verify(email: "carol@example.com", code: FakeServer.code)
        await line.setMode(.offline)
        await model.refresh()
        XCTAssertTrue(model.requests.isEmpty)
        XCTAssertTrue(model.blocked.isEmpty)
    }

    func testAnUploadStopsWhenTheSessionBecomesSomeoneElses() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        phone.backend.failing = ["upsert"]
        _ = try logged(model.log())
        phone.device.time += 60
        let second = try logged(model.log())
        await model.upload()
        phone.backend.failing = []
        phone.backend.duringUpsert = {
            phone.backend.duringUpsert = nil
            phone.backend.user = UserID(raw: "bob")
        }
        await model.upload()
        XCTAssertEqual(phone.backend.upserts.map(\.0.raw), ["alice"])
        XCTAssertNil(phone.backend.server[bob.id])
        XCTAssertEqual(model.sync.waiting, [second])
    }

    func testFriendsFetchedForTheLastAccountAreNotSavedInTheNext() async throws {
        let phone = AppDataTests.Phone()
        let carol = Profile(id: UserID(raw: "carol"), name: "carol")
        phone.backend.profiles[carol.id] = carol
        let model = try await signedIn(phone)
        phone.backend.friendList = [bob]
        phone.backend.feedList = [bobsEntry(phone)]
        var change: Task<Void, Never>?
        phone.backend.duringFeed = {
            phone.backend.friendList = []
            phone.backend.feedList = []
            // Not awaited here: signing in waits for this very fetch.
            change = Task {
                try? await model.signOut()
                try? await phone.signIn(model, "carol")
            }
            // Bounded, so a sign-in that breaks fails the test instead of hanging it.
            for _ in 0..<10_000 where model.account != .ready(carol) { await Task.yield() }
            XCTAssertEqual(model.account, .ready(carol))
        }
        await model.refreshSocial()
        await change?.value
        XCTAssertEqual(model.account, .ready(carol))
        XCTAssertFalse(try text(phone, "accounts/carol/social").contains("bobs-entry"))
        XCTAssertTrue(model.feed.isEmpty)
    }

    // What the watch sends says when and by what it was logged. The rest is answered on the phone.
    func testAWatchEntryCannotPostOrAnswerAnything() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        let id = IOIID(raw: "w1")
        let at = phone.device.time
        model.receive(try phone.coder.encode(Entry(
            id: id, occurredAt: at, loggedAt: at, utcOffset: 0, source: .watch, approached: .yes, gotContact: .yes,
            selfieFile: "other-1.jpg", selfieAt: at, posted: true, watchStamp: model.watchStamp)))
        XCTAssertEqual(model.entries, [Entry(id: id, occurredAt: at, loggedAt: at, utcOffset: 0, source: .watch)])
        await model.upload()
        XCTAssertEqual(phone.backend.server[alice]?[id]?.posted, false)
        XCTAssertEqual(phone.backend.server[alice]?[id]?.approached, false)
    }

    // Undone on the watch after bob signed in on the phone.
    func testUndoingAnotherAccountsEntryRemovesItsSelfieAtOnceAndTheRestAtSignIn() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        let id = IOIID(raw: "w1")
        let at = phone.device.time
        let stamp = try XCTUnwrap(model.watchStamp)
        model.receive(try phone.watchEntry("w1", at: at, stamp: stamp))
        XCTAssertTrue(model.guess(id, expected: 3))
        XCTAssertTrue(model.answer(id, approached: .yes))
        XCTAssertEqual(model.setContact(id, .instagram, "canary"), .saved)
        XCTAssertTrue(model.setSelfie(id, jpeg: [1]))
        await model.upload()
        try await model.signOut()
        try await phone.signIn(model, "bob")
        XCTAssertEqual(phone.disk.list("accounts/alice/selfies").count, 1)

        model.receive(try phone.watchEntry("w1", at: at, deleted: true, stamp: stamp))
        XCTAssertTrue(phone.disk.list("accounts/alice/selfies").isEmpty)
        await model.upload()
        XCTAssertEqual(phone.backend.deletes, [], "not bob's to delete")
        try await model.signOut()
        try await phone.signIn(model)
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertEqual(phone.backend.deletes, [id])
        XCTAssertNil(phone.backend.server[alice]?[id])
        XCTAssertFalse(try text(phone, "accounts/alice/contacts").contains("canary"))
        XCTAssertNil(model.awkwardness(id))
    }

    // MARK: - Friends see what was posted

    func testPostingADayLeavesTheOtherDaysAndLaterEntriesPrivate() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        let yesterday = try logged(model.log(at: phone.device.time - 86400))
        let today = try logged(model.log())
        func shown() -> Set<IOIID> {
            Set((phone.backend.server[alice] ?? [:]).values.filter(\.posted).map(\.id))
        }
        await model.postDay(model.today - 1)
        await model.upload()
        XCTAssertEqual(shown(), [yesterday])
        XCTAssertFalse(model.isSharing(day: model.today))

        // Added to a posted day, it waits to be posted too.
        _ = try logged(model.log(at: phone.device.time - 86400 + 3600))
        await model.upload()
        XCTAssertEqual(model.sync.waiting, [])
        XCTAssertEqual(shown(), [yesterday])

        await model.postDay(model.today)
        await model.upload()
        XCTAssertEqual(shown(), [yesterday, today])
        _ = await model.unpostDay(model.today - 1)
        XCTAssertEqual(shown(), [today])
    }

    // MARK: - Deletion

    func testDeletingAnAccountTakesWhatItHadNotReadYetAndLeavesTheOthersFiles() async throws {
        let phone = AppDataTests.Phone()
        let model = try await signedIn(phone)
        let id = try logged(model.log())
        XCTAssertTrue(model.answer(id, approached: .yes))
        XCTAssertEqual(model.setContact(id, .instagram, "sam"), .saved)
        await model.upload()
        try await model.signOut()
        try await phone.signIn(model, "bob")
        try await model.deleteAccount()
        XCTAssertNotNil(phone.disk.files["accounts/alice/contacts"])

        // Logged with no account on the phone, so it is the next one's. That is alice, but the file can't be read.
        phone.device.time += 60
        _ = try logged(model.log())
        XCTAssertNotNil(phone.disk.files["local/state"])
        phone.disk.locked = ["local/state"]
        try await phone.signIn(model)
        XCTAssertEqual(model.entries.map(\.id), [id])
        try await model.deleteAccount()
        phone.disk.locked = []

        // Carol must not be given it.
        try await phone.signIn(model, "carol")
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertNil(phone.backend.server[UserID(raw: "carol")])
    }
}
