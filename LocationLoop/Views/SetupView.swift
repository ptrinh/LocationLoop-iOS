import LoopCore
import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @EnvironmentObject private var store: RoutineStore
    @EnvironmentObject private var session: LoopSession
    @Environment(\.dismiss) private var dismiss

    @AppStorage(SettingsKey.stayInterval) private var stayInterval = Cadence.defaultStay
    @AppStorage(SettingsKey.driftMeters) private var driftMeters = Persona.defaultDrift
    @AppStorage(SettingsKey.hostname) private var hostname = Defaults.hostname
    @AppStorage(SettingsKey.debug) private var debug = false
    @AppStorage(SettingsKey.keepScreenOn) private var keepScreenOn = false
    @State private var hasMeasurements = EnergyLog.hasFile

    private enum Importing { case pairing, routine }
    @State private var importing: Importing?
    @State private var showImporter = false
    @State private var paired = PairingStore.exists
    @State private var message: String?
    @State private var confirmSample = false
    @State private var confirmShuffle = false

    var body: some View {
        NavigationStack {
            Form {
                pairingSection
                routesSection
                loopSection
                routineSection
                debugSection
                Section {
                    NavigationLink("Log") { LogView() }
                    NavigationLink("Licences") { NoticeView() }
                    LabeledContent("Version", value: Bundle.main.object(
                        forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: importing == .pairing ? [.propertyList, .xml, .data] : [.json]
            ) { result in
                guard case .success(let url) = result else { return }
                switch importing {
                case .pairing: importPairing(url)
                case .routine: message = store.importRoutine(from: url) ?? "Routine imported."
                case nil: break
                }
            }
            .alert("LocationLoop", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private var pairingSection: some View {
        Section {
            HStack {
                Text("Pairing file")
                Spacer()
                Image(systemName: paired ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .accessibilityHidden(true)
                Text(paired ? "Imported" : "Missing")
            }
            .foregroundStyle(paired ? Color.primary : Color.orange)
            .accessibilityElement(children: .combine)
            Button(paired ? "Replace pairing file" : "Import pairing file") {
                importing = .pairing
                showImporter = true
            }
            LabeledContent("Hostname") {
                TextField("locationloop", text: $hostname)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            Text("This iPhone")
        } footer: {
            Text("Connect the iPhone to a computer by USB and run tools/make-pairing.sh from the repository. It copies the file into LocationLoop. The hostname here must be the one the script used. An iOS update makes the file invalid; run the script again then.")
        }
        .onAppear {
            if PairingStore.adoptNow() { PairingStore.clearRejection() }
            paired = PairingStore.exists
        }
    }

    private var routesSection: some View {
        Section {
            let needed = store.neededRoutes, missing = store.missingRoutes
            LabeledContent("Road routes", value: "\(needed - missing) of \(needed)")
            if let progress = store.fetching {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                    Text("Fetching \(progress.done) of \(progress.total)")
                }
            } else {
                Button("Fetch missing routes", action: store.fetchRoutes)
                    .disabled(missing == 0 || store.persona == nil)
            }
            if let error = store.fetchError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        } header: {
            Text("Streets")
        } footer: {
            Text("Trips follow real streets from Apple Maps. Routes are fetched once and kept; without them a trip is a straight line. Fetching needs Internet.")
        }
    }

    private var loopSection: some View {
        Section {
            VStack(alignment: .leading) {
                Text("While staying, send every \(Int(stayInterval)) s")
                Slider(value: $stayInterval, in: Cadence.stayRange, step: 10)
                    .accessibilityLabel("Seconds between sends while staying")
            }
            VStack(alignment: .leading) {
                Text(driftMeters > 0 ? "While staying, wander up to \(Int(driftMeters)) m" : "While staying, do not wander")
                Slider(value: $driftMeters, in: Persona.driftRange, step: 5) { editing in
                    if !editing { store.settingsChanged() }
                }
                .accessibilityLabel("Meters the position wanders while staying")
            }
            if session.staleSimulation {
                Button("Restore the real location", action: session.restoreRealLocation)
            }
            if session.locationDenied {
                Label("Location access is off, so the loop stops soon after the app leaves the screen. Allow it in Settings ▸ LocationLoop.",
                      systemImage: "location.slash.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Loop")
        } footer: {
            Text("Longer saves battery. On the way the position is sent every 4 to 8 seconds regardless.")
        }
    }

    private var debugSection: some View {
        Section {
            Toggle("Debug", isOn: $debug)
            if debug {
                Toggle("Keep the screen on", isOn: $keepScreenOn)
            }
            if hasMeasurements {
                ShareLink("Share energy.csv", item: EnergyLog.url)
                Button("Delete the measurements", role: .destructive) {
                    EnergyLog.delete()
                    hasMeasurements = false
                }
            }
        } header: {
            Text("Debug")
        } footer: {
            Text("While the loop runs, writes what LocationLoop and its tunnel use (processor time, wakeups, energy) and the battery level to energy.csv in LocationLoop's folder in Files, about every 5 minutes. No locations.")
        }
        .onAppear { hasMeasurements = EnergyLog.hasFile }
    }

    private var routineSection: some View {
        Section {
            Button("Import routine") {
                importing = .routine
                showImporter = true
            }
            if let file = store.exportFile() {
                ShareLink("Export routine", item: file)
            }
            Button("Shuffle the days") { confirmShuffle = true }
                .confirmationDialog("Shuffle the days?", isPresented: $confirmShuffle, titleVisibility: .visible) {
                    Button("Shuffle") { store.routine.seed = UInt64.random(in: 1...9_999_999) }
                } message: {
                    Text("Every day gets new times and choices. If the loop is on, the position may move to where the new plan says.")
                }
            Button("Load the sample routine") { confirmSample = true }
                .confirmationDialog("Replace your routine?", isPresented: $confirmSample, titleVisibility: .visible) {
                    Button("Replace with the sample", role: .destructive) { store.loadSample() }
                } message: {
                    Text("Your places and schedule are replaced by a sample around Kim Mã, Hanoi. Its coordinates are approximate.")
                }
        } header: {
            Text("Routine")
        } footer: {
            Text("The routine holds your places, so keep an exported file private.")
        }
    }

    private func importPairing(_ url: URL) {
        do {
            _ = try PairingStore.importFile(at: url)
            paired = PairingStore.exists
            message = "Pairing file imported."
        } catch {
            message = Failure(error).message
        }
    }
}

struct LogView: View {
    @EnvironmentObject private var session: LoopSession

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        List(session.log.reversed()) { line in
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.time.string(from: line.time))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(line.text).font(.callout)
            }
        }
        .overlay {
            if session.log.isEmpty {
                ContentUnavailableView("Nothing logged yet", systemImage: "text.alignleft",
                                       description: Text("Start the loop to see what it does. Positions are never logged."))
            }
        }
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear", action: session.clearLog).disabled(session.log.isEmpty)
            }
        }
    }
}

struct NoticeView: View {
    private var text: String {
        guard let url = Bundle.main.url(forResource: "NOTICE", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "See NOTICE.md in the repository." }
        return text
    }

    var body: some View {
        ScrollView {
            Text(text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .textSelection(.enabled)
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}
