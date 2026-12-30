import OpenTrainingCore
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: String?
    @State private var editsNewUnit = false
    @State private var showsGoogle = false

    private var store: TrainingStore { model.store }

    var body: some View {
        if let running = store.running {
            WorkoutView(workoutID: running.id)
        } else {
            Page(title: "Ready when you are.", subtitle: "Deine Einheit. Dein Tempo.") { idle }
                .sheet(isPresented: $editsNewUnit) { UnitEditor(date: store.today) }
                .sheet(isPresented: $showsGoogle) { SettingsView() }
        }
    }

    /// The chosen workout, else today's, else the next one planned.
    private var unit: PlanUnit? {
        let definitions = store.definitions
        if let chosen, let hit = definitions.first(where: { $0.name == chosen }) { return openUnit(hit) }
        let open = store.units.filter { store.workout(for: $0) == nil }
        return open.first { $0.date == store.today } ?? open.first { ($0.date ?? store.today) > store.today } ?? definitions.first
    }

    /// Prefers a unit of this workout that has not been done yet.
    private func openUnit(_ definition: PlanUnit) -> PlanUnit {
        let same = store.units.filter { $0.name.caseInsensitiveCompare(definition.name) == .orderedSame && store.workout(for: $0) == nil }
        return same.first { $0.date.map { $0 >= store.today } ?? false } ?? same.first { $0.date == nil } ?? definition
    }

    @ViewBuilder private var idle: some View {
        if let end = model.endsSoon {
            HStack(alignment: .top) {
                Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange)
                Text("Die App öffnet nur noch bis \(Day(end).short), \(end.formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE")))). Lass das iPhone im WLAN deines Macs.")
                Spacer()
            }.font(.subheadline.weight(.medium)).card(14).accessibilityIdentifier("endsSoon")
        }
        if model.needsSignIn {
            Button { showsGoogle = true } label: {
                HStack {
                    Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.orange)
                    Text("Bei Google neu anmelden")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                }.font(.subheadline.weight(.medium)).card(14)
            }.buttonStyle(.plain).accessibilityIdentifier("signInAgain")
        }
        ProposalsRow()
        if let done = store.history.first(where: { $0.date == store.today }), chosen == nil {
            DoneCard(workout: done)
        }
        if let unit {
            ChipRow {
                ForEach(store.definitions) { d in
                    Chip(title: d.name, isOn: d.name.caseInsensitiveCompare(unit.name) == .orderedSame) { withAnimation(.snappy) { chosen = d.name } }
                }
            }
            hero(unit)
            VStack(spacing: 0) {
                ForEach(Array(unit.items.enumerated()), id: \.offset) { i, item in
                    if i > 0 { Divider().overlay(Theme.line) }
                    PlannedRow(item: item)
                }
                if unit.items.isEmpty { Text("Noch keine Übungen im Plan.").foregroundStyle(Theme.secondary).padding(.vertical, 14) }
            }
            .padding(.vertical, -4).card()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("Noch kein Plan").font(.title2.weight(.semibold))
                Text(model.isConnected ? "Dein Coach kann ihn in die Tabelle schreiben, oder du legst selbst eine Einheit an." : "Verbinde deine Google-Tabelle oder leg selbst eine Einheit an.")
                    .foregroundStyle(Theme.secondary)
                if !model.isConnected { Button("Tabelle verbinden") { showsGoogle = true }.buttonStyle(LimeButton()) }
                Button("Einheit anlegen") { editsNewUnit = true }.buttonStyle(DarkButton()).accessibilityIdentifier("newUnit")
            }.card()
        }
        Button("Freies Training") { withAnimation { _ = store.start(nil) } }
            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("freeWorkout")
    }

    private func hero(_ unit: PlanUnit) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption(unit)).font(.subheadline.weight(.medium)).opacity(0.7)
                Text(unit.name).font(.system(size: 30, weight: .semibold)).tracking(-0.8)
            }
            HStack {
                Text(unit.items.count == 1 ? "1 Übung" : "\(unit.items.count) Übungen")
                Spacer()
                let sets = unit.items.compactMap(\.sets).reduce(0, +)
                if sets > 0 { Text("\(sets) Sätze") }
            }
            Button("Training starten") {
                chosen = nil
                withAnimation(.snappy) { _ = store.start(unit) }
            }.buttonStyle(DarkButton()).accessibilityIdentifier("startWorkout")
        }
        .foregroundStyle(Theme.ink)
        .padding(20)
        .background(Theme.lime, in: .rect(cornerRadius: 22))
    }

    private func caption(_ unit: PlanUnit) -> String {
        if store.workout(for: unit) != nil { return "Noch einmal" }
        guard let date = unit.date else { return "Jederzeit" }
        if date == store.today { return model.isDemo ? "Heute · Beispielplan" : "Heute" }
        return date < store.today ? "Offen seit \(date.short)" : "Geplant: \(date.relative(to: store.today))"
    }
}

/// Leads to the coach's open proposals, wherever plans are shown.
struct ProposalsRow: View {
    @Environment(AppModel.self) private var model
    @State private var opens = false

    var body: some View {
        let proposals = model.store.proposals
        // Stays in place while its sheet is open, even when the last proposal has just been answered.
        if !proposals.isEmpty || opens {
            Button { opens = true } label: {
                HStack {
                    Image(systemName: "sparkle").foregroundStyle(Theme.lime)
                    Text(proposals.count == 1 ? "Vorschlag vom Coach: \(proposals[0].name)" : "\(proposals.count) Vorschläge vom Coach")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                }.font(.subheadline.weight(.medium)).card(14)
            }
            .buttonStyle(.plain).accessibilityIdentifier("proposals")
            .sheet(isPresented: $opens) { ProposalsView() }
        }
    }
}

/// The rest of the plan while a workout is running, so that it never seems to be missing.
struct PlanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let running = model.store.running {
                        Text("„\(running.name)“ läuft noch. Danach kannst du die nächste Einheit starten.").foregroundStyle(Theme.secondary)
                    }
                    ProposalsRow()
                    ForEach(model.store.definitions) { unit in
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(unit.date?.short ?? "Jederzeit").font(.subheadline).foregroundStyle(Theme.secondary)
                                Text(unit.name).font(.title2.weight(.semibold)).accessibilityIdentifier("planned-\(unit.name)")
                            }
                            ForEach(Array(unit.items.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(model.store.exerciseName(item.exerciseID))
                                    Spacer()
                                    if let target = item.target { Text(target).foregroundStyle(Theme.secondary).multilineTextAlignment(.trailing) }
                                }
                            }
                            if unit.items.isEmpty { Text("Noch keine Übungen im Plan.").foregroundStyle(Theme.secondary) }
                        }.card()
                    }
                }.padding(20)
            }
            .background(Theme.background)
            .navigationTitle("Dein Plan").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() }.accessibilityIdentifier("closePlan") } }
        }
    }
}

/// A planned exercise with the last values of exactly this variant.
struct PlannedRow: View {
    @Environment(AppModel.self) private var model
    let item: PlanItem

    var body: some View {
        let exercise = model.store.exercises[item.exerciseID]
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(exercise?.name ?? item.exerciseID).font(.headline)
                Spacer()
                if let target = item.target { Text(target).font(.subheadline).foregroundStyle(Theme.secondary) }
            }
            LastValues(exerciseID: item.exerciseID)
        }
        .padding(.vertical, 14)
    }
}

struct LastValues: View {
    @Environment(AppModel.self) private var model
    let exerciseID: String
    var before: String?

    var body: some View {
        if let last = model.store.lastSession(of: exerciseID, before: before) {
            Text("\(last.date.short): \(last.sets.summary)")
                .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                .accessibilityLabel("Letztes Mal, \(last.date.short): \(last.sets.summary)")
        } else {
            Text("Noch keine Werte").font(.footnote).foregroundStyle(Theme.secondary)
        }
    }
}

struct DoneCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let workout: Workout
    @State private var opens = false

    var body: some View {
        let count = model.store.sets(in: workout.id).count { $0.status == .done }
        VStack(alignment: .leading, spacing: 12) {
            Button { opens = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Theme.lime)
                    VStack(alignment: .leading) {
                        Text("\(workout.name) erledigt").font(.headline)
                        Text(count == 1 ? "1 Satz" : "\(count) Sätze").font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("doneToday")
            if let url = model.coachURL { Button("Mit dem Coach auswerten") { openURL(url) }.font(.subheadline.weight(.semibold)) }
        }
        .card()
        .sheet(isPresented: $opens) { PastWorkoutSheet(workoutID: workout.id) }
    }
}

struct PastWorkoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workoutID: String
    var body: some View {
        NavigationStack {
            WorkoutView(workoutID: workoutID)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

struct ProposalsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(model.store.proposals) { proposal in
                        let current = model.store.head(proposal.planID)
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(proposal.date?.short ?? "Jederzeit").font(.subheadline).foregroundStyle(Theme.secondary)
                                Text(proposal.name).font(.title2.weight(.semibold))
                            }
                            ForEach(Array(proposal.items.enumerated()), id: \.offset) { _, item in
                                let old = current?.items.first { $0.exerciseID == item.exerciseID }
                                let isNew = current != nil && old == nil
                                let wasTarget = old.flatMap { $0 == item ? nil : $0.target }
                                HStack {
                                    Text(model.store.exerciseName(item.exerciseID)).fontWeight(isNew ? .semibold : .regular)
                                    if isNew { Badge(text: "Neu") }
                                    Spacer()
                                    if let wasTarget { Text(wasTarget).strikethrough().foregroundStyle(Theme.secondary) }
                                    Text(item.target ?? "").foregroundStyle(wasTarget == nil ? Theme.secondary : Theme.lime)
                                }
                            }
                            if let gone = current?.items.filter({ item in !proposal.items.contains { $0.exerciseID == item.exerciseID } }), !gone.isEmpty {
                                Text("Entfällt: " + gone.map { model.store.exerciseName($0.exerciseID) }.joined(separator: ", "))
                                    .font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            Button("Übernehmen") { answer(proposal, true) }.buttonStyle(LimeButton()).accessibilityIdentifier("acceptProposal")
                            Button("Ablehnen") { answer(proposal, false) }.frame(maxWidth: .infinity, minHeight: 44)
                        }.card()
                    }
                }.padding(20)
            }
            .background(Theme.background)
            .navigationTitle("Vorschläge").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } } }
        }
    }

    private func answer(_ proposal: PlanUnit, _ accept: Bool) {
        withAnimation { model.store.answerProposal(proposal.planID, accept: accept) }
        if model.store.proposals.isEmpty { dismiss() }
    }
}
