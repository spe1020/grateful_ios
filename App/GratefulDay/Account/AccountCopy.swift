import Foundation

/// Account copy, verbatim from Prep's final M5 flows
/// (`PLANS/GRATEFUL_DAY_IOS_M5_FLOWS_AND_COPY_2026_11_21.md`). Change only
/// together with that document. "nsec" appears only on the import screen
/// (`importPrompt`) and on the export intro (`exportIntroBody1`): S6, and
/// Prep's final export copy (`PLANS/GRATEFUL_DAY_IOS_KEY_EXPORT_AND_SAVE_SYNC_PRODUCT_2026_11_22.md`).
enum AccountCopy {
    // F1
    static let connectHeading = "Connect an account"
    static let usedBefore = "I've used Grateful Day before"
    static let createKey = "Create a journal key"
    static let useNostr = "Use my Nostr account"

    // F2
    static let backupHeading = "Keep a backup of your journal key?"
    static let backupBody = "Your journal key opens your private reflections. If this iPhone is lost and there's no backup, they can't be opened again, even if they're still saved to your account. We can keep a copy of your journal key in iCloud Keychain. Anyone who can sign in to your Apple account on a trusted device could restore it."
    static let backupYes = "Back up to iCloud Keychain"
    static let backupNo = "Don't back up"
    static let backupSaved = "Journal key backup saved. It reaches your other devices if iCloud Keychain is on (Settings → your name → iCloud → Passwords & Keychain)."
    static let declineConfirm = "Without a backup, losing this iPhone means your private reflections can't be opened again."
    static let goBack = "Go back"
    static let continueWithout = "Continue without backup"
    static let backUpLater = "Back up journal key"

    // F3
    static let searching = "Looking for your journal key backup…"
    static let foundOne = "We found your journal key backup."
    static let restore = "Restore"
    static func backupFrom(_ date: Date?) -> String {
        guard let date else { return "Journal key backup" }
        return "Backup from \(date.formatted(date: .long, time: .omitted))"
    }
    static let noneYet = "Your backup hasn't arrived from iCloud yet. Make sure iCloud Keychain is on in Settings, then try again. If you never made a backup, your old journal key can't be restored here."
    static let tryAgain = "Try again"
    static let back = "Back"
    static let stillLooking = "Still looking for your journal key backup."

    // F4
    static let createHeading = "Make a new journal key?"
    static let createBody = "If you've used Grateful Day before, reflections saved with your old journal key won't open with a new one."
    static let makeNewKey = "Make a new key"
    static let usedItBefore = "I've used it before"

    // F5
    static let importPrompt = "Paste your Nostr secret key (nsec). It stays on this iPhone and is never sent anywhere."
    /// Audit r3 co-review: Universal Clipboard hint.
    static let clipboardHint = "If you copied it on a Mac, it may still be on that Mac's clipboard."
    static let importInvalid = "That doesn't look like a Nostr key."
    static func importConfirm(_ npub: String) -> String { "This is the account \(npub)." }
    static let importSave = "Use this account"
    static let importSaveFailed = "Couldn't save the key."
    static let importAnotherAccount = "Your journal key isn't on this iPhone. Restore it from your backup to keep saving to your account. Your reflections on this iPhone are still here."

    // F6
    static let keyMissing = "Your journal key isn't on this iPhone. Restore it from your backup to keep saving to your account. Your reflections on this iPhone are still here."
    static let mismatch = "This iPhone has a different journal key from the one your journal uses. Nothing will be saved to your account until this is sorted out. Your reflections on this iPhone are still here."

    // F7
    static let signOut = "Sign out"
    static let signOutHeading = "Sign out on this iPhone?"
    static let signOutAlways = "Your journal key will be removed from this iPhone. Your reflections stay here, and you can keep writing."
    // Prep, #27 (owner at write time).
    static func signOutUnsynced(_ n: Int) -> String {
        n == 1
            ? "1 reflection hasn't been saved to your account yet. It'll stay on this iPhone and will be saved when you sign back in to this account. It won't be saved to any other account."
            : "\(n) reflections haven't been saved to your account yet. They'll stay on this iPhone and will be saved when you sign back in to this account. They won't be saved to any other account."
    }
    static func signOutGuestUnsaved(_ m: Int) -> String {
        m == 1
            ? "1 reflection written before you signed in hasn't been saved yet. It'll stay on this iPhone and can be added to the next account you sign in with."
            : "\(m) reflections written before you signed in haven't been saved yet. They'll stay on this iPhone and can be added to the next account you sign in with."
    }
    static let signOutNoBackup = "There's no backup of your journal key. Without it, you can't sign back in, and your private reflections can't be opened on any other device."
    static let backUpFirst = "Back up first"
    static let signOutAnyway = "Sign out anyway"
    static let cancel = "Cancel"
    static let signOutFailed = "Couldn't sign out just now. Nothing has changed."

    // Delete account (P338): Prep's r2 copy with Audit D1–D4, in
    // OUTBOX/GRATEFUL_DAY_ACCOUNT_DELETION_5_1_1_V_AND_PRIVACY_COPY_2026_12_05.md.
    // Change only with that doc.
    static let remove = "Delete account"
    static let removeHeading = "Delete your account?"
    static let removeDeletesHeading = "This deletes:"
    static let removeDeletesKey = "Your journal key on this iPhone, and its backups in iCloud Keychain that this iPhone can see"
    static func removeDeletesReflections(unsaved n: Int) -> String {
        guard n > 0 else { return "Every reflection on this iPhone" }
        return "Every reflection on this iPhone. \(n) \(n == 1 ? "hasn't" : "haven't") been saved to your account and will be lost."
    }
    static let removeDeletesPreferences = "Your Reading Preferences"
    static let removeStaysHeading = "This doesn't delete:"
    static let removeStays = [
        "If iCloud Keychain is off on this iPhone, a backup of your key on your other Apple devices can remain, and it could restore this account. To remove it, turn iCloud Keychain on before you delete.",
        "Your journal on Nostr relays, which Grateful Day doesn't run. Private reflections there are encrypted, and without your journal key no one can open them.",
        "Public days and notes you've shared. Others may have copied them, and deleting your account doesn't remove them.",
        "If you've saved your journal key somewhere else, or use it on the web or in another app, the account still works there, with any of your journal that relays still have.",
    ]
    /// Always shown, unlike the next line.
    static let removeOnlyFullCopy = "This iPhone may have the only full copy of your journal. Relays can drop old entries, so your journal key may not bring everything back."
    /// Shown only where Account › Advanced is: `KeyExport.isOffered`.
    static let removeSaveKeyFirst = "To keep the account, save your journal key first in Account › Advanced."
    static let removeCantUndo = "This can't be undone."
    static func removeIncludesOther(_ n: Int) -> String {
        "This includes \(n) \(n == 1 ? "reflection" : "reflections") from another account."
    }
    /// D4: some backup items couldn't be read, so they aren't deleted.
    static func removeBackupsSkipped(_ n: Int) -> String {
        n == 1 ? "1 key backup couldn't be checked, so it won't be deleted and could restore this account."
            : "\(n) key backups couldn't be checked, so they won't be deleted and could restore this account."
    }
    /// D1/D4: the backup list can't be read at all.
    static let removeUncheckedHeading = "Grateful Day couldn't check for backups of your journal key."
    static let removeUncheckedBody = "Any backup stays and could restore this account. Try again, or delete without it."
    static let removeDeleteAnyway = "Delete anyway"
    static let removeButton = "Delete account"
    static func removeSecond(_ n: Int) -> String {
        n > 0 ? "Permanently delete your account and \(n) \(n == 1 ? "reflection" : "reflections")?" : "Permanently delete your account?"
    }
    static let delete = "Delete"

    // Delete account failures (r2 table, D2/D3). Each is shown with [Try again].
    static let removeBackupsNoneDeleted = "Your key's backups couldn't be deleted, so nothing has been deleted."
    static func removeBackupsSomeDeleted(_ d: Int, of t: Int) -> String {
        "\(d) of \(t) backups of your key were deleted. Nothing else has been deleted yet."
    }
    static let removeKeyFailedAfterBackups = "Your key's backups were deleted, but your journal key is still on this iPhone. Your reflections haven't been deleted."
    static let removeKeyUnconfirmedAfterBackups = "Your key's backups were deleted. We couldn't confirm your journal key was removed from this iPhone. Your reflections haven't been deleted."
    static let removeKeyAndBackupsOnly = "Your journal key and its backups were deleted, but the reflections on this iPhone couldn't be deleted yet."
    /// Key delete not confirmed (Prep, flows doc "Key delete not confirmed",
    /// Audit #13 L1). Makes no claim about the key. Shown with [Try again].
    static let removeUnconfirmed = "We couldn't confirm that your journal key was removed from this iPhone. Your reflections haven't been deleted."
    static let signOutUnconfirmed = "We couldn't confirm that you've been signed out on this iPhone. Your reflections are still here."
    /// Audit M5a L3; Prep's final copy. True because restore never
    /// overwrites or deletes a backup.
    static func backupsSkipped(_ n: Int) -> String {
        n == 1 ? "One backup couldn't be read, so it isn't listed. It hasn't been deleted."
            : "\(n) backups couldn't be read, so they aren't listed. They haven't been deleted."
    }
    /// True only when no backup was deleted (r2 table).
    static let removeNothingDone = "Couldn't delete everything just now. Nothing has been deleted."
    /// Also the relaunch text after an unfinished removal: true whether or
    /// not backups were deleted.
    static let removeKeyOnly = "Your journal key was deleted, but the reflections on this iPhone couldn't be deleted yet."

    // Days from another account
    static let fromAnotherAccount = "From another account"
    static let fromAnotherAccountExplain = "This reflection was written while signed in to a different account. It stays on this iPhone, read-only, and isn't saved to the account you're using now."
    static let alsoWroteToday = "You also wrote today under another account."
    static func otherAccountKept(_ n: Int) -> String {
        "\(n) earlier \(n == 1 ? "reflection" : "reflections") from another account \(n == 1 ? "is" : "are") kept on this iPhone."
    }

    // Export (show journal key). Prep's final strings, "Part 1 — Final UX
    // and security copy" in the key export doc. Change only with that doc.
    static let exportSection = "Advanced"
    static let exportRow = "Use your journal key in another app"
    static let exportTitle = "Journal key"
    static let exportIntroHeading = "Your journal key is your account"
    static let exportIntroBody1 = "Your journal key is your Nostr secret key (nsec). Paste it into another Nostr app to use the same account there."
    static let exportIntroBody2 = "Anyone who has it can read all your private reflections, including earlier versions, and save to your account as you. This can't be undone by changing a password. There isn't one."
    static let exportBullets = [
        "Only paste it into an app you trust.",
        "Never send it in a message or email, or post it.",
        "No one from Grateful Day will ever ask you for it.",
        // Seth P165 (Option 2): a browser's Save Password prompt isn't the
        // app's own iCloud Keychain backup.
        "If your browser offers to save your private key as a password, choose Not Now.",
    ]
    static let exportShow = "Show journal key"
    /// Also `NSFaceIDUsageDescription` in the app target's Info.plist settings.
    static let exportAuthReason = "Confirm it's you to show your journal key."
    static let exportNoPasscode = "To show your journal key, turn on a passcode for this iPhone in Settings."
    static let exportAccount = "Account"
    static let exportReveal = "Show"
    static let exportConceal = "Hide"
    static let exportCopy = "Copy journal key"
    static let exportCopied = "Copied. It will be cleared from the clipboard in 1 minute. Paste it now."
    static let exportCaptured = "Your screen is being recorded or shared, so your key is hidden."
    static let exportScreenshot = "Your screenshot includes your journal key. Delete it from Photos, and from Recently Deleted."
    static let exportHiddenLabel = "Journal key, hidden"
    static let exportVoiceOverHint = "VoiceOver reads your key aloud. Use headphones if others are nearby."
    static let exportDone = "Done"
}
