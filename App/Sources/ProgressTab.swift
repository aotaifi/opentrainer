import Charts
import OpenTrainingCore
import SwiftUI

struct ProgressTab: View {
    enum Metric: String, CaseIterable { case weight = "Gewicht", reps = "Wdh.", sets = "Sätze" }

    @Environment(AppModel.self) private var model
    @State private var exerciseID: String?
    @State private var metric = Metric.weight
    @State private var selected: String?
    @State private var past: Session?

    private var store: TrainingStore { model.store }

    var body: some View {
        let tracked = store.trackedExercises
        Page(title: "Small wins add up.", subtitle: "Verlauf statt Vergleich mit anderen.") {
            HStack(spacing: 12) {
                Stat(title: model.isDemo ? "Demo-Einheiten" : "Einheiten", value: "\(store.history.count)", caption: "Abgeschlossen")
                Stat(title: model.isDemo ? "Demo-Sätze" : "Sätze", value: "\(store.totalLoggedSets)", caption: "Erfasst")
            }
            if let id = exerciseID.flatMap({ tracked.contains($0) ? $0 : nil }) ?? tracked.first {
                exerciseCard(id, tracked)
                sessionList(id)
                frequencyCard
            } else {
                EmptyHint(text: "Nach deinem ersten Satz siehst du hier, wie es läuft.")
            }
        }
        .sheet(item: $past) { PastWorkoutSheet(workoutID: $0.workoutID) }
    }

    private func value(_ s: Session) -> Double? {
        switch metric {
        case .weight: s.topKg
        case .reps: s.totalReps.map(Double.init)
        case .sets: Double(s.sets.count)
        }
    }

    private func exerciseCard(_ id: String, _ tracked: [String]) -> some View {
        // Only sessions that really have the value. Missing ones are left out, not drawn as zero.
        let points = store.sessions(of: id).compactMap { s in value(s).map { (session: s, value: $0) } }.suffix(8)
        let exercise = store.exercises[id]
        return VStack(alignment: .leading, spacing: 14) {
            if model.isDemo { Text("Muster-Verlauf, keine echten Daten").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary) }
            Menu {
                Picker("Übung", selection: Binding { id } set: { exerciseID = $0; selected = nil }) {
                    ForEach(tracked, id: \.self) { t in
                        Text([store.exerciseName(t), store.exercises[t]?.variant].compactMap(\.self).joined(separator: " · ")).tag(t)
                    }
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise?.name ?? id).font(.title3.weight(.semibold))
                        if let v = exercise?.variant { Text(v).font(.subheadline).foregroundStyle(Theme.secondary) }
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(Theme.secondary)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityIdentifier("progressExercise")
            Picker("Wert", selection: $metric) { ForEach(Metric.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            if points.isEmpty {
                EmptyHint(text: metric == .weight ? "Für diese Übung ist noch kein Gewicht erfasst." : "Noch keine Wiederholungen erfasst.")
            } else if points.count == 1, let only = points.first {
                VStack(alignment: .leading, spacing: 2) {
                    Text(only.value.kgText + (metric == .weight ? " kg" : "")).font(.system(size: 44, weight: .bold))
                    Text("\(only.session.date.short). Der Vergleich beginnt mit der nächsten Einheit.").font(.subheadline).foregroundStyle(Theme.secondary)
                }
            } else {
                Text(caption(Array(points))).font(.subheadline).foregroundStyle(Theme.secondary)
                Chart(Array(points), id: \.session.id) { p in
                    BarMark(x: .value("Einheit", p.session.id), y: .value(metric.rawValue, p.value), width: .fixed(26))
                        .foregroundStyle(Theme.lime.opacity(selected == nil || selected == p.session.id ? 1 : 0.4))
                        .clipShape(.rect(topLeadingRadius: 5, topTrailingRadius: 5))
                        .annotation(position: .top, spacing: 4) {
                            if p.session.id == (selected ?? points.last?.session.id) || p.session.id == points.first?.session.id {
                                Text(p.value.kgText).font(.caption.weight(.semibold)).foregroundStyle(.white)
                            }
                        }
                        .accessibilityLabel(p.session.date.short).accessibilityValue(p.value.kgText)
                }
                .chartXAxis {
                    AxisMarks { mark in
                        AxisValueLabel {
                            if let id = mark.as(String.self), let s = points.first(where: { $0.session.id == id })?.session {
                                Text("\(s.date.dayOfMonth).\(Int(s.date.iso.split(separator: "-")[1])!).").font(.caption2).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
                .chartYAxis(.hidden)
                .chartXSelection(value: $selected)
                .frame(height: 190)
            }
        }
        .card()
        .animation(.snappy, value: metric)
    }

    private func caption(_ points: [(session: Session, value: Double)]) -> String {
        if let p = points.first(where: { $0.session.id == selected }) {
            return "\(p.session.date.short): \(p.session.sets.summary)"
        }
        let what = switch metric { case .weight: "Schwerster Satz je Einheit, kg"; case .reps: "Wiederholungen je Einheit"; case .sets: "Sätze je Einheit" }
        return what
    }

    private func sessionList(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Einheiten").font(.headline).padding(.bottom, 6)
            let recent = Array(store.sessions(of: id).suffix(6).reversed())
            ForEach(recent) { s in
                if s.id != recent.first?.id { Divider().overlay(Theme.line) }
                Button { past = s } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(s.date.short).font(.subheadline.weight(.medium)).frame(width: 92, alignment: .leading)
                        Text(s.sets.summary).font(.subheadline).foregroundStyle(Theme.secondary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.secondary)
                    }.padding(.vertical, 13).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }.card()
    }

    private var frequencyCard: some View {
        let weeks = store.weeklyFrequency(last: 8)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Einheiten pro Woche").font(.headline)
                Text("Woche ab").font(.footnote).foregroundStyle(Theme.secondary)
            }
            if weeks.isEmpty { EmptyHint(text: "Erscheint nach deiner ersten abgeschlossenen Einheit.") } else {
                Chart(weeks) { w in
                    BarMark(x: .value("Woche", w.monday.iso), y: .value("Einheiten", w.count ?? 0), width: .fixed(26))
                        .foregroundStyle(Theme.lime)
                        .clipShape(.rect(topLeadingRadius: 5, topTrailingRadius: 5))
                        .annotation(position: .top, spacing: 4) {
                            // A week without entries says so instead of claiming a zero.
                            Text(w.count.map(String.init) ?? "–").font(.caption.weight(.semibold)).foregroundStyle(w.count == nil ? Theme.secondary : .white)
                        }
                        .accessibilityLabel("Woche ab \(w.monday.short)").accessibilityValue(w.count.map(String.init) ?? "keine Einträge")
                }
                .chartXAxis {
                    AxisMarks { mark in
                        AxisValueLabel { if let iso = mark.as(String.self), let d = Day(iso) { Text("\(d.dayOfMonth).\(Int(iso.split(separator: "-")[1])!).").font(.caption2).foregroundStyle(Theme.secondary) } }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 140)
            }
        }.card()
    }
}
