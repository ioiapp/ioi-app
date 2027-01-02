import Foundation
import WalkBy
import Testing

// One person presses, then the other takes out their phone, opens the app and presses.

@Test(arguments: [0, 1], [0, 1])
func theOtherPhoneCanSwitchOnAndPress45SecondsLater(first: Int, central: Int) throws {
    let sim = try Sim()
    let second = 1 - first
    sim.send(second, .setOn(false))
    sim.press(first)
    sim.run(45)
    #expect(!sim.engines[second].isOn)
    sim.send(second, .setOn(true))
    sim.press(second)
    sim.connect(central, 1 - central)
    sim.run(3)
    #expect(sim.matched(0, 1))
    #expect(sim.engines[0].matches == sim.engines[1].matches)
}

@Test(arguments: [0, 1])
func aPressAfterTheFirstOneEndedTellsNeitherPhone(central: Int) throws {
    func encounter(answered: Bool) throws -> Sim {
        let sim = try Sim()
        sim.connect(central, 1 - central)
        sim.run(3)
        sim.press(0)
        sim.run(60)
        if answered { sim.press(1) }
        sim.run(70)
        return sim
    }
    let alone = try encounter(answered: false)
    let late = try encounter(answered: true)
    #expect(late.shown(0).isEmpty && late.shown(1).isEmpty)
    // The first phone gets what it would have got had nobody answered, and so does anyone listening.
    #expect(late.trace == alone.trace)
    #expect(late.effects[0].count == alone.effects[0].count)
    for phone in [0, 1] { #expect(late.effects[phone].filter { $0 == .pressEnded }.count == 1) }
}

/// Everyone near everyone: phone 2 is the central on one of its links and the peripheral on the other.
private func threePhones() throws -> Sim {
    let sim = try Sim(3)
    sim.connect(0, 1)
    sim.connect(2, 0)
    sim.connect(1, 2)
    sim.run(3)
    return sim
}

@Test func someoneNearWhoDidNotPressLearnsNothing() throws {
    func encounter(pressing: Bool) throws -> Sim {
        let sim = try threePhones()
        if pressing { sim.press(0) }
        sim.run(45)
        if pressing { sim.press(1) }
        sim.run(70)
        return sim
    }
    let quiet = try encounter(pressing: false)
    let pressed = try encounter(pressing: true)
    #expect(pressed.matched(0, 1))
    #expect(pressed.shown(2).isEmpty && pressed.effects[2].saves.isEmpty)
    #expect(pressed.effects[2].count == quiet.effects[2].count)
    #expect(pressed.trace.filter { $0.from == 2 } == quiet.trace.filter { $0.from == 2 })
}

@Test func someoneNearWhoPressesTooGivesNobodyASecondMatch() throws {
    let sim = try threePhones()
    sim.press(0)
    sim.run(45)
    sim.press(1)
    sim.run(3)
    #expect(sim.matched(0, 1))
    sim.press(2)  // both earlier presses are still live
    #expect(sim.engines[0].pressUntil != nil && sim.engines[1].pressUntil != nil)
    sim.run(70)
    #expect(sim.matched(0, 1) && sim.shown(2).isEmpty)
}

@Test(arguments: [0, 1], [true, false])
func aPacketLostLateInAPressIsRetriedInTime(central: Int, isCut: Bool) throws {
    /// The check both say yes to is five packets, then the confirmation.
    func encounter(losing packet: Int) throws -> Sim {
        let sim = try Sim()
        sim.connect(central, 1 - central)
        sim.run(3)
        sim.press(0)
        sim.run(45)
        sim.press(1)
        let hit = sim.trace.count + packet
        let arrived: [Data]? = isCut ? nil : []
        sim.tamper = { number, data in number == hit ? arrived : [data] }
        sim.run(12)
        return sim
    }
    for packet in 0..<4 {
        #expect(try encounter(losing: packet).matched(0, 1), "packet \(packet)")
    }
    let opening = try encounter(losing: 4)
    if isCut {
        #expect(opening.matched(0, 1))
    } else {
        // The central can't tell and waits out its pause: too late for this press, on both phones alike.
        opening.run(70)
        #expect(opening.shown(0).isEmpty && opening.shown(1).isEmpty)
    }
}

@Test(arguments: [0, 1])
func theTagChangesDuringAPressAndItStillMatches(central: Int) throws {
    let sim = try Sim()
    sim.run(870)
    sim.connect(central, 1 - central)
    sim.press(0)
    sim.run(45)
    #expect(sim.effects[central].closes == [2])
    sim.press(1)
    sim.run(3)
    #expect(sim.matched(0, 1))
}

// Phone 0 takes its press back while packet number `packet` of the check is on its way.
@Test(arguments: [0, 1], 0..<6)
func aPressTakenBackDuringACheckMatchesNobody(central: Int, packet: Int) throws {
    let sim = try Sim()
    sim.connect(central, 1 - central)
    sim.run(3)
    sim.press(0, 1)
    let hit = sim.trace.count + packet
    sim.tamper = { [unowned sim] number, data in
        if number == hit { sim.send(0, .setOn(false)) }
        return [data]
    }
    sim.run(70)
    #expect(!sim.engines[0].isOn)
    if packet < 5 {
        #expect(sim.shown(0).isEmpty && sim.shown(1).isEmpty)
    } else {
        // Too late: the peripheral has matched and its confirmation is on the way. A central that leaves now
        // never hears it, so only the other phone shows the match.
        #expect(sim.shown(1).count == 1)
        #expect(sim.shown(0) == (central == 0 ? [] : sim.shown(1)))
    }
}

@Test(arguments: [0, 1])
func aNewcomerMatchesALivePressWhenSilentLinksFillEveryPlace(central: Int) throws {
    var phone = try engine(0)
    for n in 0..<5 {
        var silent = try RawPeer(engineIsCentral: false, engine: phone, tag: Data(repeating: UInt8(n), count: 16))
        try silent.hello()
        phone = silent.engine
    }
    let sim = try Sim(engines: [phone, engine(1)])
    sim.press(0)
    sim.run(25)
    sim.connect(central, 1 - central)
    sim.press(1)
    sim.run(3)
    #expect(sim.effects[0].closes == [2])  // one silent link
    #expect(sim.matched(0, 1))
}

/// Phone 1, the central, presses 10 seconds after phone 0 and never hears that they matched. Ends when phone 0
/// can press again, 9 seconds before phone 1's press is over.
private func loseTheConfirmation(_ sim: Sim, isCut: Bool) {
    sim.connect(1, 0)
    sim.run(3)
    sim.press(0)
    sim.run(10)
    sim.press(1)
    let confirmation = sim.trace.count + 5
    let arrived: [Data]? = isCut ? nil : []
    sim.tamper = { number, data in number == confirmation ? arrived : [data] }
    sim.run(51)
    #expect(sim.shown(0).count == 1 && sim.shown(1).isEmpty)
    #expect(sim.engines[0].pressUntil == nil && sim.engines[1].pressUntil != nil)
}

@Test(arguments: [true, false])
func aPressThatMatchedUnheardIsNotMatchedAgain(isCut: Bool) throws {
    func encounter(pressingAgain: Bool) throws -> Sim {
        let sim = try Sim()
        loseTheConfirmation(sim, isCut: isCut)
        if pressingAgain { sim.press(0) }
        sim.run(20)
        return sim
    }
    let quiet = try encounter(pressingAgain: false)
    let again = try encounter(pressingAgain: true)
    #expect(again.shown(0).count == 1 && again.shown(1).isEmpty)
    // The no looks like any other.
    #expect(again.trace == quiet.trace)
    // A new press on the other phone is a new yes.
    again.press(1)
    again.run(3)
    #expect(again.shown(0).count == 2 && again.shown(1).count == 1)
    #expect(again.shown(0).last == again.shown(1).last)
}

@Test func aNewTagDoesNotLetAPressMatchTwice() throws {
    let sim = try Sim()
    // Phone 0 switches on 100 seconds later, so that only phone 1's tag changes below, at 900 seconds.
    sim.send(0, .setOn(false))
    sim.run(100)
    sim.send(0, .setOn(true))
    sim.run(760)
    loseTheConfirmation(sim, isCut: true)
    #expect(sim.effects[1].closes == [2])
    sim.press(0)
    sim.run(20)
    #expect(sim.shown(0).count == 1 && sim.shown(1).isEmpty)
}

/// Phone 0 matches phone 2, which never hears it, and then phone 1, whose last message took 4 seconds.
@Test func aLateMatchDoesNotLetAnotherPressMatchTwice() throws {
    func encounter(pressingAgain: Bool) throws -> Sim {
        let sim = try Sim(3)
        sim.connect(1, 0)
        sim.connect(2, 0)
        sim.run(3)
        sim.press(0)
        sim.run(58)
        sim.press(1)
        // Both links check at once, a packet each in turn: this is the last one from phone 1.
        let late = sim.trace.count + 8
        sim.tamper = { number, data in number == late ? [] : [data] }
        sim.run(1)
        guard case .send(let link, let opening)? = sim.effects[1].last else {
            Issue.record("phone 1 sent no opening")
            return sim
        }
        sim.run(1)
        sim.press(0)  // its first press has just ended
        sim.run(2)
        sim.press(2)
        let confirmation = sim.trace.count + 5
        sim.tamper = { number, data in number == confirmation ? nil : [data] }
        sim.run(1)
        #expect(sim.shown(0).count == 1 && sim.shown(1).isEmpty && sim.shown(2).isEmpty)
        sim.send(0, .received(LinkID(id: link.id, isCentral: false), opening))
        sim.run(57)
        #expect(sim.shown(0).count == 2 && sim.shown(1) == Array(sim.shown(0).suffix(1)))
        #expect(sim.engines[0].pressUntil == nil && sim.engines[2].pressUntil != nil)
        if pressingAgain { sim.press(0) }
        sim.run(4)
        return sim
    }
    let quiet = try encounter(pressingAgain: false)
    let again = try encounter(pressingAgain: true)
    #expect(again.shown(0).count == 2 && again.shown(2).isEmpty)
    // The no looks like any other.
    #expect(again.trace == quiet.trace)
    // 65 seconds after that match a new press on phone 2 is a new yes.
    again.press(2)
    again.run(5)
    #expect(again.shown(0).count == 3 && again.shown(2) == Array(again.shown(0).suffix(1)))
}

/// Phone 0's press matches phone 1 while the same check with phone 2 is held up, and ends. Then it presses again.
@Test(arguments: [true, false])
func aCheckLeftFromAMatchedPressShowsNothing(isCentral: Bool) throws {
    let sim = try Sim(3)
    for other in [1, 2] { isCentral ? sim.connect(0, other) : sim.connect(other, 0) }
    sim.run(3)
    sim.press(0)
    sim.run(58)
    sim.press(1, 2)
    // Both links check at once, a packet each in turn: this is phone 2's opening.
    let late = sim.trace.count + (isCentral ? 7 : 9)
    sim.tamper = { number, data in number == late ? [] : [data] }
    sim.run(1)
    #expect(sim.matched(0, 1) && sim.shown(2).isEmpty)
    guard case .send(let link, let opening)? = sim.effects[2].last else {
        Issue.record("phone 2 sent no opening")
        return
    }
    sim.run(1)
    sim.press(0)
    sim.run(1)
    let before = sim.trace.count
    sim.send(0, .received(LinkID(id: link.id, isCentral: isCentral), opening))
    sim.run(1)
    #expect(sim.matched(0, 1) && sim.shown(2).isEmpty)
    // Nothing more is said. The answering side stays, as after a no; the other can only hang up.
    #expect(sim.trace.count == before)
    #expect(sim.effects[0].closes == (isCentral ? [2] : []))
    // Both presses still live can find each other.
    sim.run(19)
    #expect(sim.shown(0).count == 2 && sim.shown(1).count == 1)
    #expect(sim.shown(2) == Array(sim.shown(0).suffix(1)))
}

/// A link is silent after 25 seconds without a check, and a matched one must not look like that.
@Test func checksGoOnSoonAfterAMatch() throws {
    let sim = try Sim()
    sim.connect(0, 1)
    sim.press(0, 1)
    sim.run(3)
    #expect(sim.matched(0, 1))
    let before = sim.trace.count
    sim.run(21)
    #expect(sim.trace.count > before)
}
