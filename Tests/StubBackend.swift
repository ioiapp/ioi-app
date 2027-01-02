import struct Foundation.URLError
import IOIBackend
import IOICore
import IOIWire

extension StubBackend {
    private func request(_ text: String) throws -> UserID {
        sent.append(text)
        if networkDown { throw URLError(.notConnectedToInternet) }
        if offline || failing.contains(where: text.hasPrefix) { throw Offline() }
        guard let user else { throw BackendError.signedOut }
        return user
    }

    func myDeletedEntries(fromDay: Int) async throws -> [IOIID] {
        let user = try request("myDeletedEntries \(fromDay)")
        let removed = Set(deletes)
        var ids: Set<IOIID> = []
        for (owner, entry) in upserts where owner == user && removed.contains(entry.id) && server[user]?[entry.id] == nil
            && dayNumber(at: entry.occurredAt, utcOffset: entry.utcOffset) >= fromDay {
            ids.insert(entry.id)
        }
        return ids.sorted { $0.raw < $1.raw }
    }

    func unpost(_ id: IOIID) async throws {
        let user = try request("unpost \(id.raw)")
        guard let old = server[user]?[id] else { return }
        server[user]?[id] = SharedIOI(id: id, occurredAt: old.occurredAt, loggedAt: old.loggedAt,
                                       utcOffset: old.utcOffset, approached: old.approached, posted: false)
    }

    func post(_ id: IOIID, operation: String) async throws -> Bool {
        let user = try request("post \(id.raw) \(operation)")
        await duringUpsert?()
        guard let old = server[user]?[id] else { throw BackendError.rejected }
        let receipt = "postReply \(user.raw) \(id.raw) \(operation)"
        if !sent.contains(receipt) {
            server[user]?[id] = SharedIOI(id: id, occurredAt: old.occurredAt, loggedAt: old.loggedAt,
                                           utcOffset: old.utcOffset, approached: old.approached, posted: true)
        }
        _ = try request(receipt)
        return server[user]?[id]?.posted == true
    }

    func upsert(_ entry: SharedIOI, includePosted: Bool) async throws -> Bool {
        if includePosted {
            try await upsert(entry)
            return entry.posted
        }
        let user = try request("upsert \(String(reflecting: entry))")
        await duringUpsert?()
        if tooEarly { throw BackendError.notYet }
        if rejected.contains(entry.id) { throw BackendError.rejected }
        let saved = SharedIOI(id: entry.id, occurredAt: entry.occurredAt, loggedAt: entry.loggedAt,
                              utcOffset: entry.utcOffset, approached: entry.approached,
                              posted: server[user]?[entry.id]?.posted ?? false)
        upserts.append((user, saved))
        server[user, default: [:]][entry.id] = saved
        return saved.posted
    }
}
