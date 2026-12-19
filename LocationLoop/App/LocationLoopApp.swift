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
                .onReceive(store.$persona) { session.update($0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { session.becameActive() }
                }
                .task {
                    // The loop was on when the app last ended: carry on without a tap.
                    if UserDefaults.standard.bool(forKey: SettingsKey.wasRunning),
                       let persona = store.persona, PairingStore.exists {
                        session.start(persona, byOwner: false)
                    } else if session.staleSimulation, PairingStore.exists {
                        // Ended with the loop off but a simulated position still set: put the real one back.
                        session.restoreRealLocation()
                    }
                }
        }
    }
}
