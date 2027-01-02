import XCTest
import IOIBackend
import IOIWire

final class DeletedAccountTests: XCTestCase {
    /// Ben blocked Ana, who then deletes her account.
    func testADeletedAccountLeavesNoNameAndNoWorkingCode() async throws {
        let server = FakeServer(now: { 1_798_113_600 })
        func user(_ name: String) async throws -> (FakeBackend, UserID) {
            let backend = FakeBackend(server: server)
            try await backend.sendCode(email: "\(name)@example.com", creating: true)
            let id = try await backend.verify(email: "\(name)@example.com", code: FakeServer.code)
            _ = try await backend.createProfile(name: name, birthDate: "2000-01-01", systemBand: nil)
            return (backend, id)
        }
        let (ana, anaID) = try await user("Ana")
        let (ben, benID) = try await user("Ben")
        let code = try await ana.createInvite()
        try await ben.redeemInvite(code: code)
        try await ana.answerRequest(from: benID, accept: true)
        try await ben.block(anaID)
        let before = try await ben.blocked()
        XCTAssertEqual(before, [Profile(id: anaID, name: "Ana")])
        try await ben.redeemInvite(code: code)  // used by Ben before, so still a yes

        try await ana.deleteAccount()
        let after = try await ben.blocked()
        XCTAssertEqual(after, [])
        do {
            try await ben.redeemInvite(code: code)
            XCTFail("a deleted account's code still works")
        } catch {
            XCTAssertEqual(error as? BackendError, .rejected)
        }
    }
}
