import IOIBackend
import IOICore
import IOIPrivate
import IOIWire
import Observation

/// Everything the screens read and do. Call `start()` once, `refresh()` on return to the foreground.
@MainActor @Observable
final class AppModel {
    @ObservationIgnored let backend: any Backend
    @ObservationIgnored let disk: any Disk
    @ObservationIgnored let coder: any Coder
    @ObservationIgnored let device: any Device
    /// The Keychain outlives an uninstall, so a new install ends the session it finds there.
    @ObservationIgnored private let newInstallSignsOut: Bool

    private var index = PhoneIndex()
    private var state = AccountState()
    /// `entries`, and the list it was made from: a screen reads it several times, each a sort of years of logs.
    @ObservationIgnored private var sorted: (from: [Entry], live: [Entry]) = ([], [])
    @ObservationIgnored private var indexLoaded = false
    @ObservationIgnored private var indexUnsaved = false
    @ObservationIgnored private var loadedFolder: String?
    @ObservationIgnored private var switching = false
    @ObservationIgnored private var sessionVersion = 0
    /// The sign-out of a session that must not be used, while it runs.
    @ObservationIgnored private var ending: Task<Void, Never>?
    @ObservationIgnored private var deletionsAsked = 0
    /// For `contact(_:)` only, which screens call once per row. Writes always read the file.
    @ObservationIgnored private var contacts: ContactBook?
    /// For what screens show, once per row. Writes always read the file.
    @ObservationIgnored private var answers: AwkwardnessBook?
    /// Tells screens that answers changed.
    private var awkwardnessSaves = 0
    /// The same two for the Mutual marks.
    @ObservationIgnored private var mutual: Set<IOIID>?
    private var mutualSaves = 0
    private var uploading: Task<Void, Never>?
    /// Selfie files to remove once the entry that stopped naming them is saved.
    @ObservationIgnored private var unnamed: [String] = []
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    /// Bumped by each change friends' data must reflect; an answer asked for before it is dropped.
    @ObservationIgnored private var socialVersion = 0
    /// Bumped after entries were sent: the scores count them.
    @ObservationIgnored private var sends = 0
    /// The last fetch of friends' data, when all of it arrived.
    @ObservationIgnored private var fetched: (user: UserID, at: Int, day: Int, version: Int, sends: Int)?
    private var started = false
    private var profileChecked = false
    private var offline = false
    private var saveFailed = false
    private var lastSynced: Int?
    /// Waiting because the server called them too early, so it doesn't have them at all.
    private(set) var early: Set<IOIID> = []
    /// The latest Post of these got an answer, and they are not posted. Other things may still be true of them.
    private(set) var notPosted: Set<IOIID> = []

    private(set) var requests: [Profile] = []
    private(set) var blocked: [Profile] = []
    /// Set when a "Finish your entry?" notification is tapped.
    var openEntry: IOIID?
    /// The day whose evening note was tapped.
    var openRecap: Int?

    init(backend: any Backend, disk: any Disk, coder: any Coder, device: any Device, newInstallSignsOut: Bool = false) {
        self.backend = backend
        self.disk = disk
        self.coder = coder
        self.device = device
        self.newInstallSignsOut = newInstallSignsOut
        load()
    }

    // MARK: - What screens show

    var account: AccountStatus {
        if !started { return .loading }
        if !index.signedIn { return .signedOut }
        if let profile = state.profile { return .ready(profile) }
        return profileChecked ? .needsProfile : .loading
    }

    /// Signed out, and this phone erased an account the server may still have.
    var deletionUnconfirmed: Bool { !index.signedIn && index.unconfirmed != nil }
    /// Signed in to that account again: it still exists, and only `deleteAccount` removes it.
    var deletionUnfinished: Bool { me != nil && me == index.unconfirmed }
    /// They keep the account, or have read the note.
    func dismissDeletionNote() {
        index.unconfirmed = nil
        // Otherwise signing out later would still erase this phone's copy.
        index.deleting = nil
        saveIndex()
    }

    /// By the birth date the server holds, unless the system said otherwise. False until it has said so once; kept for offline, and with the
    /// account's own files, so it goes when they do.
    var isAdult: Bool { !hidden && state.profile != nil && state.adult == true && index.systemMinor != true }

    var isUnderAge: Bool { index.underAge }
    var isUnderAgeAccountKept: Bool { index.underAgeAccount == true }

    /// Signed out after having had an account: nothing of it is shown.
    private var hidden: Bool { index.last != nil && !index.signedIn }
    private var me: UserID? { index.signedIn ? index.last : nil }

    var today: Int {
        let now = device.now()
        return dayNumber(at: now, utcOffset: device.utcOffset(at: now))
    }

    /// Until the server has answered once, an empty list doesn't mean there is nothing.
    var checkingEarlier: Bool { !hidden && state.needsRestore }

    /// Newest first.
    var entries: [Entry] {
        if hidden { return [] }
        let all = state.entries
        // Instant while the list is untouched, so it can't go stale.
        if sorted.from != all { sorted = (all, Self.newestFirst(all)) }
        return sorted.live
    }

    var todayEntries: [Entry] {
        // `today` once: it asks for the time zone.
        Self.entries(entries, on: today)
    }

    // These run over every entry ever logged. Nonisolated, because a closure written in this
    // main-actor class checks the actor on each call.
    private nonisolated static func newestFirst(_ all: [Entry]) -> [Entry] {
        all.filter { !$0.deleted }.sorted { $0.occurredAt > $1.occurredAt }
    }

    private nonisolated static func entries(_ all: [Entry], on day: Int) -> [Entry] {
        all.filter { dayNumber(at: $0.occurredAt, utcOffset: $0.utcOffset) == day }
    }

    /// The next one to send: deletions first, so a freed place in the day is free on the server too.
    private nonisolated static func nextToSend(_ state: AccountState, tried: [IOIID: Entry]) -> Entry? {
        let pending = state.pending
        return state.entries
            .filter { pending.contains($0.id) && tried[$0.id] != $0 }
            .min { ($0.deleted ? 0 : 1, $0.occurredAt) < ($1.deleted ? 0 : 1, $1.occurredAt) }
    }

    func day(of entry: Entry) -> Int { dayNumber(at: entry.occurredAt, utcOffset: entry.utcOffset) }

    /// The first follow-up step still open, or nil ("Finish" is hidden).
    func step(_ entry: Entry) -> Step? {
        nextStep(entry, hasContact: contact(entry.id) != nil, now: device.now())
    }

    /// Answers and selfie can still change.
    func canEdit(_ entry: Entry) -> Bool { !entry.deleted && device.now() - entry.occurredAt <= editWindow }

    /// The day's recap, oldest first. No contacts, no selfies.
    func recap(day: Int) -> [SharedIOI] {
        entries.reversed().filter { self.day(of: $0) == day }.compactMap(\.shared)
    }

    /// Whether `lastWeek` has anything to play. Cheap enough for every redraw, unlike building it.
    /// `feed` is the screen's copy, so it isn't built twice.
    func hasLastWeek(feed: [FriendRecap]) -> Bool {
        guard case .ready = account else { return false }
        let monday = weekStart(ofDay: today) - 7
        let week = monday..<(monday + 7)
        // Newest first, so this stops just before last week: no clock offset reaches a day further.
        let recent = entries.prefix { $0.occurredAt >= (monday - 1) * 86400 }
        return recent.contains { week.contains(day(of: $0)) }
            || feed.contains { recap in week.contains(recap.day) && !blocked.contains { $0.id == recap.owner.id } }
    }

    private var friendsHidden: Bool { hidden || ageUntold }
    var friends: [Profile] { friendsHidden ? [] : state.social.friends }
    var socialUpdatedAt: Int? { friendsHidden ? nil : state.social.updatedAt }

    var week: [LeaderboardRow] {
        guard !friendsHidden, state.social.weekStart == weekStart(ofDay: today) else { return [] }
        return leaderboard(state.social.week, me: me)
    }

    var allTime: [LeaderboardRow] { friendsHidden ? [] : leaderboard(state.social.allTime, me: me) }

    /// Friends' posted days, newest first.
    var feed: [FriendRecap] {
        guard !friendsHidden else { return [] }
        let social = state.social
        let profiles = Dictionary(social.friends.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var groups: [UserID: [Int: [SharedIOI]]] = [:]
        for item in social.feed where item.owner != me {
            let day = dayNumber(at: item.entry.occurredAt, utcOffset: item.entry.utcOffset)
            groups[item.owner, default: [:]][day, default: []].append(item.entry)
        }
        var reacted: [UserID: [Int: [AccountState.Reacted]]] = [:]
        for reaction in social.reactions { reacted[reaction.owner, default: [:]][reaction.day, default: []].append(reaction) }
        return groups.flatMap { owner, days -> [FriendRecap] in
            guard let profile = profiles[owner] else { return [] }
            return days.map { day, entries in
                let reactions = reacted[owner]?[day] ?? []
                return FriendRecap(owner: profile, day: day, entries: entries.sorted { $0.occurredAt < $1.occurredAt },
                                   reactions: reactions.map(\.kind), mine: reactions.first { $0.from == me }?.kind)
            }
        }.sorted { ($1.day, $0.owner.name, $0.owner.id.raw) < ($0.day, $1.owner.name, $1.owner.id.raw) }
    }

    /// This week's card with a friend, and who is known to have done it. None with someone reported.
    func card(with friend: UserID) -> WeekCard? {
        guard let me, !isAgeHeld, state.reported?.contains(friend) != true else { return nil }
        let week = weekStart(ofDay: today)
        let ticks = (state.social.ticks ?? []).filter { $0.friend == friend && $0.week == week }
        let mine = ticks.contains { $0.from == me }
        return WeekCard(week: week, number: weekCard(me, friend, week: week), mine: mine,
                        both: mine && ticks.contains { $0.from == friend })
    }

    /// Friends' reactions to my recap of that day.
    func reactionsToMe(day: Int) -> [ReceivedReaction] {
        state.social.reactions.filter { $0.owner == me && $0.day == day && $0.from != me }.compactMap { reaction in
            friends.first { $0.id == reaction.from }.map { ReceivedReaction(from: $0, kind: reaction.kind) }
        }
    }

    var sync: SyncStatus {
        SyncStatus(waiting: hidden ? [] : state.pending,
                   refused: hidden ? [] : state.refused.sorted { $0.raw < $1.raw },
                   isSyncing: uploading != nil, offline: offline, saveFailed: saveFailed, lastSynced: lastSynced)
    }

    // MARK: - Entries

    /// Logs now, or at an earlier time.
    @discardableResult
    func log(at: Int? = nil) -> LogResult {
        guard !hidden, load(), !isAgeHeld else { return .unavailable }
        let now = device.now()
        let when = at ?? now
        guard when <= now, now - when <= editWindow else { return .outOfRange }
        let offset = device.utcOffset(at: when)
        switch canLog(at: when, utcOffset: offset, existing: state.entries) {
        case .tooSoon: return .tooSoon
        case .dayFull: return .dayFull
        case .ok: break
        }
        let entry = Entry(id: IOIID(raw: device.makeID()), occurredAt: when, loggedAt: now,
                          utcOffset: offset, source: .phone)
        change {
            $0.entries.append(entry)
            $0.dirty.insert(entry.id)
        }
        tellWatch()
        kick()
        return .logged(entry)
    }

    /// `.unanswered` is Skip. Anything but yes also erases the contact, so confirm with the user first.
    @discardableResult
    func answer(_ id: IOIID, approached: Answer) -> Bool {
        guard let entry = editable(id), canEdit(entry) else { return false }
        if approached != .yes {
            setContact(nil, for: id)
            // The guess was made beforehand and stays; how it was no longer applies.
            if let old = awkwardnessBook()?.get(id) { setAwkwardness(Awkwardness(expected: old.expected), for: id) }
        }
        update(id, upload: true) {
            $0.approached = approached
            if approached != .yes { $0.gotContact = .unanswered }
        }
        return true
    }

    /// Stays on this phone.
    @discardableResult
    func answer(_ id: IOIID, gotContact: Answer) -> Bool {
        guard let entry = editable(id), canEdit(entry), entry.approached == .yes else { return false }
        if gotContact != .yes { setContact(nil, for: id) }
        update(id, upload: false) { $0.gotContact = gotContact }
        return true
    }

    func contact(_ id: IOIID) -> Contact? {
        if hidden { return nil }
        if contacts == nil { contacts = contactBook() }
        return contacts?.get(id)
    }

    /// Call when the phone may have locked: the files can't be read then, so no copy stays in memory.
    func forgetContacts() {
        contacts = nil
        answers = nil
        mutual = nil
    }

    /// Every contact of this account, in one write.
    func deleteAllContacts() {
        guard !hidden, load() else { return }
        // Removing works on a full disk, where writing an empty book would not.
        disk.remove("\(folder)/contacts")
        forgetContacts()
    }

    /// Empty text removes the contact. Editable after the 48 h lock once "got contact" is yes.
    @discardableResult
    func setContact(_ id: IOIID, _ kind: Contact.Kind, _ text: String) -> ContactResult {
        guard let entry = editable(id), entry.approached == .yes,
              entry.gotContact == .yes || canEdit(entry) else { return .unavailable }
        if text.allSatisfy(\.isWhitespace) { return setContact(nil, for: id) ? .saved : .unavailable }
        guard let value = validContact(kind, text) else { return .invalid }
        guard setContact(Contact(kind: kind, value: value), for: id) else { return .unavailable }
        update(id, upload: false) { $0.gotContact = .yes }
        return .saved
    }

    // MARK: - Expected and actual. Stays on this phone.

    func awkwardness(_ id: IOIID) -> Awkwardness? {
        _ = awkwardnessSaves
        return hidden ? nil : shownAnswers()?.get(id)
    }

    /// A guess counts only before the approach is answered for, and on an entry just logged:
    /// later than that it is mostly memory.
    func canGuess(_ entry: Entry) -> Bool {
        !hidden && !entry.deleted && entry.approached == .unanswered && !isLate(entry)
            && device.now() - entry.occurredAt <= 600
    }

    /// nil takes it back.
    @discardableResult
    func guess(_ id: IOIID, expected: Int?) -> Bool {
        guard let entry = editable(id), canGuess(entry),
              expected.map(AwkwardnessBook.scale.contains) ?? true else { return false }
        return setAwkwardness(expected.map { Awkwardness(expected: $0) }, for: id)
    }

    /// Only beside a guess: one without the other says nothing. nil takes it back.
    @discardableResult
    func rate(_ id: IOIID, was: Int?) -> Bool {
        guard let entry = editable(id), canEdit(entry), entry.approached == .yes,
              was.map(AwkwardnessBook.scale.contains) ?? true,
              var answer = awkwardnessBook()?.get(id) else { return false }
        answer.was = was
        return setAwkwardness(answer, for: id)
    }

    /// My two averages, or nil until there are enough answers.
    var awkwardnessAverages: (count: Int, expected: Int, was: Int)? {
        _ = awkwardnessSaves
        let approached = entries.filter { $0.approached == .yes }.map(\.id)
        return hidden ? nil : shownAnswers()?.averages(of: approached)
    }

    // MARK: - Mutual. The ids of entries they marked, in a file of its own that stays on this phone.

    func isMutual(_ id: IOIID) -> Bool {
        _ = mutualSaves
        guard isAdult else { return false }
        if mutual == nil { mutual = mutualMarks() }
        return mutual?.contains(id) == true
    }

    /// At any time, also after the 48 hours. False, with nothing changed, when it can't be saved.
    func setMutual(_ id: IOIID, _ on: Bool) -> Bool {
        guard isAdult, editable(id) != nil else { return false }
        // The entry first: a mark must not outlive one that a relaunch would lose.
        if on, saveFailed, !change({ _ in }) { return false }
        return saveMutual(id, on)
    }

    /// `jpeg` must already be stripped of metadata. It is never uploaded.
    @discardableResult
    func setSelfie(_ id: IOIID, jpeg: [UInt8]) -> Bool {
        guard let entry = editable(id), canEdit(entry) else { return false }
        let now = device.now()
        let name = "\(id.raw)-\(now).jpg"
        do { try disk.write("\(folder)/selfies/\(name)", jpeg, .sealed) } catch { return false }
        update(id, upload: false) {
            $0.selfieFile = name
            $0.selfieAt = now
        }
        if entry.selfieFile != name { removeSelfie(entry) }
        return true
    }

    /// Takes the selfie and nothing else, from an entry of any age. False, with the selfie kept, when
    /// that can't be saved.
    @discardableResult
    func deleteSelfie(_ id: IOIID) -> Bool {
        guard let entry = editable(id), let i = state.entries.firstIndex(where: { $0.id == id }) else { return false }
        let saved = change {
            $0.entries[i].selfieFile = nil
            $0.entries[i].selfieAt = nil
        }
        // Not left for the next save: the screen would say it was gone, and a kill would bring it back.
        guard saved else {
            state.entries[i] = entry
            return false
        }
        removeSelfie(entry)
        return true
    }

    /// Where the entry's selfie is, relative to the data folder.
    func selfiePath(_ entry: Entry) -> String? {
        hidden ? nil : entry.selfieFile.map { "\(folder)/selfies/\($0)" }
    }

    func delete(_ id: IOIID) {
        guard let entry = editable(id) else { return }
        delete([entry], upload: true)
    }

    private func delete(_ removed: [Entry], upload: Bool) {
        guard !removed.isEmpty else { return }
        let ids = Set(removed.map(\.id))
        // Before the save: killed right after it, the app would leave a prompt for a deleted entry.
        for id in ids { device.removeNotification(id) }
        dropEveningNotes(for: removed, ids: ids)
        // A refresh can bring a year of deletions together. Save the log once.
        let saved = change { state in
            for i in state.entries.indices where ids.contains(state.entries[i].id) {
                state.entries[i].deleted = true
                state.entries[i].selfieFile = nil
                state.entries[i].selfieAt = nil
            }
            state.hiding?.subtract(ids)
            for id in ids { state.postKeys?[id] = nil }
            state.refused.subtract(ids)
            if upload { state.dirty.formUnion(ids) }
        }
        // Unsaved, the entries would be back after a relaunch. Keep their files until the next save.
        for entry in removed {
            removeSelfie(entry)
            if saved {
                setContact(nil, for: entry.id)
                setAwkwardness(nil, for: entry.id)
                saveMutual(entry.id, false)
            }
        }
        if let openEntry, ids.contains(openEntry) { self.openEntry = nil }
        tellWatch()
        if upload { kick() }
    }

    /// Shows that day's entries to friends, as they are now.
    /// False, with nothing marked, when it can't be saved.
    @discardableResult
    func postDay(_ day: Int) async -> Bool {
        guard !hidden, load() else { return false }
        let before = state
        let saved = change { state in
            for i in state.entries.indices where !state.entries[i].deleted && self.day(of: state.entries[i]) == day {
                state.entries[i].posted = true
                let id = state.entries[i].id
                if state.refused.contains(id) { state.dirty.insert(id) }
                state.queuePost(id, operation: device.makeID())
                notPosted.remove(id)
            }
            state.unposting?.remove(day)
        }
        // Left marked, the next save would send it though the app said it wasn't posted.
        guard saved else {
            state = before
            return false
        }
        await upload()
        return true
    }

    /// Whether all of that day is posted. With an entry added since, there is something to post again.
    func isPosted(day: Int) -> Bool {
        let mine = Self.entries(entries, on: day)
        return !mine.isEmpty && mine.allSatisfy(\.posted)
    }

    /// Whether friends can get any of that day, so it can be taken back.
    func isSharing(day: Int) -> Bool { Self.entries(entries, on: day).contains(where: \.posted) }

    /// Takes a posted day back from friends and keeps its entries.
    func unpostDay(_ day: Int) async -> UnpostResult {
        guard !hidden, load() else { return .unsaved }
        let user = me
        let before = state
        let saved = change { state in
            for i in state.entries.indices where !state.entries[i].deleted && state.entries[i].posted
                && self.day(of: state.entries[i]) == day {
                Self.unpost(i, in: &state)
            }
            state.unposting = (state.unposting ?? []).union([day])
        }
        // Unsaved, a relaunch would bring the post back: leave it showing as posted, to try again.
        guard saved else {
            state = before
            return .unsaved
        }
        notPosted.subtract(Self.entries(entries, on: day).map(\.id))
        await upload()
        // Also when a send already under way was joined: it had looked before this was asked.
        if me == user, state.unposting?.contains(day) == true { await upload() }
        guard me == user, state.unposting?.contains(day) != true else { return .waiting }
        // One the server never took has nothing to hide.
        let ids = Set(Self.entries(state.entries, on: day).filter { !$0.posted }.map(\.id))
        return ids.subtracting(early).isDisjoint(with: state.pending) ? .done : .waiting
    }

    private nonisolated static func unpost(_ i: Int, in state: inout AccountState) {
        state.entries[i].posted = false
        state.hiding = (state.hiding ?? []).union([state.entries[i].id])
        state.postKeys?[state.entries[i].id] = nil
    }

    /// One entry, or deletion of one, sent by the watch. It is confirmed to the watch only once saved
    /// (or refused for good); until then the watch keeps it and sends it again.
    func receive(_ bytes: [UInt8]) {
        guard load(), let sent = coder.decode(Entry.self, from: bytes) else { return }
        var owner: UserID?
        var wiped = false
        if let stamp = sent.watchStamp {
            if stamp != index.watchStamp {
                // One this phone doesn't know was made by another iPhone, or before a damaged index: it names its account.
                owner = index.switches?.first { $0.stamp == stamp }?.from ?? Self.account(inStamp: stamp)
                // Erased here and not back since: a stamp another iPhone gave must not bring its folder back.
                // The erased account's own stamp, kept in `switches`, is all there is to know it by.
                if let user = owner, user != index.last, disk.list("accounts/\(user.raw)").isEmpty,
                   index.switches?.contains(where: { $0.from == Self.nobody && Self.account(inStamp: $0.stamp ?? "") == user }) == true {
                    owner = Self.nobody
                }
            }
        } else {
            // From an older watch app: only the clock can tell.
            owner = index.switches?.first { sent.loggedAt < $0.at }?.from
            // A deletion drops older entries, except another account's that is still on this phone.
            let kept = owner.map { !disk.list("accounts/\($0.raw)").isEmpty } ?? false
            wiped = !kept && index.wipedAt.map { sent.loggedAt < $0 } ?? false
        }
        if Self.isSafe(sent.id) && !wiped && owner != Self.nobody {
            guard store(sent, in: owner.map { "accounts/\($0.raw)" } ?? folder) else { return }
        }
        let key = sent.deleted ? "\(sent.id.raw)!" : sent.id.raw
        // The context only keeps the latest, so recent keys are all sent every time. A dropped one is resent.
        index.confirmed = Array(((index.confirmed ?? []).filter { $0 != key } + [key]).suffix(100))
        saveIndex()
        tellWatch()
    }

    /// Into the account that was on this phone when it was logged, which needn't be the current one.
    private func store(_ sent: Entry, in home: String) -> Bool {
        let current = home == folder
        var other = AccountState(needsRestore: true)
        if !current {
            do { other = try read(AccountState.self, "\(home)/state") ?? other } catch { return false }
        }
        let existing = current ? state.entries : other.entries
        let before = existing.first { $0.id == sent.id }
        // Only what the watch can know is taken from it.
        var entry = Entry(id: sent.id, occurredAt: sent.occurredAt, loggedAt: sent.loggedAt, utcOffset: sent.utcOffset,
                          source: sent.source == .heartRate ? .heartRate : .watch, deleted: sent.deleted)
        // Limits apply once: a resend must not remove what was already accepted.
        if before == nil && canLog(at: entry.occurredAt, utcOffset: entry.utcOffset, existing: existing) != .ok {
            entry.deleted = true
        }
        let isNew = before == nil && !entry.deleted
        let undone = before?.deleted == false && entry.deleted
        // Also one announced while it couldn't be saved, then refused when sent again.
        if entry.deleted { device.removeNotification(entry.id) }
        let apply = { (state: inout AccountState) in
            state.entries = merge(state.entries, entry)
            if isNew || undone { state.dirty.insert(entry.id) }
        }
        if !current {
            apply(&other)
            let saved = write(other, to: home)
            // Another account's contact and answers go at its next sign-in (`purge`).
            if saved, undone, let file = before?.selfieFile { disk.remove("\(home)/selfies/\(file)") }
            return saved
        }
        if undone, let before { dropEveningNote(of: before) }
        let saved = change(apply)
        if undone, let before {
            removeSelfie(before)
            if saved {
                setContact(nil, for: before.id)
                setAwkwardness(nil, for: before.id)
                saveMutual(before.id, false)
            }
        }
        // One that waited on the watch past its 48 hours has nothing left to finish.
        if isNew && canEdit(entry) && !isAgeHeld && (me != nil || index.last == nil && index.wipedAt == nil) { device.notifyNewEntry(entry.id) }
        kick()
        return saved
    }

    /// "<account>.<random>", so another iPhone the watch moves to can file its entries. Only the random part
    /// tells an account from itself after an erase, and it is all there is before anyone signs in.
    private func newStamp() -> String { (index.last.map { "\($0.raw)." } ?? "") + device.makeID() }

    private static func account(inStamp stamp: String) -> UserID? {
        guard let dot = stamp.lastIndex(of: ".") else { return nil }
        let id = IOIID(raw: String(stamp[..<dot]))
        return isSafe(id) ? UserID(raw: id.raw) : nil
    }

    /// What the watch is to write on its entries. Not until it is saved: a kill would leave it unknown here.
    var watchStamp: String? { indexUnsaved ? nil : index.watchStamp }

    /// Today's count and last log time, so the watch can apply the same limits.
    func tellWatch() {
        tellWidget()
        // Nor does the Watch: zeros would replace the count it has.
        guard indexLoaded, hidden || loadedFolder == folder else { return }
        device.sendToWatch(count: todayEntries.count, lastLoggedAt: entries.first?.occurredAt ?? 0, day: today,
                           saved: index.confirmed ?? [])
    }

    private func tellWidget() {
        // Unread files say nothing either way, so the widget keeps what it has.
        guard indexLoaded else { return }
        guard index.signedIn, !isAgeHeld else { return device.showOnWidget(nil) }
        guard loadedFolder == folder else { return }
        guard state.profile != nil else { return device.showOnWidget(nil) }
        let now = device.now()
        let marks = todayEntries.reversed().map {
            DayMark(occurredAt: $0.occurredAt, utcOffset: $0.utcOffset, approached: $0.approached == .yes, late: isLate($0))
        }
        // The next 04:00, by the clock as it will be then: it may change in the night.
        let roll = (today + 1) * 86400 + 4 * 3600
        let until = roll - device.utcOffset(at: roll - device.utcOffset(at: now))
        device.showOnWidget(WidgetDay(until: until,
                                      marks: marks, full: marks.count >= dailyLimit))
        // Every change passes here, so the evening note follows the day too. One already shown stays.
        if state.evening != true || marks.isEmpty {
            device.eveningNote(day: today, at: nil)
        } else if canHearTonight {
            device.eveningNote(day: today, at: tonight)
        }
    }

    // MARK: - The evening note. The choice stays on this phone.

    /// 20:30 today, by the clock as it will be then.
    private var tonight: Int {
        let local = today * 86400 + 20 * 3600 + 30 * 60
        return local - device.utcOffset(at: local - device.utcOffset(at: device.now()))
    }

    var eveningNote: Bool { !hidden && state.evening == true }
    var canHearTonight: Bool { device.now() < tonight }

    /// False when notifications are off. iOS asks the person once; after that it only answers.
    @discardableResult
    func setEveningNote(_ on: Bool) async -> Bool {
        guard let user = me else { return false }
        if on {
            guard await device.requestNotifications() else { return false }
        }
        guard me == user else { return false }
        // A full phone is not a refusal: the screens read false as notifications off.
        change { $0.evening = on ? true : nil }
        // Flown across the date line or the clock changed: one set for a neighbouring day still waits.
        if !on { for day in [today - 1, today + 1] { device.eveningNote(day: day, at: nil) } }
        return true
    }

    /// A day with nothing left on it has no film to announce. Called before the deletion is saved, so a
    /// kill just after can't leave the note behind.
    private func dropEveningNote(of entry: Entry) {
        dropEveningNotes(for: [entry], ids: [entry.id])
    }

    private func dropEveningNotes(for removed: [Entry], ids: Set<IOIID>) {
        var days = Set(removed.map { day(of: $0) })
        for entry in entries where !ids.contains(entry.id) { days.remove(day(of: entry)) }
        for day in days { device.eveningNote(day: day, at: nil) }
    }

    // MARK: - Account

    func start() async {
        await resume()
        await refresh()
    }

    /// `start()` without asking the server: afterwards `account` is what is saved on this phone.
    func resume() async {
        await reconcile()
        started = true
        tellWidget()
    }

    /// - Parameter returning: back in the app, where a full fetch under a minute old is not repeated.
    func refresh(returning: Bool = false) async {
        await reconcile()
        tellWatch()
        guard let user = me else { return }
        let session = sessionVersion
        let asked = switching ? nil : deletionsAsked
        do {
            let profile = try await backend.myProfile()
            // While the account is being left, no profile means the server is already through with it.
            guard me == user, profile != nil || !switching else { return }
            // Asked to delete, and the server has no profile: finish. With one, nothing is erased.
            if profile == nil && index.deleting == user {
                try? await deleteAccount()
                return
            }
            // The account is still there and in use: that deletion failed, so signing out later erases nothing.
            if profile != nil && index.deleting == user && asked == deletionsAsked && !switching {
                index.deleting = nil
                saveIndex()
            }
            profileChecked = true
            offline = false
            // Writing the whole log takes long after years of it; a failed save is still retried here.
            if state.profile != profile || saveFailed { change { $0.profile = profile } }
            if index.underAge {
                // A sign-in with no profile is all an under-14 can have left behind. Accounts with one stay.
                keepUnderAgeAccount(profile == nil)
                if profile == nil {
                    // A failure leaves the flag, and the next refresh tries again.
                    try? await deleteAccount()
                    return
                }
            }
        } catch BackendError.signedOut {
            // The server has ended this session: show the signed-out screen now.
            await reconcile()
            return
        } catch {
            offline = true
        }
        await upload()
        await refreshDeletions(user, session: session)
        await checkAge()
        if returning && hasFreshSocial { return }
        await refreshSocial()
    }

    private func refreshDeletions(_ user: UserID, session: Int) async {
        guard !switching, !isAgeHeld, me == user, sessionVersion == session, state.profile != nil,
              let first = entries.map({ day(of: $0) }).min() else { return }
        // Offset pages can shift. Only the deletion history proves a removal, and older servers may not expose it.
        guard let removed = try? await backend.myDeletedEntries(fromDay: first), !removed.isEmpty,
              await backend.currentUser() == user, me == user, sessionVersion == session,
              !switching, !isAgeHeld, !Task.isCancelled, load() else { return }
        // Also one refused here, which is what the server says to a change of a deleted entry.
        let ids = Set(removed).subtracting(state.pending)
        let gone = entries.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        delete(gone, upload: false)
        // The scores fetched earlier still count them.
        socialVersion += 1
    }

    private var hasFreshSocial: Bool {
        guard let fetched, !offline, fetched.user == me, fetched.day == today,
              fetched.version == socialVersion, fetched.sends == sends else { return false }
        return (0..<60).contains(device.now() - fetched.at)
    }

    /// A failed ask keeps the last answer.
    private func checkAge() async {
        guard let user = me, state.profile != nil else { return }
        let band: AgeBand?
        do { band = try await backend.myAgeBand() } catch { return }
        guard me == user, state.profile != nil else { return }
        // With a profile, no group means a dispute, perhaps one another phone reported.
        if (band == nil) != isAgeDisputed { noteDispute(band == nil, for: user) }
        #if WALK_BY
        if state.adult != (band == .adult) { change { $0.adult = band == .adult } }
        #endif
    }

    /// False refuses sign-up; under 14 is remembered on this phone.
    func checkBirthDate(_ birthDate: String) -> Bool {
        let now = device.now()
        let offset = device.utcOffset(at: now)
        guard !index.underAge, let years = age(birthDate: birthDate, localDay: (now + offset) / 86400) else { return false }
        if years < 14 { markUnderAge() }
        return years >= 14
    }

    private func markUnderAge() {
        index.underAge = true
        index.invite = nil
        saveIndex()
        tellWatch()
        guard me != nil, state.profile == nil else { return }
        keepUnderAgeAccount(true)
        Task { await refresh() }
    }

    private func keepUnderAgeAccount(_ kept: Bool) {
        index.underAgeAccount = kept ? true : nil
        saveIndex()
    }

    /// The system puts this iPhone's person under 14: nothing is shown, logged here or sent until it says
    /// otherwise. Entries stay, and the watch's are kept for then.
    var isAgeHeld: Bool { index.ageHeld == true }
    /// Nothing logged can be finished here, by the system's range or a birth date. The watch is told.
    var isUnderFourteen: Bool { isAgeHeld || (index.underAge && (me == nil || state.profile == nil)) }
    /// The system's range and the birth date disagree, so the server connects the account with nobody.
    var isAgeDisputed: Bool { me != nil && me == index.ageDisputed }

    /// The birth date now says adult, but the system's last answer was under 18: worth asking again.
    var isHeldAsMinor: Bool { state.adult == true && index.systemMinor == true }
    /// Whom a system age check is about, empty when signed out. nil while that isn't known, halfway
    /// through sign-up, which ends by asking, and when a typed birth date has already refused them.
    var ageCheckSubject: String? {
        switch account {
        case .loading, .needsProfile: nil
        case .signedOut: isUnderAge ? nil : ""
        case .ready(let profile): profile.id.raw
        }
    }

    /// The system's latest answer, kept until it gives another. It is about whoever holds this iPhone, not one account.
    private var rememberedBand: AgeBand? {
        isAgeHeld ? .under14 : index.systemMinor.map { $0 ? .teen : .adult }
    }

    private func remember(_ band: AgeBand) {
        if band != rememberedBand {
            index.ageTold = nil
            fetched = nil
            requests = []
        }
        index.ageHeld = band == .under14 ? true : nil
        index.systemMinor = band != .adult
        saveIndex()
    }

    /// The server has yet to compare this account with the system's answer.
    private var ageUntold: Bool { me != nil && rememberedBand != nil && index.ageTold != me }

    /// Before anything that shows people to each other. Throws while the server can't be told.
    private func tellAge() async throws {
        while ageUntold, state.profile != nil, let band = rememberedBand { try await reportAge(band) }
    }

    private func reportAge(_ band: AgeBand) async throws {
        guard let user = me, await backend.currentUser() == user else { throw BackendError.signedOut }
        let agrees = try await backend.reportAgeBand(band)
        // The system may have given another answer meanwhile.
        guard me == user, band == rememberedBand else { return }
        index.ageTold = user
        noteDispute(!agrees, for: user)
    }

    private func noteDispute(_ disputed: Bool, for user: UserID) {
        let isNew = disputed && !isAgeDisputed
        index.ageDisputed = disputed ? user : nil
        saveIndex()
        socialVersion += 1
        // Friends fetched earlier must not stay on screen if the next fetch fails.
        guard isNew else { return }
        requests = []
        changeSocial { $0 = .init() }
    }

    /// A range the system shared outside sign-up. A decline or an error never gets here, so changes nothing.
    func systemAnswered(_ band: AgeBand) async {
        // An unread index can't be saved, and would be overwritten.
        guard load() else { return }
        remember(band)
        tellWatch()
        if isAgeHeld {
            for entry in entries where canEdit(entry) { device.removeNotification(entry.id) }
            device.removeAllNotifications()
        } else {
            kick()
        }
        // Sent even when it is the same again: another phone may have said otherwise since.
        // A new one that doesn't get through is sent before friends are next fetched.
        guard let user = me, state.profile != nil else { return }
        let told = (try? await reportAge(band)) != nil
        guard me == user, told || ageUntold else { return }
        await refreshSocial()
    }

    /// `creating` false is "I have an account": no user is made, and an unknown email fails at the code.
    func sendCode(email: String, creating: Bool) async throws {
        if index.underAge { throw AccountError.underAge }
        try await backend.sendCode(email: email, creating: creating)
    }

    func verify(email: String, code: String) async throws {
        if index.underAge { throw AccountError.underAge }
        await halt()
        defer { switching = false }
        // A sign-out still running would otherwise end the new session.
        await ending?.value
        let user = try await backend.verify(email: email, code: code)
        // The new session has replaced whatever was to be ended.
        index.endSession = nil
        switchTo(user)
        switching = false
        started = true
        await refresh()
        // A new phone signing in to an account never passes the screen that asks.
        if case .ready = account { _ = await device.requestNotifications() }
    }

    func createProfile(name: String, birthDate: String, systemBand: AgeBand?) async throws {
        if systemBand == .under14 { markUnderAge() }
        guard systemBand != .under14, checkBirthDate(birthDate) else { throw AccountError.underAge }
        // Kept, so that declining the next time doesn't take back an earlier answer.
        if let systemBand { remember(systemBand) }
        let band = rememberedBand
        let user = me
        let profile: Profile
        do {
            profile = try await backend.createProfile(name: name, birthDate: birthDate, systemBand: band)
        } catch BackendError.rejected {
            // A second attempt is always refused, so a lost first answer looks like this.
            await refresh()
            if state.profile != nil { return }
            throw BackendError.rejected
        }
        guard me == user else { return }
        // The server compared the two before it made the profile.
        if band != nil && band == rememberedBand {
            index.ageTold = user
            saveIndex()
        }
        change { $0.profile = profile }
        await upload()
        await checkAge()
        await refreshSocial()
    }

    func signOut() async throws {
        // Without a profile this is "Use another email": the invite is still for the same person.
        let settingUp = account == .needsProfile
        await halt()
        defer { switching = false }
        try await backend.signOut()
        // It was opened by this account, so the next one isn't offered it. A session that only
        // expired keeps it: the link may be what launched the app.
        if !settingUp { index.invite = nil }
        forgetSession()
    }

    /// A refusal as signed out means this iPhone's session was ended first: it is dropped here too.
    func signOutOthers() async throws {
        let user = me
        do { try await backend.signOutOthers() } catch BackendError.signedOut {
            // The answer is about the session that asked, not one started since.
            guard me == user else { throw BackendError.signedOut }
            try? await backend.signOut()
            await reconcile()
            throw BackendError.signedOut
        }
    }

    /// Removes the server data, then this account's data on the phone. Safe to retry.
    func deleteAccount() async throws {
        guard let user = me else { throw BackendError.signedOut }
        await halt()
        defer { switching = false }
        // Remembered first: the answer can be lost after the server has deleted.
        index.deleting = user
        deletionsAsked += 1
        saveIndex()
        try await backend.deleteAccount()
        // Remembered before erasing, so `load` finishes the job if the app is killed here.
        if index.unconfirmed == user { index.unconfirmed = nil }
        // Signed out meanwhile, which erased it already: this must not erase whoever came next.
        guard me == user else { return saveIndex() }
        index.deleted = true
        saveIndex()
        load()
        await endSession()
        forgetSession()
    }

    /// Tried again at the next `reconcile` if it fails.
    private func endSession() async {
        if let ending { return await ending.value }
        let task = Task {
            if (try? await backend.signOut()) != nil {
                index.endSession = nil
                saveIndex()
            }
            ending = nil
        }
        ending = task
        await task.value
    }

    /// They asked to delete and the session is gone before the server confirmed: erase anyway, and say so.
    private func eraseIfAbandoned() {
        guard let user = index.deleting, user == index.last else { return }
        // Under 14 cannot sign in to check.
        if !index.underAge { index.unconfirmed = user }
        index.deleted = true
        saveIndex()
        load()
    }

    /// Stands for an erased account in `switches`.
    private static let nobody = UserID(raw: "erased")

    /// Removes the account that is current on this phone.
    private func erase() {
        disk.remove(folder)
        disk.remove("local")
        let now = device.now()
        // Watch entries from the erased account's time go nowhere; other accounts' keep their way home.
        let switches = (index.switches ?? []).map {
            $0.from == index.last ? .init(at: $0.at, from: Self.nobody, stamp: $0.stamp) : $0
        }
        // The age holds are about the person holding this iPhone, so they outlast the account.
        index = PhoneIndex(underAge: index.underAge, ageHeld: index.ageHeld, systemMinor: index.systemMinor, wipedAt: now,
                           switches: switches + [.init(at: now, from: Self.nobody, stamp: index.watchStamp)],
                           watchStamp: device.makeID(), endSession: true, unconfirmed: index.unconfirmed)
        device.showOnWidget(nil)
        // Also when this finishes a deletion at launch.
        device.removeAllNotifications()
        saveIndex()
        loadedFolder = nil
    }

    func requestNotifications() async -> Bool { await device.requestNotifications() }

    // MARK: - Friends

    /// Overlapping calls share one fetch, which starts over if something changed while it ran.
    func refreshSocial() async {
        if let refreshing { return await refreshing.value }
        let task = Task {
            await fetchSocial()
            refreshing = nil
        }
        refreshing = task
        await task.value
    }

    /// Whatever arrives is kept; what fails stays as it was.
    private func fetchSocial() async {
        let backend = backend
        while let user = me, state.profile != nil {
            do { try await tellAge() } catch {
                offline = true
                return
            }
            let version = socialVersion
            let sends = sends
            let today = today
            let monday = weekStart(ofDay: today)
            async let friendsAnswer = try? backend.friends()
            async let weekAnswer = try? backend.stats(fromDay: monday, toDay: monday + 6)
            // A friend further east can already be on tomorrow.
            async let allTimeAnswer = try? backend.stats(fromDay: 0, toDay: today + 1)
            async let feedAnswer = try? backend.feed(fromDay: today - 13)
            async let reactionsAnswer = try? backend.reactions(fromDay: today - 13)
            async let ticksAnswer = try? backend.cardTicks(week: monday)
            async let requestsAnswer = try? backend.requests()
            async let blockedAnswer = try? backend.blocked()
            let (friends, week, allTime) = await (friendsAnswer, weekAnswer, allTimeAnswer)
            let (feed, reactions) = await (feedAnswer, reactionsAnswer)
            let (requests, blocked) = await (requestsAnswer, blockedAnswer)
            let ticks = await ticksAnswer
            guard me == user, version == socialVersion else { continue }
            if let requests { self.requests = requests }
            if let blocked { self.blocked = blocked }
            let complete = friends != nil && week != nil && allTime != nil && feed != nil && reactions != nil
                && requests != nil && blocked != nil && ticks != nil
            offline = !complete
            fetched = complete ? (user, device.now(), today, version, sends) : nil
            // A friend who is gone: a request sent earlier is not still waiting for them.
            if let friends, !Set(state.social.friends.map(\.id)).isSubset(of: friends.map(\.id)) { forgetSentInvite() }
            changeSocial {
                if let friends { $0.friends = friends }
                if let week {
                    $0.week = week
                    $0.weekStart = monday
                }
                if let allTime { $0.allTime = allTime }
                if let ticks { $0.ticks = ticks }
                if let feed { $0.feed = feed.map { .init(owner: $0.owner, entry: $0.entry) } }
                if let reactions {
                    $0.reactions = reactions.map { .init(owner: $0.owner, day: $0.day, from: $0.from, kind: $0.kind) }
                }
                // A first load counts once it has what Friends shows.
                if complete || ($0.updatedAt == nil && friends != nil && feed != nil) {
                    $0.updatedAt = device.now()
                }
            }
            return
        }
    }

    /// The code from an opened link, to offer on screen. A code is good for 7 days, so is this.
    var pendingInvite: String? {
        guard !index.underAge, let invite = index.invite, device.now() - invite.at < 7 * 86400 else { return nil }
        return invite.code
    }

    /// Only remembers it: nothing is sent until the person asks. Empty for a link with no usable code.
    func openInvite(_ code: String) {
        load()
        guard !index.underAge else { return }
        index.invite = .init(code: code, at: device.now())
        saveIndex()
    }

    /// The offer was closed. It is not made again.
    func closeInvite() {
        guard index.invite != nil else { return }
        index.invite = nil
        saveIndex()
    }

    /// Whether I have sent a request that may still be waiting.
    var hasSentInvite: Bool { !hidden && state.sentInvite != nil }

    func createInvite() async throws -> String {
        try await tellAge()
        return try await backend.createInvite()
    }

    func redeemInvite(code: String) async throws {
        // A link tapped twice: the request is already there, and the used code would be refused.
        if !hidden && code == state.sentInvite { return }
        let user = me
        try await tellAge()
        guard me == user else { return }
        try await backend.redeemInvite(code: code)
        guard me == user else { return }
        change { $0.sentInvite = code }
        socialVersion += 1
        await refreshSocial()
    }

    func answerRequest(from user: UserID, accept: Bool) async throws {
        let mine = me
        try await tellAge()
        guard me == mine else { return }
        try await backend.answerRequest(from: user, accept: accept)
        guard me == mine else { return }
        requests.removeAll { $0.id == user }
        socialVersion += 1
        await refreshSocial()
    }

    func removeFriend(_ user: UserID) async throws {
        let mine = me
        try await backend.removeFriend(user)
        guard me == mine else { return }
        hide(user)
        await refreshSocial()
    }

    func block(_ user: UserID) async throws {
        let mine = me
        try await backend.block(user)
        guard me == mine else { return }
        hide(user)
        await refreshSocial()
    }

    func unblock(_ user: UserID) async throws {
        let mine = me
        try await backend.unblock(user)
        guard me == mine else { return }
        blocked.removeAll { $0.id == user }
        socialVersion += 1
        await refreshSocial()
    }

    /// Reports a recap's entries, or with none blocks and reports the person. Each is hidden once the
    /// server has it; after a failure, calling again with the same entries is safe.
    func report(_ user: UserID, entries: [IOIID], reason: ReportReason) async throws {
        let mine = me
        if entries.isEmpty {
            // Blocked first: a refused report must not leave them connected.
            try await backend.block(user)
            // The rest would be sent and saved as someone else's.
            guard me == mine else { throw BackendError.signedOut }
            hide(user)
            noteReported(user)
            try await backend.report(user, entry: nil, reason: reason)
        }
        for entry in entries {
            try await backend.report(user, entry: entry, reason: reason)
            guard me == mine else { throw BackendError.signedOut }
            changeSocial { $0.feed.removeAll { $0.owner == user && $0.entry.id == entry } }
            noteReported(user)
            socialVersion += 1
        }
        await refreshSocial()
    }

    /// A reported recap leaves them a friend, but nothing should ask the two to do something together.
    private func noteReported(_ user: UserID) {
        if state.reported?.contains(user) != true { change { $0.reported = ($0.reported ?? []) + [user] } }
    }

    func react(owner: UserID, day: Int, with reaction: Reaction?) async throws {
        guard let user = me else { throw BackendError.signedOut }
        try await backend.react(owner: owner, day: day, with: reaction)
        guard me == user else { return }
        socialVersion += 1
        changeSocial {
            $0.reactions.removeAll { $0.owner == owner && $0.day == day && $0.from == user }
            if let reaction { $0.reactions.append(.init(owner: owner, day: day, from: user, kind: reaction)) }
        }
    }

    /// Marked only once the server has it, so nothing shows as done that wasn't saved.
    func tickCard(with friend: UserID, _ card: WeekCard, done: Bool) async throws {
        guard let user = me else { throw BackendError.signedOut }
        guard !isAgeHeld else { throw BackendError.rejected }
        try await backend.tickCard(with: friend, week: card.week, card: done ? card.number : nil)
        guard me == user else { return }
        socialVersion += 1
        changeSocial {
            $0.ticks?.removeAll { $0.friend == friend && $0.week == card.week && $0.from == user }
            if done {
                $0.ticks = ($0.ticks ?? []) + [CardTick(friend: friend, week: card.week, from: user, card: card.number)]
            }
        }
        // The friend may already have done theirs: the server only says so now.
        // Not waited for: the buttons would stay off as long as a slow server takes.
        Task { await refreshSocial() }
    }

    private func forgetSentInvite() {
        if state.sentInvite != nil { change { $0.sentInvite = nil } }
    }

    private func hide(_ user: UserID) {
        socialVersion += 1
        requests.removeAll { $0.id == user }
        forgetSentInvite()
        changeSocial {
            $0.hide(user)
            $0.friends.removeAll { $0.id == user }
        }
    }

    // MARK: - Upload

    /// Sends what the server doesn't have. Returns when nothing more can be sent now.
    func upload() async {
        if let uploading { return await uploading.value }
        if switching || isAgeHeld { return }
        let task = Task {
            await send()
            uploading = nil
        }
        uploading = task
        await task.value
    }

    private func kick() {
        Task { await upload() }
    }

    private func send() async {
        // Only what is on disk is sent: the server must never be ahead of a phone that could forget.
        if saveFailed, !change({ _ in }) { return }
        purge()
        // First, so nothing new reaches friends it shouldn't. A failure doesn't hold back the log.
        try? await tellAge()
        // Without a profile the server would refuse every entry for good.
        guard let user = me, state.profile != nil, await backend.currentUser() == user else { return }
        if state.needsRestore || state.unposting?.isEmpty == false {
            await restore(user)
            // The watch counts these toward the day's limit too.
            tellWatch()
        }
        var tried: [IOIID: Entry] = [:]
        var asked = false
        var failed = false
        // Answers are written 20 at a time: a lost one only means sending that entry again.
        var unsaved = 0
        defer {
            if unsaved > 0 { change { _ in } }
            if asked { sends += 1 }
        }
        while !saveFailed, !switching, !isAgeHeld, me == user, await backend.currentUser() == user {
            guard !switching, !isAgeHeld, !saveFailed, me == user,
                  let entry = Self.nextToSend(state, tried: tried) else { break }
            tried[entry.id] = entry
            asked = true
            let hide = !entry.deleted && state.hiding?.contains(entry.id) == true
            let post = state.dirty.contains(entry.id) ? nil : state.postKeys?[entry.id]
            var visible = entry.posted
            var refused = false
            // Only the latest answer counts: after a lost one the server may have it.
            early.remove(entry.id)
            do {
                if hide {
                    try await backend.unpost(entry.id)
                } else if let post, !entry.deleted {
                    visible = try await backend.post(entry.id, operation: post)
                } else if let shared = entry.shared {
                    visible = try await backend.upsert(shared, includePosted: false)
                } else {
                    try await backend.delete(entry.id)
                }
            } catch BackendError.rejected {
                if hide {
                    failed = true
                    continue
                }
                refused = true
            } catch BackendError.signedOut {
                return
            } catch BackendError.notYet {
                // The phone's clock was ahead. It stays waiting and goes once the time has come.
                early.insert(entry.id)
                continue
            } catch where isOffline(error) {
                // Every other entry would wait out the same timeout.
                failed = true
                break
            } catch {
                failed = true
                continue
            }
            // Accepted or refused for good, so not held back: changed and changed back meanwhile, it goes again.
            tried[entry.id] = nil
            guard me == user, load() else { return }
            guard let i = state.entries.firstIndex(where: { $0.id == entry.id }) else { continue }
            if hide {
                state.hiding?.remove(entry.id)
            } else if let post {
                guard state.postKeys?[entry.id] == post else { continue }
                state.postKeys?[entry.id] = nil
                state.entries[i].posted = visible && !refused
                if !state.entries[i].posted { notPosted.insert(entry.id) }
            } else {
                // Edited while it was being sent: it stays queued.
                guard state.entries[i].shared?.approached == entry.shared?.approached else { continue }
                state.dirty.remove(entry.id)
                if entry.deleted { state.hiding?.remove(entry.id) }
                if refused || entry.deleted {
                    state.postKeys?[entry.id] = nil
                } else if state.postKeys?[entry.id] == nil, state.hiding?.contains(entry.id) != true {
                    state.entries[i].posted = visible
                }
            }
            // An edited entry can be accepted after an earlier refusal.
            if !hide {
                if refused && !entry.deleted { state.refused.insert(entry.id) } else { state.refused.remove(entry.id) }
            }
            unsaved += 1
            if unsaved == 20 {
                change { _ in }
                unsaved = 0
            }
        }
        // With nothing to send, nothing was learnt about the connection.
        if asked { offline = failed }
        if !failed { lastSynced = device.now() }
    }

    /// My own entries from the server, after signing in and when a day is taken back: another phone may have added some.
    private func restore(_ user: UserID) async {
        do {
            let all = state.needsRestore
            let days = state.unposting ?? []
            let mine = try await backend.myEntries(fromDay: all ? 0 : days.min() ?? 0)
            guard me == user else { return }
            // A damaged state file is restored from here: the photos and contacts it named are still on the phone.
            var photos: [String: (at: Int, name: String)] = [:]
            for photo in selfies() where photo.at >= photos[photo.entry]?.at ?? 0 {
                photos[photo.entry] = (photo.at, photo.name)
            }
            let contacts = contactBook()
            // Locked: "got contact" would be saved as unanswered for good. Tried again at the next upload.
            if all && contacts == nil { return }
            change { state in
                var known = Set(state.entries.map(\.id))
                for shared in mine where Self.isSafe(shared.id) && known.insert(shared.id).inserted {
                    let photo = photos[shared.id.raw]
                    state.entries.append(Entry(id: shared.id, occurredAt: shared.occurredAt, loggedAt: shared.loggedAt,
                                               utcOffset: shared.utcOffset, source: .phone,
                                               approached: shared.approached ? .yes : .unanswered,
                                               gotContact: shared.approached && contacts?.get(shared.id) != nil ? .yes : .unanswered,
                                               selfieFile: photo?.name, selfieAt: photo?.at, posted: shared.posted))
                }
                if all { state.needsRestore = false }
                // Not one posted again meanwhile.
                let back = days.intersection(state.unposting ?? [])
                let shown = Set(mine.filter { $0.posted }.map(\.id))
                for i in state.entries.indices where back.contains(self.day(of: state.entries[i]))
                    && !state.entries[i].deleted && shown.contains(state.entries[i].id) {
                    Self.unpost(i, in: &state)
                }
                state.unposting?.subtract(back)
            }
        } catch {
            offline = true
        }
    }

    /// Waits for any upload to finish and stops new ones, before the account changes.
    private func halt() async {
        switching = true
        await uploading?.value
    }

    private func reconcile() async {
        load()
        if index.endSession == true {
            guard !switching else { return }
            // Signed out already: don't hold the first screen for the server.
            started = true
            await endSession()
            if index.endSession == true { return }
        }
        let user = await backend.currentUser()
        guard !switching else { return }
        if let user {
            if user != me { switchTo(user) }
        } else if index.signedIn || (index.deleting != nil && index.deleting == index.last) {
            forgetSession()
        }
    }

    private func switchTo(_ user: UserID) {
        sessionVersion += 1
        load()
        if index.deleting != user {
            eraseIfAbandoned()
            // The session is the new account's.
            index.endSession = nil
        }
        if index.last != user {
            // What was logged before anyone signed in is theirs, by its stamp alone: no time is before 0.
            index.switches = (index.switches ?? []) + [.init(at: index.last == nil ? 0 : device.now(), from: index.last ?? user,
                                                             stamp: index.watchStamp)]
            index.last = user
            index.watchStamp = newStamp()
        }
        index.signedIn = true
        saveIndex()
        loadedFolder = nil
        forgetContacts()
        profileChecked = false
        requests = []
        blocked = []
        openEntry = nil
        openRecap = nil
        lastSynced = nil
        if load() { change { $0.needsRestore = true } }
    }

    private func forgetSession() {
        sessionVersion += 1
        // Before `signedIn` is saved, so a kill in between is retried.
        eraseIfAbandoned()
        // A prompt would now open nothing.
        device.removeAllNotifications()
        index.signedIn = false
        saveIndex()
        forgetContacts()
        profileChecked = false
        requests = []
        blocked = []
        openEntry = nil
        openRecap = nil
        lastSynced = nil
        tellWatch()
    }

    // MARK: - Files

    /// Where the last signed-in account lives. The watch keeps saving there while signed out.
    private var folder: String { index.last.map { "accounts/\($0.raw)" } ?? "local" }

    /// False when a file exists but can't be read now; nothing is written over it.
    @discardableResult
    func load() -> Bool {
        do {
            if !indexLoaded {
                let saved = try read(PhoneIndex.self, "index")
                index = saved ?? PhoneIndex()
                indexLoaded = true
                // No index and no data. A locked file throws instead, and an upgrade has an index.
                if saved == nil && newInstallSignsOut && disk.list("accounts").isEmpty && disk.list("local").isEmpty {
                    index.endSession = true
                    saveIndex()
                }
                if index.watchStamp == nil {
                    index.watchStamp = newStamp()
                    saveIndex()
                }
            }
            if indexUnsaved { saveIndex() }
            if index.deleted == true { erase() }
            // Not while memory is ahead of the disk: adopting reads the files afresh.
            if let user = index.last, loadedFolder != folder || !saveFailed { adoptLocal(user) }
            if loadedFolder != folder {
                if let saved = try read(AccountState.self, "\(folder)/state") {
                    state = saved
                } else {
                    // New or damaged: the server may still have entries.
                    state = AccountState(needsRestore: true)
                }
                state.social = try read(AccountState.Social.self, "\(folder)/social") ?? .init()
                // Read afresh, the state names whatever it did when last saved.
                unnamed = []
                loadedFolder = folder
            }
            return true
        } catch {
            state = AccountState()
            loadedFolder = nil
            return false
        }
    }

    /// Entries saved while no account was on this phone (before the first one, or after one was deleted)
    /// go to the next to sign in. Tried again at later loads until it works.
    private func adoptLocal(_ user: UserID) {
        guard !disk.list("local").isEmpty else { return }
        let home = "accounts/\(user.raw)"
        if disk.list(home).isEmpty {
            guard (try? disk.move("local", to: home)) != nil else { return }
        } else {
            do {
                var mine = try read(AccountState.self, "\(home)/state") ?? AccountState(needsRestore: true)
                let local = try read(AccountState.self, "local/state") ?? AccountState()
                for var entry in local.entries
                    where !mine.entries.contains(where: { $0.id == entry.id }) {
                    if canLog(at: entry.occurredAt, utcOffset: entry.utcOffset, existing: mine.entries) != .ok {
                        entry.deleted = true
                        device.removeNotification(entry.id)
                    } else if !entry.deleted {
                        mine.dirty.insert(entry.id)
                        if let operation = local.postKeys?[entry.id] { mine.queuePost(entry.id, operation: operation) }
                    }
                    mine.entries.append(entry)
                }
                try disk.write("\(home)/state", coder.encode(mine), .state)
                // A damaged file was only set aside. Renamed again, as this account's may have been in the same second.
                for path in disk.list("local") {
                    guard let name = path.split(separator: "/").last, name.contains(".damaged-") else { continue }
                    try disk.move("local/\(name)", to: "\(home)/local-\(name)")
                }
                disk.remove("local")
            } catch {
                return
            }
        }
        loadedFolder = nil
    }

    /// A damaged file is renamed and kept, and reads as absent.
    private func read<T: Decodable>(_ type: T.Type, _ path: String) throws -> T? {
        guard let bytes = try disk.read(path) else { return nil }
        if let value = coder.decode(type, from: bytes) { return value }
        try disk.move(path, to: "\(path).damaged-\(device.now())")
        return nil
    }

    private func saveIndex() {
        guard indexLoaded else { return }
        indexUnsaved = (try? disk.write("index", coder.encode(index), .state)) == nil
        // Kept in memory, and written again at the next `load`.
        if indexUnsaved { saveFailed = true }
    }

    /// A failed save keeps the change in memory; the next save writes it again. True once on disk.
    @discardableResult
    private func change(_ body: (inout AccountState) -> Void) -> Bool {
        guard load() else { return false }
        body(&state)
        let saved = write(state, to: folder)
        if saved { removeUnnamed() }
        tellWidget()
        return saved
    }

    /// Friends' data has its own file, so that logging doesn't rewrite it.
    private func changeSocial(_ body: (inout AccountState.Social) -> Void) {
        guard load() else { return }
        body(&state.social)
        let path = "\(folder)/social"
        // It can be fetched again; an old copy must not come back, say with someone since blocked.
        do { try disk.write(path, coder.encode(state.social), .friends) } catch { disk.remove(path) }
    }

    private func write(_ state: AccountState, to folder: String) -> Bool {
        let saved = (try? disk.write("\(folder)/state", coder.encode(state), .state)) != nil
        // Another account's file says nothing about whether this one's changes are saved.
        if folder == self.folder { saveFailed = !saved }
        return saved
    }

    private func editable(_ id: IOIID) -> Entry? {
        hidden || !load() ? nil : state.entries.first { $0.id == id && !$0.deleted }
    }

    private func update(_ id: IOIID, upload: Bool, _ body: (inout Entry) -> Void) {
        change {
            guard let i = $0.entries.firstIndex(where: { $0.id == id }) else { return }
            body(&$0.entries[i])
            if upload {
                $0.dirty.insert(id)
                $0.refused.remove(id)
            }
        }
        if upload { kick() }
    }

    /// nil while the file can't be read (phone locked).
    private func contactBook() -> ContactBook? {
        book("contacts", empty: ContactBook(), parse: ContactBook.init(fileContents:))
    }

    private func awkwardnessBook() -> AwkwardnessBook? {
        book("awkwardness", empty: AwkwardnessBook(), parse: AwkwardnessBook.init(fileContents:))
    }

    private func book<Book>(_ name: String, empty: Book, parse: (String) -> Book?) -> Book? {
        let path = "\(folder)/\(name)"
        do {
            guard let bytes = try disk.read(path) else { return empty }
            let text = String(decoding: bytes, as: UTF8.self)
            if text.utf8.elementsEqual(bytes), let book = parse(text) { return book }
            try disk.move(path, to: "\(path).damaged-\(device.now())")
            return empty
        } catch {
            return nil
        }
    }

    private func shownAnswers() -> AwkwardnessBook? {
        if answers == nil { answers = awkwardnessBook() }
        return answers
    }

    @discardableResult
    private func setAwkwardness(_ answer: Awkwardness?, for id: IOIID) -> Bool {
        guard var book = awkwardnessBook() else { return false }
        if book.get(id) == answer { return true }
        book.set(answer, for: id)
        do { try disk.write("\(folder)/awkwardness", Array(book.fileContents.utf8), .sealed) } catch { return false }
        answers = nil
        awkwardnessSaves += 1
        return true
    }

    /// nil while the file can't be read (phone locked).
    private func mutualMarks() -> Set<IOIID>? {
        do { return try read(Set<IOIID>.self, "\(folder)/mutual") ?? [] } catch { return nil }
    }

    @discardableResult
    private func saveMutual(_ id: IOIID, _ on: Bool) -> Bool {
        guard var marks = mutualMarks() else { return false }
        if marks.contains(id) == on { return true }
        if on { marks.insert(id) } else { marks.remove(id) }
        do { try disk.write("\(folder)/mutual", coder.encode(marks), .sealed) } catch { return false }
        mutual = nil
        mutualSaves += 1
        return true
    }

    @discardableResult
    private func setContact(_ contact: Contact?, for id: IOIID) -> Bool {
        guard var book = contactBook() else { return false }
        if book.get(id) == contact { return true }
        book.set(contact, for: id)
        do { try disk.write("\(folder)/contacts", Array(book.fileContents.utf8), .contacts) } catch { return false }
        forgetContacts()
        return true
    }

    /// Call after the change that stops naming the file.
    private func removeSelfie(_ entry: Entry) {
        guard let name = entry.selfieFile else { return }
        unnamed.append("\(folder)/selfies/\(name)")
        if !saveFailed { removeUnnamed() }
    }

    private func removeUnnamed() {
        unnamed.forEach(disk.remove)
        unnamed = []
    }

    /// Contacts, answers and marks of entries deleted, and contacts of those answered "no", while the file couldn't be written.
    /// And selfies the app was killed before removing.
    private func purge() {
        purgeSelfies()
        if let marks = mutualMarks(), !marks.isEmpty {
            for entry in state.entries where entry.deleted && marks.contains(entry.id) { saveMutual(entry.id, false) }
        }
        guard let contacts = contactBook(), let answers = awkwardnessBook() else { return }
        for entry in state.entries {
            if entry.deleted || entry.approached == .no || entry.gotContact == .no, contacts.get(entry.id) != nil {
                setContact(nil, for: entry.id)
            }
            if entry.deleted, answers.get(entry.id) != nil { setAwkwardness(nil, for: entry.id) }
        }
    }

    /// Only those of a known entry that names another or none: a state file that was lost keeps its photos.
    private func purgeSelfies() {
        let photos = selfies()
        guard !photos.isEmpty else { return }
        let named = Dictionary(state.entries.map { ($0.id.raw, $0.deleted ? nil : $0.selfieFile) },
                               uniquingKeysWith: { a, _ in a })
        for photo in photos {
            guard let selfie = named[photo.entry], selfie != photo.name else { continue }
            disk.remove("\(folder)/selfies/\(photo.name)")
        }
    }

    private func selfies() -> [(entry: String, at: Int, name: String)] {
        disk.list("\(folder)/selfies").compactMap { path in
            // `list` may answer with paths or bare names. A selfie is "<entry id>-<time>.jpg".
            guard let name = path.split(separator: "/").last.map(String.init), let dash = name.lastIndex(of: "-") else { return nil }
            let at = Int(name[name.index(after: dash)...].prefix { $0 != "." }) ?? 0
            return (String(name[..<dash]), at, name)
        }
    }

    /// Ids become file names.
    private static func isSafe(_ id: IOIID) -> Bool {
        !id.raw.isEmpty && id.raw.utf8.count <= 64 && id.raw.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
