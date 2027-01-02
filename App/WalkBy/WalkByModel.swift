#if WALK_BY
import IOICore
import IOIWire
import Observation
import UIKit
import WalkBy

/// Runs walk-by while its screen is open: events into the engine, its effects out to Bluetooth, the screen and disk.
@MainActor @Observable
final class WalkByModel {
    /// What the match screen shows. Nothing is logged unless they ask: friends would see the day's
    /// count go up right after.
    struct Found: Equatable {
        let match: Match
        /// Not for the practice person, or a match opened again from the list.
        var canLog = false
        var logged: LogResult?
        /// What "Same on both" would mark. Nil for the practice person, or a match opened again from the list.
        var entry: IOIID?
        /// Their answer: the same on both iPhones, or don't mark it.
        var same: Bool?
        var markFailed = false
    }

    static let noMatch = "No match. Walk-by can miss people, so this doesn't tell you why."

    private(set) var engine: Engine
    var found: Found?
    /// Goes up with each new match, for the haptic.
    private(set) var matchCount = 0
    /// Until the next press.
    private(set) var pressRanOut = false
    private(set) var notice: String?
    /// They pressed before Bluetooth was ready, so the press hasn't started yet.
    private(set) var pressWaiting = false
    /// The entry walk-by was opened from.
    let entry: IOIID?
    private var practice: Practice?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let path: String
    /// Nil in the demo the UI tests run, which asks for no system permissions.
    @ObservationIgnored private let radio: WalkByRadio?
    /// Of its own, so that the tests can hold a message back.
    @ObservationIgnored var isSending: () -> Bool = { false }
    /// Set while the last messages go out before walk-by switches off: the latest it may take.
    @ObservationIgnored private var offBy: Date?
    @ObservationIgnored private var queue: [Engine.Event] = []
    @ObservationIgnored private var draining = false
    @ObservationIgnored private var radiosOn = false
    @ObservationIgnored private var noticeUntil = Date.distantPast
    @ObservationIgnored private var ticking: Task<Void, Never>?

    /// Nil unless the account is an adult's, or when the file can't be read now, so that nothing is
    /// written over it.
    init?(app: AppModel, entry: IOIID? = nil) {
        guard app.isAdult, case .ready(let profile) = app.account else { return nil }
        // In the account's folder, so deleting the account erases it too.
        let path = "accounts/\(profile.id.raw)/walkby"
        let saved: [UInt8]?
        do { saved = try app.disk.read(path) } catch { return nil }
        var loaded = saved.flatMap { try? Engine(saved: Data($0)) }
        if loaded == nil {
            // A damaged file is renamed and kept, as the rest of the app does.
            if saved != nil { try? app.disk.move(path, to: "\(path).damaged-\(app.device.now())") }
            loaded = try? Engine(saved: nil)
        }
        guard let loaded else { return nil }
        self.app = app
        self.entry = entry
        self.path = path
        engine = loaded
        radio = isDemoRun ? nil : WalkByRadio(tuning: loaded.tuning)
        radio?.onEvent = { [weak self] event in self?.send(event) }
        isSending = { [weak self] in self?.radio?.isSending == true }
        // Drops matches older than a day before the list is shown.
        send(.tick)

        let interval = loaded.tuning.tickInterval
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                self?.beat()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// They have ticked the box. The account's own age is checked before this model exists.
    var isConfirmed: Bool { engine.profile?.isAdult == true }

    var bluetoothProblem: String? { radio?.problem }
    var bluetoothRefused: Bool { radio?.isRefused == true }

    /// iOS stops the radios in the background and does not promise to restart them, so do both here.
    var isInBackground = false {
        didSet {
            // Back later, perhaps beside someone else, it must not start by itself.
            if isInBackground {
                pressWaiting = false
                // Nor come back on only to switch off.
                if offBy != nil { send(.setOn(false)) }
            }
            follow()
        }
    }

    var practiceOn: Bool {
        get { practice != nil }
        set {
            guard newValue != practiceOn else { return }
            if newValue {
                practice = try? Practice()
                engine.practiceOn = practice != nil
                send(.tick)
            } else {
                practice = nil
                engine.practiceOn = false
                send(.linkClosed(Practice.link))
            }
        }
    }

    func confirmAdult() {
        send(.setProfile(WalkProfile(isAdult: true)))
    }

    /// Effects are carried out in order. Events raised meanwhile wait their turn.
    func send(_ event: Engine.Event) {
        queue.append(event)
        guard !draining else { return }
        draining = true
        defer { draining = false }
        while !queue.isEmpty {
            let next = queue.removeFirst()
            let now = Date()
            let effects = engine.handle(next, at: now)
            for effect in effects { run(effect) }
            queue += practice?.respond(to: effects, at: now, isOn: engine.isOn) ?? []
            follow()
        }
    }

    /// Switches on first if need be. The press waits for Bluetooth: started sooner, it would run down unheard.
    func press() {
        offBy = nil
        pressWaiting = true
        if engine.isOn { follow() } else { send(.setOn(true)) }
    }

    /// Leaving the screen: the radios go off and a live or waiting press is dropped.
    func stop() {
        ticking?.cancel()
        send(.setOn(false))
    }

    /// Done with this match, but the other iPhone may still be waiting to hear of it: what is queued goes out
    /// first, for at most 2 seconds. Closing, leaving the app and "Switch off" don't wait.
    func finish() {
        if isSending() {
            offBy = offBy ?? Date().addingTimeInterval(2)
        } else {
            send(.setOn(false))
        }
    }

    /// Both pressed.
    func matched(_ match: Match) {
        // The practice person isn't someone you noticed.
        found = Found(match: match, canLog: !match.isPractice && entry == nil, entry: match.isPractice ? nil : entry)
        matchCount += 1
        pressRanOut = false
    }

    /// An ordinary IOI, with nothing about the other person in it.
    func log() {
        guard let shown = found, shown.canLog, shown.logged == nil else { return }
        let result = app.log()
        found?.logged = result
        if case .logged(let entry) = result { found?.entry = entry.id }
    }

    /// Only "Same on both" marks the entry, and only the one this match was made for.
    func compared(same: Bool) {
        guard let shown = found, let id = shown.entry, shown.same == nil else { return }
        if same, !app.setMutual(id, true) {
            found?.markFailed = true
            return
        }
        found?.same = same
        // Opened for this one entry, so there is nobody left to look for.
        if entry != nil { finish() }
        // The other answer is not read out beside them.
        if same { announceResult("Marked as Mutual") }
    }

    func beat(at now: Date = Date()) {
        if let offBy, !isSending() || now >= offBy { send(.setOn(false)) }
        send(.tick)
        radio?.tick()
        if notice != nil, now > noticeUntil { notice = nil }
    }

    /// Radios and the screen timer follow the on switch, and rest while the app is in the background.
    private func follow() {
        let wanted = engine.isOn && !isInBackground
        if wanted != radiosOn {
            radiosOn = wanted
            if wanted { radio?.start() } else { radio?.stop() }
            UIApplication.shared.isIdleTimerDisabled = wanted
        }
        if !engine.isOn { offBy = nil }
        if engine.pressUntil != nil || !engine.isOn { pressRanOut = false }
        // Expired.
        if let shown = found?.match, !engine.matches.contains(where: { $0.id == shown.id }) { found = nil }
        startWaitingPress()
    }

    private func startWaitingPress() {
        guard pressWaiting else { return }
        if !engine.isOn || (bluetoothProblem != nil && !practiceOn) {
            // The screen says why. It must not go off by itself once Bluetooth is back.
            pressWaiting = false
        } else if practiceOn || radio == nil || (radiosOn && radio?.isReady == true)
                    // With none left the engine refuses it, and there is nothing to wait for.
                    || engine.pressesLeft(at: Date()) == 0 {
            pressWaiting = false
            send(.press)
        }
    }

    private func run(_ effect: Engine.Effect) {
        switch effect {
        case let .send(link, data):
            radio?.send(data, on: link)
        case let .close(link, retryAfter):
            radio?.close(link, retryAfter: retryAfter)
        case let .matched(match):
            matched(demoPartner ? Match(id: match.id, at: match.at, isPractice: false) : match)
        case .pressEnded:
            pressRanOut = true
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            UIAccessibility.post(notification: .announcement, argument: Self.noMatch)
        case let .refused(reason):
            notice = text(for: reason)
            noticeUntil = Date().addingTimeInterval(6)
        case let .save(data):
            do {
                // Sealed: unreadable while the iPhone is locked, and kept out of backups.
                try app.disk.write(path, [UInt8](data), .sealed)
            } catch {
                notice = "Couldn't save. Free some space on this iPhone."
                noticeUntil = Date().addingTimeInterval(6)
            }
        }
    }

    private func text(for reason: Refusal) -> String {
        switch reason {
        case .notSetUp: "Confirm your age first."
        case .off: "Walk-by is off."
        case .alreadyPressed: "Already pressed."
        case let .limit(until):
            // From an entry the screen may be held up next to someone: not how often you pressed.
            (entry == nil ? "Three an hour. " : "")
                + "Next one in \(max(1, Int((until.timeIntervalSinceNow / 60).rounded(.up)))) min."
        }
    }
}
#endif
