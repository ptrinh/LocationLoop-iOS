import LoopCore
import SwiftUI

struct ScheduleView: View {
    @EnvironmentObject private var store: RoutineStore
    @Environment(\.dismiss) private var dismiss
    @State private var weekend = false

    private var blocks: [Block] { weekend ? store.routine.weekend : store.routine.weekday }

    private func setBlocks(_ blocks: [Block]) {
        // Kept in order of time, which is also the order the day runs in.
        let sorted = blocks.sorted { $0.startMinute < $1.startMinute }
        if weekend { store.routine.weekend = sorted } else { store.routine.weekday = sorted }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Days", selection: $weekend) {
                        Text("Weekdays").tag(false)
                        Text("Weekend").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                Section {
                    if blocks.isEmpty {
                        Text("No outings. The day is spent at home.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                        NavigationLink {
                            BlockEditor(
                                block: block, places: store.routine.places,
                                onSave: { changed in
                                    var all = blocks
                                    guard all.indices.contains(index) else { return }
                                    all[index] = changed
                                    setBlocks(all)
                                },
                                onDelete: {
                                    var all = blocks
                                    guard all.indices.contains(index) else { return }
                                    all.remove(at: index)
                                    setBlocks(all)
                                })
                        } label: {
                            BlockRow(block: block, routine: store.routine)
                        }
                    }
                    Button("Add outing", systemImage: "plus") {
                        guard let first = store.routine.places.first(where: { $0.id != store.routine.home })
                                ?? store.routine.places.first else { return }
                        let start = min(1380, (blocks.last?.startMinute ?? 7 * 60) + 90)
                        setBlocks(blocks + [Block(startMinute: start, candidates: [first.id])])
                    }
                    .disabled(store.routine.places.isEmpty)
                } header: {
                    Text("Outings")
                } footer: {
                    Text("Each outing leaves around its time for one of its places. If the last one does not lead home, the day ends with a trip home around bedtime.")
                }

                Section("Getting around") {
                    Picker("Vehicle", selection: $store.routine.vehicle) {
                        ForEach(TravelMode.allCases, id: \.self) { mode in
                            Label(mode.label, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    Stepper(value: $store.routine.walkUpToMeters, in: 0...2000, step: 50) {
                        LabeledContent("Walk up to", value: "\(Int(store.routine.walkUpToMeters)) m")
                    }
                }

                Section {
                    DatePicker("Home by", selection: minuteBinding(\.bedtimeMinute), displayedComponents: .hourAndMinute)
                    Stepper(value: $store.routine.bedtimeJitterMinutes, in: 0...120, step: 5) {
                        LabeledContent("Varies by", value: "± \(store.routine.bedtimeJitterMinutes) min")
                    }
                } header: {
                    Text("Evening")
                }

                if let problem = store.problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func minuteBinding(_ keyPath: WritableKeyPath<Routine, Int>) -> Binding<Date> {
        Binding(
            get: { MinuteOfDay.date(store.routine[keyPath: keyPath]) },
            set: { store.routine[keyPath: keyPath] = MinuteOfDay.minute($0) })
    }
}

/// Minutes after midnight as a `Date` for the time picker; only hour and minute are used.
enum MinuteOfDay {
    private static let calendar = Calendar(identifier: .gregorian)

    static func date(_ minute: Int) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
    }

    static func minute(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

private struct BlockRow: View {
    let block: Block
    let routine: Routine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Clock.text(minute: block.startMinute))
                .font(.body.monospacedDigit())
            VStack(alignment: .leading, spacing: 2) {
                Text(names)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var names: String {
        let list = block.candidates.compactMap { routine.place($0)?.name }
        return list.isEmpty ? "No place" : list.joined(separator: " or ")
    }

    private var detail: String {
        var parts = ["± \(block.jitterMinutes) min"]
        if block.skipChance > 0 { parts.append("skipped \(Int((block.skipChance * 100).rounded())) % of days") }
        return parts.joined(separator: " · ")
    }
}

/// Edits a copy and hands it back when the screen closes, so the routine never holds a block
/// that is half changed.
private struct BlockEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var block: Block
    @State private var deleted = false
    let places: [Place]
    let onSave: (Block) -> Void
    let onDelete: () -> Void

    init(block: Block, places: [Place], onSave: @escaping (Block) -> Void, onDelete: @escaping () -> Void) {
        _block = State(initialValue: block)
        self.places = places
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var body: some View {
        Form {
            Section("When") {
                DatePicker("Leaves around", selection: Binding(
                    get: { MinuteOfDay.date(block.startMinute) },
                    set: { block.startMinute = MinuteOfDay.minute($0) }), displayedComponents: .hourAndMinute)
                Stepper(value: $block.jitterMinutes, in: 0...90, step: 5) {
                    LabeledContent("Varies by", value: "± \(block.jitterMinutes) min")
                }
            }
            Section {
                ForEach(places) { place in
                    Button {
                        if let index = block.candidates.firstIndex(of: place.id) {
                            block.candidates.remove(at: index)
                        } else {
                            block.candidates.append(place.id)
                        }
                    } label: {
                        HStack {
                            Label(place.name, systemImage: place.kind.symbol)
                                .foregroundStyle(.primary)
                            Spacer()
                            if block.candidates.contains(place.id) {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .accessibilityAddTraits(block.candidates.contains(place.id) ? .isSelected : [])
                }
            } header: {
                Text("Goes to")
            } footer: {
                Text(block.candidates.isEmpty
                     ? "Choose at least one place, or the outing is not saved."
                     : "With several places, one is chosen each day.")
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Skipped on \(Int((block.skipChance * 100).rounded())) % of days")
                    Slider(value: $block.skipChance, in: 0...0.9, step: 0.05)
                        .accessibilityLabel("Share of days this outing is skipped")
                }
            }
            Section {
                Button("Delete outing", role: .destructive) {
                    deleted = true
                    onDelete()
                    dismiss()
                }
            }
        }
        .navigationTitle("Outing")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            if !deleted, !block.candidates.isEmpty { onSave(block) }
        }
    }
}
