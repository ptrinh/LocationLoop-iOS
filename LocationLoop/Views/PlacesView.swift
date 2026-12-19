import LoopCore
import SwiftUI

struct PlacesView: View {
    @EnvironmentObject private var store: RoutineStore
    @Environment(\.dismiss) private var dismiss
    let onAdd: () -> Void
    let onMove: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                if store.routine.places.isEmpty {
                    ContentUnavailableView(
                        "No places yet", systemImage: "mappin.slash",
                        description: Text("Add the places the simulated day happens at: a home first, then work, cafés and shops nearby."))
                }
                ForEach(store.routine.places) { place in
                    NavigationLink {
                        PlaceEditor(place: place, onMove: onMove)
                    } label: {
                        HStack(spacing: 12) {
                            PlaceBadge(kind: place.kind, isHome: place.id == store.routine.home)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.name)
                                Text(place.id == store.routine.home ? "Home · every day starts and ends here" : place.kind.label)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add place", systemImage: "plus", action: onAdd)
                }
            }
        }
    }
}

struct PlaceEditor: View {
    @EnvironmentObject private var store: RoutineStore
    @Environment(\.dismiss) private var dismiss
    @State private var place: Place
    @State private var confirmDelete = false
    let onMove: (String) -> Void

    init(place: Place, onMove: @escaping (String) -> Void) {
        _place = State(initialValue: place)
        self.onMove = onMove
    }

    private var isHome: Bool { store.routine.home == place.id }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $place.name)
                Picker("Kind", selection: $place.kind) {
                    ForEach(PlaceKind.allCases, id: \.self) { kind in
                        Label(kind.label, systemImage: kind.symbol).tag(kind)
                    }
                }
            }
            Section {
                Toggle("This is home", isOn: Binding(
                    get: { isHome },
                    set: { if $0 { store.routine.home = place.id } }))
                    .disabled(isHome)
            } footer: {
                Text("Every simulated day starts and ends at home.")
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Wanders within \(Int(place.radiusMeters)) m")
                    Slider(value: $place.radiusMeters, in: 5...100, step: 1)
                        .accessibilityLabel("Radius in meters")
                }
            } footer: {
                Text("While staying here the position drifts a little inside this radius, as a phone carried around a building does. Use the size of the building or park.")
            }
            Section {
                LabeledContent("Position", value: String(format: "%.5f, %.5f", place.latitude, place.longitude))
                Button("Move on the map") { onMove(place.id) }
            }
            Section {
                Button("Delete place", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(place.name.isEmpty ? "Place" : place.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: place) { _, changed in store.update(changed) }
        .confirmationDialog(
            "Delete \(place.name)?", isPresented: $confirmDelete, titleVisibility: .visible
        ) {
            Button("Delete place", role: .destructive) {
                store.deletePlace(place.id)
                dismiss()
            }
        } message: {
            Text("Schedule blocks that only go here are deleted with it.")
        }
    }
}
