import LoopCore
import SwiftUI

extension PlaceKind {
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .work: return "briefcase.fill"
        case .cafe: return "cup.and.saucer.fill"
        case .food: return "fork.knife"
        case .gym: return "dumbbell.fill"
        case .shop: return "bag.fill"
        case .park: return "tree.fill"
        case .other: return "mappin"
        }
    }

    var label: String {
        switch self {
        case .home: return "Home"
        case .work: return "Work"
        case .cafe: return "Café"
        case .food: return "Food"
        case .gym: return "Gym"
        case .shop: return "Shop"
        case .park: return "Park"
        case .other: return "Other"
        }
    }
}

extension TravelMode {
    var symbol: String {
        switch self {
        case .walk: return "figure.walk"
        case .motorbike: return "motorcycle.fill"
        case .car: return "car.fill"
        }
    }

    var label: String {
        switch self {
        case .walk: return "On foot"
        case .motorbike: return "Motorbike"
        case .car: return "Car"
        }
    }
}

enum Clock {
    /// "07:45" for minutes after midnight.
    static func text(minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    static func text(seconds: Double) -> String {
        text(minute: min(24 * 60, Int((seconds / 60).rounded(.down))))
    }
}

struct PlaceBadge: View {
    let kind: PlaceKind
    var isHome = false

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isHome ? Color("OnAccent") : .white)
            .frame(width: 30, height: 30)
            .background(isHome ? Color.accentColor : Color(.systemGray), in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .accessibilityHidden(true)
    }
}

/// Where iOS says the phone is right now, with soft waves going out like a live location.
/// Green while the loop holds a simulated location, red while the real one shows.
struct LiveDot: View {
    let simulated: Bool
    /// True while the app is not on screen: the waves then stop, or their clock would keep waking the
    /// app many times a second in the background.
    var paused = false
    private var tint: Color { simulated ? .green : .red }

    private static let period = 2.6
    private static let reach: CGFloat = 130

    var body: some View {
        ZStack {
            // The waves are the signal itself (live, and which colour), so they run with Reduce Motion too.
            // Driven by the clock: an animation started in onAppear does not run inside a map annotation.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<2, id: \.self) { wave in
                        let phase = (time / Self.period + Double(wave) * 0.5).truncatingRemainder(dividingBy: 1)
                        Circle()
                            .fill(tint)
                            .frame(width: Self.reach, height: Self.reach)
                            .scaleEffect(0.15 + 0.85 * phase)
                            .opacity(0.45 * (1 - phase))
                    }
                }
            }
            .frame(width: Self.reach, height: Self.reach)
            Circle().fill(Color.white).frame(width: 20, height: 20).shadow(radius: 2)
            Circle().fill(tint).frame(width: 14, height: 14)
        }
        .allowsHitTesting(false)
        .accessibilityLabel(simulated ? "Location the phone reports now, simulated"
                                      : "Location the phone reports now, real")
    }
}

/// A small dot that stands still, without waves because it is not live. Red: the last real
/// location the app saw, while the loop holds a simulated one. Green: where the loop would be,
/// while it is not sending.
struct SmallDot: View {
    let tint: Color
    let label: String

    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 11, height: 11)
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            .allowsHitTesting(false)
            .accessibilityLabel(label)
    }
}

/// The simulated person on the map, while the loop sends.
struct PersonaDot: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.22)).frame(width: 34, height: 34)
            Circle().fill(Color.accentColor).frame(width: 16, height: 16)
            Circle().stroke(Color.white, lineWidth: 3).frame(width: 16, height: 16)
        }
        .accessibilityLabel("Simulated position")
    }
}
