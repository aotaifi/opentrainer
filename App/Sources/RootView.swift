import OpenTrainingCore
import SwiftUI

enum AppTab: Hashable { case today, week, library, progress }

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var store = model.store
        Group {
            if model.mode == nil { WelcomeView() } else {
                TabView(selection: $model.tab) {
                    Tab("Heute", systemImage: "circle.inset.filled", value: .today) { TodayView() }
                    Tab("Woche", systemImage: "calendar", value: .week) { WeekView() }
                    Tab("Übungen", systemImage: "list.bullet.rectangle", value: .library) { LibraryView() }
                    Tab("Fortschritt", systemImage: "chart.bar.fill", value: .progress) { ProgressTab() }
                }
            }
        }
        .alert("Nicht gespeichert", isPresented: Binding { store.storageError != nil } set: { if !$0 { store.storageError = nil } }) {
            Button("OK") {}
        } message: { Text(store.storageError ?? "") }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Logo()
            Spacer()
            Text("Less logging.\nMore lifting.").font(.system(size: 46, weight: .semibold)).tracking(-1.8)
            Text("Dein Plan aus der Tabelle, deine Sätze ins iPhone. Auch ohne Netz.").font(.title3).foregroundStyle(Theme.secondary)
            Spacer()
            Button("Loslegen") { model.use(.real) }.buttonStyle(LimeButton()).accessibilityIdentifier("startReal")
            Button("Erst mit Demo-Daten ansehen") { model.use(.demo) }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 50).accessibilityIdentifier("startDemo")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Theme.background)
    }
}
