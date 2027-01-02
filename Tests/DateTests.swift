import Foundation
import IOICore
import IOIWire
import XCTest
@testable import IOIApp

/// Real dates around a new year, the two clock changes and flights over the date line.
@MainActor
final class DateTests: XCTestCase {
    /// Monday 2027-01-04, day 20822, 00:00 UTC.
    private let monday = 20822 * 86400

    private func signedIn(at time: Int, offset: Int) async throws -> (AppDataTests.Phone, AppModel) {
        let phone = AppDataTests.Phone()
        phone.device.time = time
        phone.device.offset = offset
        let model = await phone.launch()
        try await phone.signIn(model)
        return (phone, model)
    }

    private func day(_ result: LogResult, _ model: AppModel, file: StaticString = #filePath, line: UInt = #line) -> Int? {
        guard case .logged(let entry) = result else {
            XCTFail("not logged: \(result)", file: file, line: line)
            return nil
        }
        return model.day(of: entry)
    }

    func testTheWeekRunsOnOverNewYear() async throws {
        // Sunday 2027-01-03, in the week of Monday 2026-12-28.
        let (phone, model) = try await signedIn(at: monday - 12 * 3600, offset: 0)
        XCTAssertEqual(model.today, 20821)
        await model.refreshSocial()
        XCTAssertTrue(phone.backend.sent.contains("stats 20815 20821"))
        // Monday 03:59 is still Sunday; 04:00 is the new week.
        phone.device.time = monday + 4 * 3600 - 1
        XCTAssertEqual(weekStart(ofDay: model.today), 20815)
        phone.device.time += 1
        await model.refreshSocial()
        XCTAssertTrue(phone.backend.sent.contains("stats 20822 20828"))
        XCTAssertTrue(phone.backend.sent.contains("cardTicks 20822"))
    }

    func testTheDayTheClocksGoBackHasTwentyFiveHoursAndTenEntries() async throws {
        // New York, Sunday 2027-11-07: 02:00 becomes 01:00 at 06:00 UTC. Both 01:30s are Saturday's.
        let change = 1_825_567_200
        let (phone, model) = try await signedIn(at: change - 1800, offset: -4 * 3600)
        phone.device.clockChange = (at: change, offset: -5 * 3600)
        await model.setEveningNote(true)
        for start in [change - 1800, change + 1800] {
            for i in 0..<5 {
                phone.device.time = start + i * 60
                XCTAssertEqual(day(model.log(), model), 21128)
            }
        }
        // 03:59:59 and 04:00 standard time.
        phone.device.time = change + 3 * 3600 - 1
        XCTAssertEqual(model.log(), .dayFull)
        XCTAssertEqual(phone.device.widget?.until, change + 3 * 3600)
        phone.device.time += 1
        XCTAssertEqual(day(model.log(), model), 21129)
        // 20:30 standard time.
        XCTAssertEqual(phone.device.evening[21129], change + 19 * 3600 + 1800)
    }

    func testFortyEightHoursAreHoursWhenTheClocksGoForward() async throws {
        // New York, Sunday 2027-03-14: 02:00 becomes 03:00 at 07:00 UTC. It is now 12:00 there.
        let change = 1_805_007_600
        let now = change + 9 * 3600
        let (phone, model) = try await signedIn(at: now, offset: -5 * 3600)
        phone.device.clockChange = (at: change, offset: -4 * 3600)
        XCTAssertEqual(model.log(at: now - editWindow - 1), .outOfRange)
        // 11:00 on Friday, by Friday's clock.
        let friday = model.log(at: now - editWindow)
        XCTAssertEqual(day(friday, model), 20889)
        let entry = try XCTUnwrap(model.entries.last)
        XCTAssertEqual(entry.utcOffset, -5 * 3600)
        XCTAssertTrue(model.canEdit(entry))
        // 03:30 is Saturday's, an hour after 01:30.
        XCTAssertEqual(day(model.log(at: change + 1800), model), 20890)
        phone.device.time += 1
        XCTAssertFalse(model.canEdit(entry))
    }

    func testFlyingWestOverTheDateLineHasOneDayTwice() async throws {
        // Auckland, Monday 08:00, then Los Angeles 12 hours later: Sunday 23:00.
        let (phone, model) = try await signedIn(at: monday - 5 * 3600, offset: 13 * 3600)
        for _ in 0..<3 {
            XCTAssertEqual(day(model.log(), model), 20822)
            phone.device.time += 60
        }
        phone.device.time = monday + 7 * 3600
        phone.device.offset = -8 * 3600
        XCTAssertEqual(model.todayEntries, [])
        XCTAssertEqual(day(model.log(), model), 20821)
        // Monday again: Auckland's three count toward its ten.
        phone.device.time = monday + 12 * 3600
        XCTAssertEqual(model.todayEntries.count, 3)
        for _ in 0..<7 {
            XCTAssertEqual(day(model.log(), model), 20822)
            phone.device.time += 60
        }
        XCTAssertEqual(model.log(), .dayFull)
    }

    func testFlyingEastOverTheDateLineSkipsADay() async throws {
        // Los Angeles, Sunday 22:00, then Auckland 13 hours later: Tuesday 08:00.
        let (phone, model) = try await signedIn(at: monday + 6 * 3600, offset: -8 * 3600)
        XCTAssertEqual(day(model.log(), model), 20821)
        phone.device.time += 13 * 3600
        phone.device.offset = 13 * 3600
        XCTAssertEqual(day(model.log(), model), 20823)
        XCTAssertEqual(model.recap(day: 20822), [])
    }

    func testABirthdayStartsAtMidnightWhereThePersonIs() async throws {
        // 14 on Monday 2027-01-04, which it is in Auckland and not yet in Los Angeles.
        for (offset, old) in [(13 * 3600, true), (-8 * 3600, false)] {
            let phone = AppDataTests.Phone()
            phone.device.time = monday - 5 * 3600
            phone.device.offset = offset
            let model = await phone.launch()
            XCTAssertEqual(model.checkBirthDate("2013-01-04"), old)
            XCTAssertEqual(model.isUnderAge, !old)
        }
    }

    /// On one calendar date the phone's years and `private.age_band` in the migrations agree, 29 February included.
    func testAgesAgreeWithTheServersOnEveryDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day * 86400)) }
        func written(_ day: Int) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date(day))
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        XCTAssertEqual(written(20822), "2027-01-04")
        // 2026 to 2030.
        for today in 20454..<22280 {
            for years in [14, 18] {
                // Like Postgres, 29 February less 14 years is 28 February.
                let back = try XCTUnwrap(calendar.date(byAdding: .year, value: -years, to: date(today)))
                let limit = Int(back.timeIntervalSince1970) / 86400
                for born in (limit - 2)...(limit + 2) {
                    let text = written(born)
                    let phone = try XCTUnwrap(age(birthDate: text, localDay: today))
                    XCTAssertEqual(phone >= years, born <= limit, "born \(text), on \(written(today))")
                }
            }
        }
        // Born on 29 February: 14 on 1 March in a year without one.
        XCTAssertEqual(age(birthDate: "2012-02-29", localDay: 20512), 13)
        XCTAssertEqual(age(birthDate: "2012-02-29", localDay: 20513), 14)
    }
}
