import SwiftUI
import GratefulDayCore

/// S13 copy (spec PLANS/GRATEFUL_DAY_IOS_S13_KEY_PASTE_GUARD_SPEC_2026_12_05.md
/// r2, "Copy"). Change only with that doc.
enum SecretKeyCopy {
    static func heading(_ finding: SecretKeyGuard.Finding) -> String {
        switch finding {
        case .secretKey: "This looks like a secret key."
        case .journalKey: "This is your journal key."
        }
    }

    static func body(_ finding: SecretKeyGuard.Finding) -> String {
        switch finding {
        case .secretKey:
            "Anyone who has it can use the Nostr account it belongs to. While it's in this reflection, the reflection stays only on this iPhone."
        case .journalKey:
            "Anyone who has it can read all your private reflections and save to your account as you. While it's in this reflection, the reflection stays only on this iPhone."
        }
    }

    static let shareBlocked = "You can't share a reflection that contains a secret key."
    static let remove = "Remove it"
}

/// The inline warning under the editor, and in the Share publicly sheet.
/// VoiceOver announces it once when it appears. Nothing here logs the text.
struct SecretKeyWarning: View {
    let finding: SecretKeyGuard.Finding
    /// The share sheet shows its own line instead of the editor's body.
    var inShareSheet = false
    let onRemove: () -> Void
    var idPrefix = "today"

    var body: some View {
        VStack(alignment: .leading, spacing: GDSpacing.small) {
            Text(SecretKeyCopy.heading(finding))
                .font(GDFont.body.weight(.semibold))
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).keyWarning.heading")
            Text(inShareSheet ? SecretKeyCopy.shareBlocked : SecretKeyCopy.body(finding))
                .font(GDFont.body)
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(idPrefix).keyWarning.body")
            Button(action: onRemove) {
                Text(SecretKeyCopy.remove)
                    .font(GDFont.body.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("\(idPrefix).keyWarning.remove")
        }
        .padding(GDSpacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous).fill(GDColor.card))
        .overlay(RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous)
            .strokeBorder(GDColor.foreground, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).keyWarning")
        .onAppear {
            AccessibilityNotification.Announcement(
                SecretKeyCopy.heading(finding) + " " + (inShareSheet ? SecretKeyCopy.shareBlocked : SecretKeyCopy.body(finding))
            ).post()
        }
    }
}
