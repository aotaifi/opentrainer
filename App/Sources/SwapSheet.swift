import OpenTrainingCore
import SwiftUI

struct SwapSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workoutID: String
    let item: WorkoutItem
    @State private var isPermanent = false

    var body: some View {
        let store = model.store
        let planned = item.plannedExerciseID ?? item.exerciseID
        let saved = (store.exercises[planned]?.alternatives ?? []) + (item.isSwapped ? [planned] : [])
        let targets = store.permanentSwapTargets(workoutID, position: item.position)
        ExercisePicker(title: "\(store.exerciseName(item.exerciseID)) tauschen", first: ("Alternativen", saved.filter { $0 != item.exerciseID }), excluded: [item.exerciseID]) { id in
            store.swap(workoutID, position: item.position, to: id, permanent: isPermanent)
        } header: {
            if item.plannedExerciseID != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Gilt für", selection: $isPermanent) {
                        Text("Nur heute").tag(false)
                        Text("Dauerhaft im Plan").tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("swapScope")
                    if isPermanent {
                        Text(explanation(targets)).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 12)
            }
        }
    }

    private func explanation(_ targets: [PlanUnit]) -> String {
        let name = model.store.workouts[workoutID]?.name ?? ""
        let dates = targets.prefix(3).map { $0.date?.short ?? "ohne Termin" }.joined(separator: ", ") + (targets.count > 3 ? " …" : "")
        return targets.isEmpty ? "Gilt, sobald du „\(name)“ wieder einplanst. Alte Einträge bleiben, wie sie sind."
            : "Ändert „\(name)“ am: \(dates). Alte Einträge bleiben, wie sie sind."
    }
}

/// Search the library, or type a name to create a new entry on the spot.
struct ExercisePicker<Header: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    var first: (title: String, ids: [String])?
    var excluded: Set<String> = []
    let pick: (String) -> Void
    @ViewBuilder var header: Header
    @State private var query = ""
    @State private var variant = ""

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespaces)
        let all = model.store.library.filter { !excluded.contains($0.id) }
        let saved = (first?.ids ?? []).compactMap { model.store.exercises[$0] }.filter { $0.status != .archived }
        let hits = term.isEmpty ? all.filter { e in !saved.contains { $0.id == e.id } } : all.filter { $0.matches(term) }
        NavigationStack {
            VStack(spacing: 0) {
            header
            List {
                if term.isEmpty, !saved.isEmpty { Section(first!.title) { ForEach(saved) { row($0) } } }
                if !term.isEmpty {
                    Section("Neu") {
                        TextField("Gerät oder Variante (optional)", text: $variant)
                        Button {
                            choose(model.store.save(Exercise(id: "", name: term, variant: variant)))
                        } label: { Label("„\(term)“ anlegen", systemImage: "plus") }.accessibilityIdentifier("createExercise")
                    }
                }
                if !hits.isEmpty { Section(term.isEmpty ? "Alle Übungen" : "Gefunden") { ForEach(hits) { row($0) } } }
            }
            .scrollContentBackground(.hidden)
            }
            .background(Theme.background)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Suchen oder neu eintragen")
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
    }

    private func row(_ e: Exercise) -> some View {
        Button { choose(e.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).foregroundStyle(.white)
                if let v = e.variant { Text(v).font(.footnote).foregroundStyle(Theme.secondary) }
            }
        }
        .listRowBackground(Theme.card)
        .accessibilityIdentifier("pick-\(e.name)")
    }

    private func choose(_ id: String) { withAnimation(.snappy) { pick(id) }; dismiss() }
}

extension ExercisePicker where Header == EmptyView {
    init(title: String, pick: @escaping (String) -> Void) { self.init(title: title, pick: pick) { EmptyView() } }
}

extension Exercise {
    func matches(_ term: String) -> Bool {
        [name, variant, category, note].compactMap(\.self).contains { $0.localizedStandardContains(term) }
    }
}
