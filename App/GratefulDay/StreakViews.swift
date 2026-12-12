import SwiftUI
import GratefulDayCore

/// The streak's words (P377). Copy is web's exactly: `StreakBadge.tsx` and
/// `MilestoneCelebrationDialog.tsx` at web main `3970dde` (Prep's spec §4, §6).
enum StreakCopy {
    static func main(_ current: Int) -> String { "\(current) day streak" }

    /// The line under the number when today isn't written yet.
    static func pending(_ current: Int) -> String {
        current > 0 ? "Write today to keep your streak" : "Write today to start a new streak"
    }

    /// "2 days to 14", when today is written and the next milestone is close.
    static func hint(_ streak: Streak.Result) -> String? {
        guard streak.todayDone, Streak.showsHint(streak.current),
              let next = Streak.nextMilestone(after: streak.current) else { return nil }
        let toGo = next - streak.current
        return "\(toGo) \(toGo == 1 ? "day" : "days") to \(next)"
    }

    static func secondary(_ streak: Streak.Result) -> String? {
        streak.todayDone ? hint(streak) : pending(streak.current)
    }

    /// One VoiceOver label for the strip (spec §9).
    static func accessibilityLabel(_ streak: Streak.Result) -> String {
        var parts = [main(streak.current)]
        if streak.todayDone {
            parts.append("Done today")
            if let hint = hint(streak) { parts.append(hint) }
        } else {
            parts.append(pending(streak.current))
        }
        return parts.joined(separator: ". ") + "."
    }

    /// Calendar's record line, shown from 2 days (spec §5).
    static func longest(_ n: Int) -> String { n == 1 ? "Longest streak: 1 day" : "Longest streak: \(n) days" }

    static let keepGoing = "Keep going"

    struct Celebration: Equatable {
        let title: String
        let message: String
    }

    static let celebrations: [Int: Celebration] = [
        1: Celebration(title: "You planted the seed",
                       message: "Your first reflection is in. This is the foundation — every gratitude practice begins with a single day. Keep showing up and watch it grow."),
        7: Celebration(title: "One full week!",
                       message: "Seven days of noticing the good. You've planted a habit — keep watering it."),
        14: Celebration(title: "Two weeks strong!",
                        message: "Fourteen days in a row. Gratitude is becoming part of your rhythm."),
        30: Celebration(title: "A whole month!",
                        message: "Thirty consecutive days of reflection. What felt like effort is becoming who you are."),
        50: Celebration(title: "Fifty days!",
                        message: "Half a hundred days of gratitude, one day at a time. That is real dedication."),
        100: Celebration(title: "One hundred days!",
                         message: "A hundred days of pausing to appreciate your life. Few people ever get here."),
        200: Celebration(title: "Two hundred days!",
                         message: "Two hundred days without missing one. Your gratitude practice is unshakeable."),
        365: Celebration(title: "A full year!",
                         message: "Every single day for a year. You have shaped an entire year with gratitude."),
    ]

    /// The line under the message, as shown and as VoiceOver reads it (no emoji).
    static func streakLine(_ milestone: Int) -> String {
        milestone == 1 ? "🌱 Day one of your practice" : "🔥 \(milestone) day streak"
    }

    static func streakLineSpoken(_ milestone: Int) -> String {
        milestone == 1 ? "Day one of your practice" : "\(milestone) day streak"
    }
}

/// Today's streak strip, under the date (spec §4). One VoiceOver element.
/// Wraps at every text size: nothing is truncated.
struct StreakStrip: View {
    let streak: Streak.Result
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: GDSpacing.small))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: streak.todayDone ? "flame.fill" : "flame")
                    .foregroundStyle(streak.todayDone ? GDColor.accent : GDColor.mutedForeground)
                Text(StreakCopy.main(streak.current))
                    .font(GDFont.streakMain)
                    .foregroundStyle(streak.todayDone ? GDColor.foreground : GDColor.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if let secondary = StreakCopy.secondary(streak) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if streak.todayDone {
                        Image(systemName: "trophy").foregroundStyle(GDColor.accent)
                    }
                    Text(secondary)
                        .font(.footnote)
                        .foregroundStyle(GDColor.streakSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, GDSpacing.medium)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous)
                .fill(streak.todayDone ? GDColor.streakDone : GDColor.streakPending)
        )
        .overlay(
            RoundedRectangle(cornerRadius: GDRadius.card, style: .continuous)
                .strokeBorder(GDColor.streakBorder, lineWidth: GDSize.hairline)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(StreakCopy.accessibilityLabel(streak))
        .accessibilityIdentifier("today.streak")
    }
}

/// The milestone sheet (spec §6). No Share button in build 2 (Chief P378).
/// Scrolls, so the button stays reachable at the largest text sizes.
struct CelebrationSheet: View {
    let milestone: Int
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            CelebrationContent(milestone: milestone, onClose: onClose)
        }
        .background(GDColor.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .accessibilityAction(.escape, onClose)
    }
}

/// The sheet's content. `showsConfetti` is false only in the AX5 screenshot
/// test, so the pictures aren't taken mid-animation.
struct CelebrationContent: View {
    let milestone: Int
    let onClose: () -> Void
    var showsConfetti = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var titleFocused: Bool

    private var isFoundation: Bool { milestone == 1 }

    var body: some View {
        let copy = StreakCopy.celebrations[milestone]
            ?? StreakCopy.Celebration(title: StreakCopy.main(milestone), message: "")
        VStack(spacing: GDSpacing.medium) {
            ZStack {
                if showsConfetti, !reduceMotion { Confetti().accessibilityHidden(true) }
                Image(systemName: isFoundation ? "leaf.fill" : "flame.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(isFoundation ? Color.green : GDColor.accent)
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(GDColor.secondary))
                    .accessibilityHidden(true)
            }
            .padding(.top, GDSpacing.large)
            Text(copy.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(GDColor.foreground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
                .accessibilityIdentifier("celebration.title")
            Text(copy.message)
                .font(GDFont.body)
                .foregroundStyle(GDColor.foreground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("celebration.message")
            Text(StreakCopy.streakLine(milestone))
                .font(GDFont.sectionLabel)
                .foregroundStyle(GDColor.foreground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(StreakCopy.streakLineSpoken(milestone))
                .accessibilityIdentifier("celebration.streakLine")
            Button(action: onClose) {
                Text(StreakCopy.keepGoing)
                    .font(GDFont.sectionLabel)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
            .tint(GDColor.accent)
            .accessibilityIdentifier("celebration.keepGoing")
        }
        .padding(GDSpacing.large)
        .onAppear { titleFocused = true }
    }
}

/// Web's confetti burst: 24 dots flying out once. Shown only when Reduce
/// Motion is off; decorative.
private struct Confetti: View {
    @State private var burst = false
    private let colors: [Color] = [.yellow, .orange, .pink, GDColor.accent]

    var body: some View {
        ZStack {
            ForEach(0..<24, id: \.self) { i in
                let angle = Double(i) / 24 * 2 * .pi
                let distance = 90 + Double(i % 3) * 50
                Circle()
                    .fill(colors[i % colors.count])
                    .frame(width: 8, height: 8)
                    .offset(x: burst ? cos(angle) * distance : 0, y: burst ? sin(angle) * distance : 0)
                    .scaleEffect(burst ? 0 : 1)
                    .opacity(burst ? 0 : 1)
                    .animation(.easeOut(duration: 1.4).delay(Double(i % 6) * 0.08), value: burst)
            }
        }
        .allowsHitTesting(false)
        .onAppear { burst = true }
    }
}
