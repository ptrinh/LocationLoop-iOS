import LoopCore
import SwiftUI

/// The simulated day as a timeline. Any day can be looked at ahead of time: it is the same
/// plan the loop will follow.
struct TodayView: View {
    @EnvironmentObject private var store: RoutineStore
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DatePicker("Day", selection: $day, displayedComponents: .date)
                }
                if let plan = store.persona?.plan(for: day) {
                    Section {
                        ForEach(Array(plan.segments.enumerated()), id: \.offset) { _, segment in
                            row(segment, in: plan)
                        }
                    } footer: {
                        if store.missingRoutes > 0 {
                            Text("\(store.missingRoutes) routes are missing, so some trips are straight lines. Fetch them in Setup.")
                        }
                    }
                } else {
                    Section {
                        Text(store.problem ?? "No routine yet.").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Day plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func row(_ segment: Segment, in plan: DayPlan) -> some View {
        let isNow = Date() >= plan.dayStart.addingTimeInterval(segment.start)
            && Date() < plan.dayStart.addingTimeInterval(segment.end)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Clock.text(seconds: segment.start))
                .font(.body.monospacedDigit())
                .foregroundStyle(isNow ? Color.accentColor : .primary)
            switch segment.kind {
            case .stay(let place):
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name)
                        Text(duration(segment)).font(.footnote).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: place.kind.symbol)
                }
            case .travel(let trip, _, let destination):
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("To \(destination.name)")
                        Text("\(distance(trip.path.length)) · \(duration(segment))\(trip.hasRoute ? "" : " · straight line")")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: trip.mode.symbol)
                }
            }
        }
        .fontWeight(isNow ? .semibold : .regular)
    }

    private func duration(_ segment: Segment) -> String {
        let minutes = Int(((segment.end - segment.start) / 60).rounded())
        if minutes < 1 { return "under a minute" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func distance(_ meters: Double) -> String {
        meters < 1000 ? "\(Int(meters.rounded())) m" : String(format: "%.1f km", meters / 1000)
    }
}
