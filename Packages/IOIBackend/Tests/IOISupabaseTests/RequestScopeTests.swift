import Foundation
import XCTest
import IOIBackend
import IOISupabase

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private let me = "11111111-1111-4111-8111-111111111111"

/// Answers by path and keeps the last request.
private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var sent: URLRequest?
    private var bodies = [
        "/auth/v1/verify": """
            {"access_token":"token","token_type":"bearer","expires_in":3600,"expires_at":4000000000,
             "refresh_token":"refresh","user":{"id":"\(me)",
             "aud":"authenticated","created_at":"2026-12-24T12:00:00Z","updated_at":"2026-12-24T12:00:00Z"}}
            """,
        "/rest/v1/profiles": #"[{"id":"\#(me)","name":"Ana"}]"#,
    ]

    var last: URLRequest? { lock.withLock { sent } }
    func set(_ path: String, _ body: String) { lock.withLock { bodies[path] = body } }

    func fetch(_ request: URLRequest) -> (Data, URLResponse) {
        let body: String = lock.withLock {
            sent = request
            return bodies[request.url!.path] ?? "[]"
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        return (Data(body.utf8), response)
    }

    func signedIn() async throws -> SupabaseBackend {
        let backend = SupabaseBackend(url: URL(string: "https://project.example.com")!,
                                      publishableKey: "sb_publishable_test", storage: MemoryStorage(),
                                      fetch: { self.fetch($0) })
        _ = try await backend.verify(email: "ana@example.com", code: "123456")
        return backend
    }
}

final class RequestScopeTests: XCTestCase {
    /// The database lets a person read their friends' rows too, so each request has to say whose it wants.
    func testReadsSayWhoseRowsTheyWant() async throws {
        let answers = Answers()
        let backend = try await answers.signedIn()
        func assertAsked(_ path: String, _ filters: [String: String], line: UInt = #line) throws {
            let url = try XCTUnwrap(answers.last?.url)
            XCTAssertEqual(url.path, path, line: line)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            for (name, value) in filters {
                XCTAssertEqual(query.filter { $0.name == name }.map(\.value), [value], name, line: line)
            }
        }
        // Without the owner, friends' entries would be restored as my own.
        _ = try await backend.myEntries(fromDay: 20800)
        try assertAsked("/rest/v1/iois", ["owner": "eq.\(me)", "day": "gte.20800"])
        _ = try await backend.feed(fromDay: 20800)
        try assertAsked("/rest/v1/iois", ["owner": "neq.\(me)", "posted": "eq.true", "day": "gte.20800"])
        _ = try await backend.myProfile()
        try assertAsked("/rest/v1/profiles", ["id": "eq.\(me)"])
        _ = try await backend.friends()
        try assertAsked("/rest/v1/profiles", ["id": "neq.\(me)"])
    }

    func testAgeGroupsKeepTheirMeaningBothWays() async throws {
        let answers = Answers()
        let backend = try await answers.signedIn()
        // Only the server's own word for an adult is one.
        let groups: [(String, AgeBand?)] = [(#""14-17""#, .teen), (#""18+""#, .adult), ("null", nil), (#""16-17""#, nil)]
        for (body, expected) in groups {
            answers.set("/rest/v1/rpc/my_band", body)
            let band = try await backend.myAgeBand()
            XCTAssertEqual(band, expected, body)
        }
        let reports: [(AgeBand, String, Bool)] = [(.under14, "under14", false), (.teen, "14-17", false), (.adult, "18+", true)]
        for (band, word, agrees) in reports {
            answers.set("/rest/v1/rpc/report_age_band", String(agrees))
            let answer = try await backend.reportAgeBand(band)
            XCTAssertEqual(answer, agrees, word)
            XCTAssertEqual(answers.last?.url?.path, "/rest/v1/rpc/report_age_band")
            let body = try XCTUnwrap(answers.last?.httpBody)
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: body), ["p_os_band": word])
        }
    }
}
