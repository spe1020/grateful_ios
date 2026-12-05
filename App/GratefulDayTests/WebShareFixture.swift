import XCTest
import SwiftData
import NostrCore
import GratefulDayCore
@testable import GratefulDay

/// Web's kind 1 share content for real days, made by web's own code (gratefulday
/// e96178e = main 9f632fb for src/lib; template copied from DayDetailDialog.tsx
/// handleShareToNostr) with `TZ=America/Chicago`, from
/// `scripts/fixtures/web_share_content.ts`. The notes are `webNotes`.
enum WebShareFixture {
    static let webNotes = "First note, with \"quotes\" and a \\ backslash.\n  second line of it  \n\n \n\t\nSecond note ✨\r\n\r\nThird\tnote"
    struct Row: Decodable { let dateString: String; let dayOfYear: Int; let wording: String?; let id: String?; let content: String }
    static let rows: [Row] = jsonl.split(separator: "\n").map { try! JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
    static let jsonl = #"""
{"dateString":"2026-12-01","dayOfYear":335,"wording":"translation","id":"laozi-40-v2","content":"Day 335 🌻\n\n✨ \"The movement of the Tao By contraries proceeds; And weakness marks the course Of Tao's mighty deeds.\"\n— Laozi\n\n💫 \"I am becoming spacious enough for my own becoming.\"\n\n🙏 First note, with \"quotes\" and a \\ backslash.\n  second line of it\n\n🙏 Second note ✨\n\n🙏 Third\tnote\n\nhttps://gratefulday.space"}
{"dateString":"2026-12-02","dayOfYear":336,"wording":"original","id":"washington-party-v2","content":"Day 336 ⭐️\n\n✨ \"Let me now take a more comprehensive view, and warn you in the most solemn manner against the baneful effects of the spirit of party, generally.\"\n— George Washington\n\n💫 \"I am allowed to put flowers in a room no one else will see.\"\n\n🙏 First note, with \"quotes\" and a \\ backslash.\n  second line of it\n\n🙏 Second note ✨\n\n🙏 Third\tnote\n\nhttps://gratefulday.space"}
{"dateString":"2027-01-01","dayOfYear":1,"wording":"translation","id":"dhammapada-120-v2","content":"Day 1 ☀️\n\n✨ \"Even a good man sees evil days, as long as his good deed has not ripened; but when his good deed has ripened, then does the good man see happy days.\"\n— The Dhammapada\n\n💫 \"I release the need to be understood by everyone.\"\n\n🙏 First note, with \"quotes\" and a \\ backslash.\n  second line of it\n\n🙏 Second note ✨\n\n🙏 Third\tnote\n\nhttps://gratefulday.space"}
{"dateString":"2027-01-06","dayOfYear":6,"wording":"translation","id":"dhammapada-121-v2","content":"Day 6 ⭐️\n\n✨ \"Let no man think lightly of evil, saying in his heart, It will not come nigh unto me.\"\n— The Dhammapada\n\n💫 \"I am grateful for the lessons life teaches me.\"\n\n🙏 First note, with \"quotes\" and a \\ backslash.\n  second line of it\n\n🙏 Second note ✨\n\n🙏 Third\tnote\n\nhttps://gratefulday.space"}
"""#
}
