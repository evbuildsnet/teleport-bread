import InboxCore
import SwiftUI

@main
struct TeleportBreadApp: App {
    @State private var model = AppModel()
    @State private var gate = VersionGate()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(gate)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(VersionGate.self) private var gate
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if gate.required {
                VersionLockView()
            } else {
                content
            }
        }
        .task { await gate.runDaily() }
        .task { await model.start() }
        .onChange(of: scenePhase) { _, phase in
            // Change events don't arrive while backgrounded; catch up on return.
            if phase == .active {
                Task { await model.refresh() }
                Task { await gate.checkIfStale() }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading, .needsAccess:
            ProgressView()
        case .denied:
            ContentUnavailableView {
                Label("No Reminders access", systemImage: "lock")
            } description: {
                Text("In Settings, open Privacy & Security → Reminders and give Bread full access.")
            } actions: {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: settings)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            }
        case .ready:
            InboxView()
        }
    }
}
