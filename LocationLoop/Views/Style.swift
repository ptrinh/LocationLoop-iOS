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

/// The simulated person on the map: solid while the loop sends, hollow as a preview.
/// Where iOS says the phone is right now, with rings going out like a live location.
/// Green while the loop holds a simulated location, red while the real one shows.
struct LiveDot: View {
    let simulated: Bool
    @State private var pulse = false
    private var tint: Color { simulated ? .green : .red }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { ring in
                Circle()
                    .fill(tint.opacity(0.3))
                    .overlay(Circle().stroke(tint.opacity(0.8), lineWidth: 2))
                    .frame(width: 72, height: 72)
                    .scaleEffect(pulse ? 1 : 0.25)
                    .opacity(pulse ? 0 : 1)
                    .animation(reduceMotion ? nil
                               : .easeOut(duration: 2.2).repeatForever(autoreverses: false).delay(Double(ring) * 1.1),
                               value: pulse)
            }
            Circle().fill(Color.white).frame(width: 20, height: 20).shadow(radius: 2)
            Circle().fill(tint).frame(width: 14, height: 14)
        }
        .onAppear { pulse = true }
        .accessibilityLabel(simulated ? "Location the phone reports now, simulated"
                                      : "Location the phone reports now, real")
    }
}

struct PersonaDot: View {
    let live: Bool

    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.22)).frame(width: 34, height: 34)
            Circle().fill(live ? Color.accentColor : Color(.systemBackground)).frame(width: 16, height: 16)
            Circle().stroke(live ? Color.white : Color.accentColor, lineWidth: 3).frame(width: 16, height: 16)
        }
        .accessibilityLabel(live ? "Simulated position" : "Preview of the simulated position")
    }
}
