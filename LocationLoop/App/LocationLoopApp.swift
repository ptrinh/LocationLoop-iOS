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
                    guard UserDefaults.standard.bool(forKey: SettingsKey.wasRunning),
                          let persona = store.persona, PairingStore.exists else { return }
                    session.start(persona, byOwner: false)
                }
        }
    }
}
