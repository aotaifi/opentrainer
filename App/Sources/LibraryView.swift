import OpenTrainingCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var filter: String?
    @State private var query = ""
    @State private var editing: Exercise?

    private static let ideas = "Ideen"

    var body: some View {
        let store = model.store
        let shown = store.library.filter { e in
            (query.isEmpty || e.matches(query)) && (filter == nil || (filter == Self.ideas ? e.status == .idea : e.category == filter))
        }
        Page(title: "Übungsbibliothek", subtitle: "Deine Varianten, deine Links, dein Wissen.") {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                TextField("Suchen", text: $query).autocorrectionDisabled().accessibilityIdentifier("librarySearch")
            }
            .padding(.horizontal, 14).frame(minHeight: 48).background(Theme.card, in: .rect(cornerRadius: 14))
            if !store.categories.isEmpty {
                ChipRow {
                    Chip(title: "Alle", isOn: filter == nil) { filter = nil }
                    ForEach(store.categories, id: \.self) { c in Chip(title: c, isOn: filter == c) { filter = c } }
                    if store.library.contains(where: { $0.status == .idea }) { Chip(title: Self.ideas, isOn: filter == Self.ideas) { filter = Self.ideas } }
                }
            }
            Button("Übung hinzufügen") { editing = Exercise(id: "", name: "", category: filter == Self.ideas ? nil : filter) }
                .buttonStyle(LimeButton()).accessibilityIdentifier("addExercise")
            if shown.isEmpty {
                EmptyHint(text: store.library.isEmpty ? "Hier sammelst du Übungen, Varianten und Videos." : "Nichts gefunden.")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { e in
                        if e.id != shown.first?.id { Divider().overlay(Theme.line) }
                        row(e)
                    }
                }.padding(.vertical, -6).card()
            }
        }
        .sheet(item: $editing) { ExerciseEditor(exercise: $0) }
    }

    private func row(_ e: Exercise) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { editing = e } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(e.name).font(.headline)
                    if let v = e.variant { Text(v).font(.subheadline).foregroundStyle(Theme.secondary) }
                    if let n = e.note { Text(n).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).accessibilityIdentifier("exercise-\(e.name)")
            if let url = e.videoURL {
                Button { openURL(url) } label: { Image(systemName: "play.rectangle").font(.title3).frame(width: 44, height: 36) }.accessibilityLabel("Video zu \(e.name)")
            }
            if e.status == .idea { Badge(text: "Idee") } else if let c = e.category { Badge(text: c) }
        }
        .padding(.vertical, 14)
    }
}

struct ExerciseEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var exercise: Exercise
    @State private var addsAlternative = false

    private func text(_ path: WritableKeyPath<Exercise, String?>) -> Binding<String> {
        Binding { exercise[keyPath: path] ?? "" } set: { exercise[keyPath: path] = $0.isEmpty ? nil : $0 }
    }

    var body: some View {
        let video = exercise.video?.trimmingCharacters(in: .whitespaces) ?? ""
        let badLink = !video.isEmpty && exercise.videoURL == nil
        NavigationStack {
            List {
                Group {
                    Section {
                        TextField("Name", text: $exercise.name).font(.title3.weight(.semibold)).accessibilityIdentifier("exerciseName")
                        TextField("Gerät oder Variante", text: text(\.variant)).accessibilityIdentifier("exerciseVariant")
                        HStack {
                            TextField("Kategorie", text: text(\.category)).accessibilityIdentifier("exerciseCategory")
                            if !model.store.categories.isEmpty {
                                Menu { ForEach(model.store.categories, id: \.self) { c in Button(c) { exercise.category = c } } } label: { Image(systemName: "chevron.down") }
                                    .accessibilityLabel("Kategorie wählen")
                            }
                        }
                    } footer: { if !exercise.id.isEmpty { Text("Andere Maschine? Leg sie als eigene Übung an, damit Gewichte getrennt bleiben.") } }
                    Section {
                        TextField("Video-Link", text: text(\.video)).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("exerciseVideo")
                        TextField("Kurze Techniknotiz", text: text(\.note), axis: .vertical).lineLimit(1...4).accessibilityIdentifier("exerciseNote")
                    } footer: { if badLink { Text("Das sieht nicht nach einem Web-Link aus.").foregroundStyle(.orange) } }
                    Section("Alternativen") {
                        ForEach(exercise.alternatives, id: \.self) { id in Text(model.store.exerciseName(id)) }
                            .onDelete { exercise.alternatives.remove(atOffsets: $0) }
                        Button("Alternative hinzufügen", systemImage: "plus") { addsAlternative = true }
                    }
                    Section {
                        Toggle("Erst mal nur eine Idee", isOn: Binding { exercise.status == .idea } set: { exercise.status = $0 ? .idea : .active }).tint(.green)
                            .accessibilityIdentifier("exerciseIdea")
                        if !exercise.id.isEmpty {
                            Button("Archivieren", systemImage: "archivebox") { model.store.archiveExercise(exercise.id); dismiss() }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden).background(Theme.background)
            .navigationTitle(exercise.id.isEmpty ? "Neue Übung" : "Übung").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { model.store.save(exercise); dismiss() }
                        .disabled(exercise.name.trimmingCharacters(in: .whitespaces).isEmpty || badLink).accessibilityIdentifier("saveExercise")
                }
            }
            .sheet(isPresented: $addsAlternative) {
                ExercisePicker(title: "Alternative") { if !exercise.alternatives.contains($0), $0 != exercise.id { exercise.alternatives.append($0) } }
            }
        }
    }
}
