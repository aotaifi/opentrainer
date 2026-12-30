import OpenTrainingCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var error: String?
    @State private var isBusy = false
    @State private var link = ""
    @State private var asksForLink = false

    /// An optional link from the local build settings. Only a suggestion until it is confirmed here.
    private static let suggestedCoach = Bundle.main.object(forInfoDictionaryKey: "CoachLink") as? String ?? ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Group {
                    if model.isDemo { demoSection } else { googleSection }
                    Section("Coach") {
                        TextField("Link zum Chat", text: $model.coachLink).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("coachLink")
                        if model.coachLink.isEmpty, !Self.suggestedCoach.isEmpty { Button("Hinterlegten Link einsetzen") { model.coachLink = Self.suggestedCoach } }
                        else if let url = model.coachURL { Button("Testen") { openURL(url) } }
                    }
                    Section("Training") {
                        Toggle("Pause startet nach jedem Satz", isOn: $model.autoTimer).tint(.green)
                        Stepper("Pause: \(model.restSeconds) s", value: $model.restSeconds, in: 15...600, step: 15)
                        Toggle("RIR erfassen", isOn: $model.showsRIR).tint(.green).accessibilityIdentifier("rirToggle")
                    }
                    Section { NavigationLink("Änderungen") { ChangesView() } }
                    if !model.isDemo { Section { Button("Demo ansehen") { model.use(.demo); dismiss() } } }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden).background(Theme.background)
            .navigationTitle("Einstellungen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() }.accessibilityIdentifier("closeSettings") } }
            .alert("Das hat nicht geklappt", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) { Button("OK") {} } message: { Text(error ?? "") }
            .alert("Tabelle verbinden", isPresented: $asksForLink) {
                TextField("Link zur Tabelle", text: $link)
                Button("Verbinden") {
                    if let id = SyncEngine.sheetID(from: link) { model.connect(id) } else { error = "Das ist kein Link zu einer Google-Tabelle." }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("Nur Tabellen, die OpenTraining selbst angelegt hat.") }
        }
    }

    private var demoSection: some View {
        Section {
            Button("Demo zurücksetzen") { model.resetDemo() }.accessibilityIdentifier("resetDemo")
            Button("Demo beenden") { model.use(.real); dismiss() }.accessibilityIdentifier("leaveDemo")
        } header: { Text("Demo") } footer: { Text("Beispieldaten. Sie bleiben getrennt von deinem Training und werden nie übertragen.") }
    }

    @ViewBuilder private var googleSection: some View {
        Section {
            if !model.canUseGoogle {
                Text("Die Google-Anmeldung ist in dieser Version noch nicht eingerichtet. Alles wird auf dem iPhone gespeichert.").foregroundStyle(Theme.secondary)
            } else if !model.isSignedIn || model.signInExpired {
                if model.needsSignIn {
                    Text(pending == 0 ? "Die Anmeldung ist abgelaufen." : "Die Anmeldung ist abgelaufen. \(waiting), alles ist auf dem iPhone gespeichert.")
                        .foregroundStyle(Theme.secondary)
                }
                Button(model.needsSignIn ? "Neu anmelden" : "Mit Google anmelden") { run { try await model.signIn() } }.accessibilityIdentifier("signIn")
            } else if model.sheetID == nil {
                Button("Neue Tabelle anlegen") { run { try await model.createSheet() } }.accessibilityIdentifier("createSheet")
                Button("Vorhandene verbinden") { asksForLink = true }
            } else {
                HStack {
                    Text(status).accessibilityIdentifier("syncStatus")
                    Spacer()
                    if model.syncState == .syncing { ProgressView() }
                }
                Button("Jetzt übertragen") { Task { await model.sync() } }.disabled(model.syncState == .syncing).accessibilityIdentifier("syncNow")
                Button("Tabelle öffnen") { openURL(SyncEngine.sheetURL(model.sheetID!)) }
                Menu("Tabelle wechseln") {
                    Button("Neue Tabelle anlegen") { run { try await model.createSheet() } }
                    Button("Vorhandene verbinden") { asksForLink = true }
                }
            }
            if model.isSignedIn, model.canUseGoogle { Button("Abmelden") { model.signOut() }.foregroundStyle(Theme.secondary) }
        } header: { Text("Google-Tabelle") } footer: {
            if model.isConnected, let last = model.lastSync {
                Text("Zuletzt: \(last.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "de_DE"))))")
            } else if model.canUseGoogle, !model.isConnected { Text("OpenTraining sieht nur die Tabelle, die es selbst anlegt, sonst nichts in deinem Drive.") }
        }
        .disabled(isBusy)
        if !model.syncIssues.isEmpty {
            Section("In der Tabelle prüfen") { ForEach(model.syncIssues, id: \.self) { Text($0).font(.footnote) } }
        }
    }

    private var pending: Int { model.store.pendingCount }
    private var waiting: String { "\(pending) \(pending == 1 ? "Änderung wartet" : "Änderungen warten")" }

    private var status: String {
        switch model.syncState {
        case .syncing: return "Überträgt …"
        case .offline: return pending == 0 ? "Offline" : "Offline, \(waiting)"
        case .failed(let text): return text
        default: return pending == 0 ? "Alles übertragen" : waiting
        }
    }

    private func run(_ body: @escaping () async throws -> Void) {
        isBusy = true
        Task {
            do { try await body() } catch {
                // Closing Google's login page is a choice, not an error.
                if (error as NSError).domain != "com.apple.AuthenticationServices.WebAuthenticationSession" { self.error = error.localizedDescription }
            }
            isBusy = false
        }
    }
}

struct ChangesView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let list = model.store.changes.values.sorted { ($0.time, $0.id) > ($1.time, $1.id) }.prefix(200)
        List(list) { c in
            VStack(alignment: .leading, spacing: 3) {
                Text(c.action)
                Text([c.author, c.time.prefix(16).replacingOccurrences(of: "T", with: " ")].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }.listRowBackground(Theme.card)
        }
        .overlay { if list.isEmpty { Text("Noch keine Änderungen").foregroundStyle(Theme.secondary) } }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Änderungen")
    }
}
