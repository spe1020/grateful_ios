import XCTest
@testable import GratefulDay

/// P334: `-uiTestFreshStore` gives a UI test an isolated journal, Keychain
/// and defaults, and never the real ones. (Release builds compile the
/// argument out; that is checked on a Release build, not here.)
@MainActor
final class LaunchStorageTests: XCTestCase {
    func testWithoutTheArgumentEverythingIsTheRealStorage() {
        let storage = LaunchStorage(arguments: ["GratefulDay", "-uiTestNoRelays"])
        XCTAssertEqual(storage.location.directory, StoreLocation.standard.directory)
        XCTAssertEqual(storage.shareRecords.directory, StoreLocation.standard.directory)
        XCTAssertTrue(storage.defaults === UserDefaults.standard)
    }

    func testFreshStoreIsANewTemporaryFolderAndNeverTheRealStore() {
        let a = LaunchStorage(arguments: ["GratefulDay", "-uiTestFreshStore"])
        let b = LaunchStorage(arguments: ["GratefulDay", "-uiTestFreshStore"])
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        XCTAssertTrue(a.location.directory.standardizedFileURL.path.hasPrefix(tmp), "under tmp")
        XCTAssertNotEqual(a.location.directory, StoreLocation.standard.directory)
        XCTAssertNotEqual(a.location.directory, b.location.directory, "a new folder every launch")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.location.storeURL.path), "nothing there yet: no copy, no migration")
        XCTAssertEqual(a.shareRecords.directory, a.location.directory, "share records stay beside the fresh journal")
        XCTAssertFalse(a.defaults === UserDefaults.standard, "its own defaults suite")
    }

    func testFreshStoreKeychainStartsEmptyAndStaysInMemory() {
        let storage = LaunchStorage(arguments: ["-uiTestFreshStore"])
        XCTAssertEqual(storage.vault.readPrimary(), .notFound, "a guest, whatever the real Keychain holds")
        let keychain = InMemoryKeychain()
        XCTAssertEqual(keychain.add(Data([1]), service: "s", account: "a", synchronizable: false, accessibility: kSecAttrAccessibleWhenUnlocked), errSecSuccess)
        XCTAssertEqual(keychain.read(service: "s", account: "a", synchronizable: false), .found(Data([1])))
        XCTAssertEqual(keychain.read(service: "s", account: "a", synchronizable: true), .notFound)
        XCTAssertEqual(keychain.accounts(service: "s", synchronizable: false), .success(["a"]))
        XCTAssertEqual(InMemoryKeychain().read(service: "s", account: "a", synchronizable: false), .notFound, "nothing shared between instances")
        XCTAssertEqual(keychain.delete(service: "s", account: "a", synchronizable: false), errSecSuccess)
        XCTAssertEqual(keychain.read(service: "s", account: "a", synchronizable: false), .notFound)
    }
}
