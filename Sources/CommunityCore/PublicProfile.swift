import Foundation
import NostrCore

/// What a person says about themselves (kind 0), cut down to what is shown.
public struct PublicProfile: Equatable, Sendable {
    static let maxAboutLength = 500

    public let pubkey: String
    /// The profile's name, or a short `npub`.
    public let name: String
    /// Plain text: links and mentions in it aren't active. Empty when unset.
    public let about: String
    /// Only `https`, held to the same rules as a link in a post. Nothing here
    /// loads it.
    public let picture: URL?

    /// The newest kind 0 `pubkey` signed. Anyone without one still has a name.
    public init(pubkey: String, from events: some Sequence<VerifiedEvent>) {
        let newest = events.filter { $0.kind == 0 && $0.author == pubkey }
            .min { ($1.createdAt, $0.id) < ($0.createdAt, $1.id) }
        let fields = newest.flatMap { try? JSONDecoder().decode(Fields.self, from: Data($0.event.content.utf8)) }
        self.pubkey = pubkey
        let chosen = [fields?.name, fields?.displayName].compactMap { $0 }.first { DisplayName.clean($0) != nil }
        name = DisplayName.of(pubkey: pubkey, profileName: chosen)
        let text = PostText.withoutDirectionControls(fields?.about ?? "")
        about = TextChecks.isVisible(text) ? String(text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(Self.maxAboutLength)) : ""
        if let address = fields?.picture, case .link(let url, _)? = PostText.link(address) { picture = url } else { picture = nil }
    }
}

/// The parts of a kind 0's JSON that are used.
private struct Fields: Decodable {
    var name, displayName, about, picture: String?

    enum CodingKeys: String, CodingKey { case name, displayName = "display_name", about, picture }

    /// One field of the wrong type doesn't lose the others.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try? c.decode(String.self, forKey: .name)
        displayName = try? c.decode(String.self, forKey: .displayName)
        about = try? c.decode(String.self, forKey: .about)
        picture = try? c.decode(String.self, forKey: .picture)
    }
}
