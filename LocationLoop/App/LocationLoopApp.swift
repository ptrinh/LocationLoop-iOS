import SwiftUI

@main
struct LocationLoopApp: App {
    @StateObject private var store = RoutineStore()
    @StateObject private var session = LoopSession()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Defaults.register()
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(store)
                .environmentObject(session)
                .onReceive(store.$guide) { session.update($0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { session.becameActive() }
                    if session.state.isOn { EnergyLog.shared.sample("screen") }
                }
                .task {
                    // The loop was on when the app last ended: carry on without a tap.
                    if UserDefaults.standard.bool(forKey: SettingsKey.wasRunning),
                       let guide = store.guide, PairingStore.exists {
                        session.start(guide, byOwner: false)
                    } else if session.staleSimulation, PairingStore.exists {
                        // Ended with the loop off but a simulated position still set: put the real one back.
                        session.restoreRealLocation()
                    }
                }
        }
    }
}
