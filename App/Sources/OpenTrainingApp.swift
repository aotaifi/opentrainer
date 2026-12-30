import SwiftUI

@main
struct OpenTrainingApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(\.locale, Locale(identifier: "de_DE"))
                .preferredColorScheme(.dark)
                .tint(Theme.lime)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in model.store.refreshDay() }
                .onChange(of: phase, initial: true) { _, new in model.phaseChanged(new) }
        }
    }
}
