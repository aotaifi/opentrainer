import OpenTrainingCore
import SwiftUI

/// Creates a unit or changes a planned one. Saving adds a new plan version; finished workouts are not affected.
struct UnitEditor: View {
    struct Line: Identifiable { let id = UUID(); var item: PlanItem }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let planID: String?
    private let initialDate: Day?
    @State private var name = ""
    @State private var hasDate = false
    @State private var date = Date()
    @State private var lines: [Line] = []
    @State private var includesLater = false
    @State private var picks = false
    @State private var isLoaded = false

    init(date: Day?) { planID = nil; initialDate = date }
    init(planID: String) { self.planID = planID; initialDate = nil }

    var body: some View {
        let later = planID.map(model.store.laterUnits(like:)) ?? []
        NavigationStack {
            List {
                Group {
                    Section {
                        TextField("Name, z. B. Upper", text: $name).font(.title3.weight(.semibold)).accessibilityIdentifier("unitName")
                        Toggle("Fester Tag", isOn: $hasDate.animation()).tint(.green)
                        if hasDate { DatePicker("Datum", selection: $date, displayedComponents: .date) }
                    }
                    Section("Übungen") {
                        ForEach($lines) { $line in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(model.store.exerciseName(line.item.exerciseID)).font(.headline)
                                HStack {
                                    Stepper(value: Binding { line.item.sets ?? 0 } set: { line.item.sets = $0 == 0 ? nil : $0 }, in: 0...20) {
                                        Text(line.item.sets.map { $0 == 1 ? "1 Satz" : "\($0) Sätze" } ?? "Sätze offen").foregroundStyle(Theme.secondary)
                                    }
                                    TextField("Wdh.", text: Binding { line.item.reps ?? "" } set: { line.item.reps = $0.isEmpty ? nil : $0 })
                                        .multilineTextAlignment(.trailing).frame(width: 74)
                                }
                            }
                        }
                        .onDelete { lines.remove(atOffsets: $0) }
                        .onMove { lines.move(fromOffsets: $0, toOffset: $1) }
                        Button("Übung hinzufügen", systemImage: "plus") { picks = true }.accessibilityIdentifier("addToUnit")
                    }
                    if !later.isEmpty {
                        Section {
                            Toggle("Auch in \(later.count) \(later.count == 1 ? "späteren Einheit" : "späteren Einheiten")", isOn: $includesLater).tint(.green)
                        } footer: { Text("Übernimmt Name und Übungen. Termine und alte Logs bleiben.") }
                    }
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden).background(Theme.background)
            .environment(\.editMode, .constant(.active))
            .navigationTitle(planID == nil ? "Neue Einheit" : "Einheit").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { save(later) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("saveUnit")
                }
            }
            .sheet(isPresented: $picks) { ExercisePicker(title: "Übung hinzufügen") { lines.append(Line(item: PlanItem(exerciseID: $0, sets: 3))) } }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        let unit = planID.flatMap(model.store.head)
        name = unit?.name ?? ""
        lines = (unit?.items ?? []).map { Line(item: $0) }
        let day = unit?.date ?? initialDate
        hasDate = day != nil
        date = (day ?? model.store.today).date
    }

    private func save(_ later: [PlanUnit]) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        let day = hasDate ? Day(date) : nil
        let items = lines.map(\.item)
        if let planID {
            model.store.editUnit(planID, action: "Einheit geändert") { $0.name = clean; $0.date = day; $0.items = items }
            if includesLater { for unit in later { model.store.editUnit(unit.planID, action: "Einheit geändert") { $0.name = clean; $0.items = items } } }
        } else {
            model.store.createUnit(PlanContent(name: clean, date: day, items: items))
        }
        dismiss()
    }
}
