import Foundation
import DailyContent
import GratefulDayCore
import NostrCore

/// The public kind 1 note that "Share publicly…" posts (spec r2 §1 D2a, P300).
///
/// It copies web's "Share to Nostr" template (gratefulday
/// `src/components/DayDetailDialog.tsx` `handleShareToNostr`, main 9f632fb):
/// the day number and its emoji, the day's quote with web's attribution rule,
/// the affirmation, every note of the day with its own 🙏, and the link.
/// Daily Readers isn't included: web doesn't include it.
///
/// It is never a journal entry: nothing here touches kind 36669, its format
/// or its encryption, and the note is never written to the journal store.
enum ShareNote {
    static let kind = 1

    /// Web's day emojis, rotated by day of year: `dayEmojis[(dayOfYear - 1) % 6]`.
    /// The ☀️ and ⭐️ carry U+FE0F, exactly as in web's source.
    static let dayEmojis = ["\u{2600}\u{FE0F}", "\u{1F33F}", "\u{1F305}", "\u{1F31E}", "\u{1F33B}", "\u{2B50}\u{FE0F}"]

    static let link = "https://gratefulday.space"

    /// The note's text, or nil when the day has no notes.
    ///
    /// Web's attribution rule: a quote whose provenance wording is
    /// "adaptation" has no quotation marks and is credited "After <author>";
    /// every other quote keeps its quotation marks and "— <author>".
    static func content(dayOfYear: Int, wisdom: WisdomItem, affirmation: String, notesText: String) -> String? {
        let notes = EntryNotes.split(notesText)
        guard !notes.isEmpty, dayOfYear >= 1 else { return nil }
        let emoji = dayEmojis[(dayOfYear - 1) % dayEmojis.count]
        let isAdaptation = wisdom.provenance?.wording == "adaptation"
        let quote = isAdaptation ? wisdom.text : "\"\(wisdom.text)\""
        let author = (isAdaptation ? "After " : "") + wisdom.author
        let notesBlock = notes.map { "\u{1F64F} \($0)" }.joined(separator: "\n\n")
        return "Day \(dayOfYear) \(emoji)\n\n\u{2728} \(quote)\n\u{2014} \(author)\n\n\u{1F4AB} \"\(affirmation)\"\n\n\(notesBlock)\n\n\(link)"
    }

    /// Exactly these tags (spec D2a, Audit F5): no `d`, no `client`, no `p`.
    static func tags(dayOfYear: Int) -> [[String]] {
        [["t", "gratefulday"], ["t", "gratefuldayspace"], ["day", String(dayOfYear)]]
    }

    static func template(dayOfYear: Int, content: String) -> UnsignedEvent {
        UnsignedEvent(kind: kind, tags: tags(dayOfYear: dayOfYear), content: content)
    }
}

/// What the confirmation sheet shows, built once when it opens. The preview
/// is `content` itself, and `content` is what gets signed: the sheet can't
/// show one text and post another (AC4, Audit C1).
struct SharePreview: Equatable {
    let owner: String
    let dateString: String
    let dayOfYear: Int
    let content: String
    /// The day is a public journal entry made on the web (Chief P42, spec D3).
    let isPublicDay: Bool

    /// Today's note for `notesText`, or nil when there's nothing to share or
    /// the day's quote or affirmation is missing (then the button isn't offered).
    @MainActor
    static func make(owner: String, day: JournalDay, notesText: String, isPublicDay: Bool) -> SharePreview? {
        guard let wisdom = DailyWisdom.item(for: day), let affirmation = DailyAffirmation.text(for: day),
              let content = ShareNote.content(dayOfYear: day.day.dayOfYear, wisdom: wisdom,
                                              affirmation: affirmation, notesText: notesText)
        else { return nil }
        return SharePreview(owner: owner, dateString: day.dateString, dayOfYear: day.day.dayOfYear,
                            content: content, isPublicDay: isPublicDay)
    }
}
