import Foundation
import Security

/// Where this launch keeps the journal, the key and the share records.
/// Always the real ones, except that a Debug build launched by a UI test with
/// `-uiTestFreshStore` gets an isolated set (P334, Chief): a journal in a new
/// temporary folder, an empty in-memory Keychain and its own defaults suite.
/// Release builds compile the argument out and ignore it.
struct LaunchStorage {
    let location: StoreLocation
    let vault: KeyVault
    let shareRecords: ShareRecordStore
    let defaults: UserDefaults

    init(arguments: [String]) {
        #if DEBUG
        if arguments.contains(UITestFreshStore.argument) {
            let fresh = UITestFreshStore.newLocation()
            location = fresh
            vault = KeyVault(keychain: InMemoryKeychain())
            shareRecords = ShareRecordStore(directory: fresh.directory)
            defaults = UITestFreshStore.defaults
            return
        }
        #endif
        location = .standard
        vault = KeyVault()
        shareRecords = .standard
        defaults = .standard
    }
}

#if DEBUG
/// P334: a UI test that must start from the same layout whatever ran before
/// it (the Today audit, P330) passes `-uiTestFreshStore`. The real store is
/// never opened, moved, deleted, overwritten or migrated from: the journal
/// opens empty in a folder no earlier launch used. The account starts as a
/// guest because the Keychain it sees is empty and lives only in memory, so
/// the real Keychain is never read or written.
enum UITestFreshStore {
    static let argument = "-uiTestFreshStore"

    /// A new folder under the app's tmp directory, never `Store/`.
    static func newLocation() -> StoreLocation {
        StoreLocation(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("uiTestFreshStore-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Store", isDirectory: true))
    }

    /// Store flags (such as an interrupted removal) are kept apart from the
    /// real ones, so a fresh launch can't clear or set them.
    static var defaults: UserDefaults { UserDefaults(suiteName: "GratefulDay.uiTestFreshStore") ?? .standard }
}

/// A Keychain that starts empty and keeps items in memory for this launch
/// only. Debug builds only (P334).
final class InMemoryKeychain: KeychainStoring {
    private var items: [String: Data] = [:]

    private func key(_ service: String, _ account: String, _ synchronizable: Bool) -> String {
        "\(service)|\(account)|\(synchronizable)"
    }

    func read(service: String, account: String, synchronizable: Bool) -> KeychainRead {
        items[key(service, account, synchronizable)].map(KeychainRead.found) ?? .notFound
    }

    func add(_ data: Data, service: String, account: String, synchronizable: Bool, accessibility: CFString) -> OSStatus {
        let k = key(service, account, synchronizable)
        guard items[k] == nil else { return errSecDuplicateItem }
        items[k] = data
        return errSecSuccess
    }

    func delete(service: String, account: String, synchronizable: Bool) -> OSStatus {
        items.removeValue(forKey: key(service, account, synchronizable)) == nil ? errSecItemNotFound : errSecSuccess
    }

    func accounts(service: String, synchronizable: Bool) -> Result<[String], OSStatusError> {
        let prefix = "\(service)|", suffix = "|\(synchronizable)"
        return .success(items.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }
            .map { String($0.dropFirst(prefix.count).dropLast(suffix.count)) })
    }
}
#endif
