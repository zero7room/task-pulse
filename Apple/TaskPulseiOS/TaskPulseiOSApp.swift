import SwiftUI
import TaskPulseKit

@main
struct TaskPulseiOSApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
        .onChange(of: phase) { _, next in
            // Only poll while the app is on screen. The watch keeps its last copy meanwhile.
            if next == .active { model.becameActive() } else if next == .background { model.resignedActive() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Midnight.canvas.ignoresSafeArea()
            if model.paired != nil {
                TaskListView()
            } else {
                ConnectView()
            }
        }
        .foregroundStyle(Midnight.ink)
        .tint(Midnight.mint)
        .onChange(of: model.browser.macs) { _, _ in model.macsChanged() }
    }
}
