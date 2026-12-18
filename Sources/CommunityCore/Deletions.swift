import Foundation
import NostrCore

/// Deletion requests (NIP-09, kind 5). A request only counts for posts signed
/// by the same author.
public struct Deletions: Sendable {
    private struct Target: Hashable { let author: String; let value: String }
    private var ids: Set<Target> = []
    /// Address → the latest deletion time.
    private var addresses: [Target: Int] = [:]

    /// Events of other kinds are ignored.
    public init(_ events: some Sequence<VerifiedEvent> = []) {
        for e in events where e.kind == 5 {
            for id in e.values("e") { ids.insert(Target(author: e.author, value: id)) }
            for address in e.values("a") {
                let key = Target(author: e.author, value: address)
                addresses[key] = max(addresses[key] ?? e.createdAt, e.createdAt)
            }
        }
    }

    /// True when the author named this exact event, or, for a journal entry,
    /// its day: that covers every version up to the deletion's time, so a day
    /// published again afterwards shows.
    public func removes(_ e: VerifiedEvent) -> Bool {
        if ids.contains(Target(author: e.author, value: e.id)) { return true }
        guard let address = EntryAddress(of: e),
              let at = addresses[Target(author: e.author, value: address.coordinate)] else { return false }
        return e.createdAt <= at
    }
}
