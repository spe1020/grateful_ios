import Foundation

/// Daily Readers (spec P275 §b), shared with web via `Resources/readers.json`
/// (exported from gratefulday; the commit is in the file). Port of
/// `getTeachingForDay` and its helpers in `src/lib/teachingUtils.ts`.
///
/// Every item is kept in file order because the rotation indexes the whole
/// per-tradition pool. A flagged item carries no text: on a day whose slot is
/// flagged, the next verified item in the same tradition is shown.
public struct ReaderLibrary: Sendable {
    public struct Source: Codable, Sendable, Equatable {
        public let work: String
        public let author: String
        public let tradition: String
        public let reference: String
        public let edition: String
        public let translator: String
        public let year: Int
        public let rightsBasis: String
        public let url: String
    }

    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public let id: Int
        public let tradition: String
        public let status: String
        /// The passage, verbatim. Nil on a flagged item.
        public let passage: String?
        /// Web `formatReaderAttribution`, computed at export.
        public let attribution: String?
        public let source: Source?

        public var isVerified: Bool { status == "verified" && !(passage ?? "").isEmpty && attribution != nil && source != nil }
    }

    struct File: Codable {
        let version: Int; let sourceCommit: String; let traditions: [String]
        let passagesSha256: String; let items: [Item]
    }

    public let items: [Item]
    /// Web `TEACHING_TRADITIONS`: the rotation order and the preferences order.
    public let traditions: [String]
    public let sourceCommit: String
    public let passagesSha256: String

    public init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        items = file.items
        traditions = file.traditions
        sourceCommit = file.sourceCommit
        passagesSha256 = file.passagesSha256
    }

    /// GratefulDayCore's resource bundle.
    static var resourceBundle: Bundle { .module }

    public static func bundled() throws -> ReaderLibrary {
        guard let url = Bundle.module.url(forResource: "readers", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try ReaderLibrary(data: Data(contentsOf: url))
    }

    // MARK: - Preferences

    public static let defaultWeight = 80
    public static let weightRange = 0...100
    public static let weightStep = 5

    /// Web `DEFAULT_TEACHING_PREFERENCES`: every tradition at 80.
    public var defaultWeights: [String: Int] {
        Dictionary(uniqueKeysWithValues: traditions.map { ($0, Self.defaultWeight) })
    }

    // MARK: - Selection

    /// The Reader web shows for a local calendar date (`YYYY-MM-DD`) with
    /// these weights. A tradition missing from `weights` counts as 80, as on
    /// web. Nil only for an invalid date or a tradition whose items are all
    /// flagged.
    public func reader(forDate dateString: String, weights: [String: Int]) -> Item? {
        guard let (year, dayOfYear) = AffirmationLibrary.yearAndDayOfYear(dateString),
              let slot = slot(dayOfYear: dayOfYear, year: year, weights: weights) else { return nil }
        return Self.resolveVerified(slot.pool, slot.index)
    }

    /// Web `getReaderSlotForDay` with shuffle 0.
    func slot(dayOfYear: Int, year: Int, weights: [String: Int]) -> (pool: [Item], index: Int)? {
        let seed = dayOfYear + year * 1009
        guard let tradition = pickTradition(seed: seed, weights: weights),
              let strides = Self.strides[tradition] else { return nil }
        let pool = items.filter { $0.tradition == tradition }
        guard !pool.isEmpty else { return nil }
        let visit = (dayOfYear - 1) / max(activeCount(weights), 1)
        let n = pool.count
        let raw = visit * strides.0 + year * strides.1
        return (pool, ((raw % n) + n) % n)
    }

    /// Web `TRADITION_STRIDES`: (stride, yearStride).
    static let strides: [String: (Int, Int)] = [
        "Christian": (17, 11), "Stoic": (19, 13), "Buddhist": (23, 25),
        "Taoist": (29, 17), "Jewish": (31, 19), "Islamic": (37, 23),
    ]

    /// Web `resolveVerified`: the slot's item if verified, else the next
    /// verified one in the pool, wrapping round, each visited once.
    static func resolveVerified(_ pool: [Item], _ index: Int) -> Item? {
        let n = pool.count
        for k in 0..<n where pool[(index + k) % n].isVerified { return pool[(index + k) % n] }
        return nil
    }

    private var available: [String] {
        traditions.filter { t in items.contains { $0.tradition == t } }
    }

    private func weight(_ t: String, _ weights: [String: Int]) -> Int { weights[t] ?? Self.defaultWeight }

    /// Web `countActiveTraditions`.
    private func activeCount(_ weights: [String: Int]) -> Int {
        let avail = available
        if avail.isEmpty { return traditions.count }
        let n = avail.filter { weight($0, weights) > 0 }.count
        return n == 0 ? avail.count : n
    }

    /// Web `pickTradition`: round-robin when every weight above 0 is equal
    /// (the all-80 default included) or all are 0; otherwise a weighted roll
    /// seeded by the day. Weight-0 traditions never win.
    func pickTradition(seed: Int, weights: [String: Int]) -> String? {
        let avail = available
        guard !avail.isEmpty else { return nil }
        let entries = avail.map { ($0, weight($0, weights)) }.filter { $0.1 > 0 }
        let allEqual = !entries.isEmpty && entries.allSatisfy { $0.1 == entries[0].1 }
        if entries.isEmpty || allEqual {
            let pool = entries.isEmpty ? avail : entries.map(\.0)
            let n = pool.count
            return pool[((seed - 1) % n + n) % n]
        }
        let total = entries.reduce(0) { $0 + $1.1 }
        let roll = Self.mulberry32First(seed) * Double(total)
        var cumulative = 0
        for (t, w) in entries {
            cumulative += w
            if roll < Double(cumulative) { return t }
        }
        return entries[entries.count - 1].0
    }

    /// The first value of web `mulberry32(seed)`, in [0, 1). JS's 32-bit
    /// integer maths maps to wrapping UInt32 arithmetic bit for bit.
    static func mulberry32First(_ seed: Int) -> Double {
        let s = UInt32(truncatingIfNeeded: seed) &+ 0x6D2B_79F5
        var t = (s ^ (s >> 15)) &* (1 | s)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }
}
