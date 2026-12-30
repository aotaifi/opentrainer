import OpenTrainingCore
import SwiftUI

struct WeekView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var offset = 0
    @State private var editing: EditorTarget?
    @State private var past: String?
    @State private var showsSettings = false

    enum EditorTarget: Identifiable, Hashable {
        case new(Day?), unit(String)
        var id: Self { self }
    }

    private var store: TrainingStore { model.store }
    private var monday: Day { store.today.monday + offset * 7 }

    var body: some View {
        let units = store.units
        let week = units.filter { $0.date.map { $0 >= monday && $0 < monday + 7 } ?? false }
        let done = store.history.filter { $0.date! >= monday && $0.date! < monday + 7 }
        Page(title: "Deine Woche", subtitle: nil) {
            HStack {
                Button { withAnimation(.snappy) { offset -= 1 } } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Vorige Woche")
                Text("\(monday.dayMonth) – \((monday + 6).dayMonth)").font(.headline).frame(maxWidth: .infinity)
                    .onTapGesture { withAnimation(.snappy) { offset = 0 } }
                Button { withAnimation(.snappy) { offset += 1 } } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("Nächste Woche")
            }
            .padding(.vertical, -6)
            HStack(spacing: 12) {
                Stat(title: "Geplant", value: "\(week.count)", caption: week.count == 1 ? "Einheit" : "Einheiten")
                Stat(title: model.isDemo ? "Demo erledigt" : "Erledigt", value: "\(done.count)", caption: done.count == 1 ? "Einheit" : "Einheiten")
            }
            neighbours(units)
            ProposalsRow()
            let undated = store.anytimeUnits
            if !undated.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Jederzeit").font(.headline)
                    ForEach(undated) { slot($0) }
                }.card()
            }
            VStack(spacing: 0) {
                ForEach(0..<7) { i in
                    if i > 0 { Divider().overlay(Theme.line) }
                    dayRow(monday + i, week, done)
                }
            }
            .padding(.vertical, -8).card()
            HStack(spacing: 12) {
                Button { editing = .new(nil) } label: { Label("Neue Einheit", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44) }
                    .accessibilityIdentifier("newUnitWeek")
                if !week.isEmpty {
                    Button { store.copyWeek(from: monday, to: monday + 7); withAnimation(.snappy) { offset += 1 } } label: {
                        Label("In nächste Woche", systemImage: "square.on.square").frame(maxWidth: .infinity, minHeight: 44)
                    }.accessibilityIdentifier("copyWeek")
                }
            }.font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text("Coach-Loop").font(.headline)
                Text("Plan im Chat besprechen, hier trainieren. Der Coach liest deine Logs direkt aus der Tabelle.").foregroundStyle(Theme.secondary)
                if let url = model.coachURL { Button("Fitness-Coach öffnen") { openURL(url) }.fontWeight(.semibold).frame(minHeight: 44).accessibilityIdentifier("openCoach") }
                else { Button("Link zum Coach eintragen") { showsSettings = true }.fontWeight(.semibold).frame(minHeight: 44) }
            }.card()
        }
        .sheet(item: $editing) { target in
            switch target {
            case .new(let date): UnitEditor(date: date)
            case .unit(let id): UnitEditor(planID: id)
            }
        }
        .sheet(item: Binding { past.map(PastID.init) } set: { past = $0?.id }) { PastWorkoutSheet(workoutID: $0.id) }
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }

    private struct PastID: Identifiable { let id: String }

    @ViewBuilder private func neighbours(_ units: [PlanUnit]) -> some View {
        if let last = store.history.first?.date {
            Text("Zuletzt: \(last.relative(to: store.today))").font(.subheadline).foregroundStyle(Theme.secondary)
        }
        if let next = units.first(where: { ($0.date ?? .init(number: 0)) >= store.today && store.workout(for: $0) == nil }), let date = next.date {
            // Leads to the week of the next unit, so an empty week never looks like a missing plan.
            let distance = (date.monday.number - store.today.monday.number) / 7
            let label = Text("Nächste Einheit: \(date.relative(to: store.today)) – \(next.name)")
            if distance == offset {
                label.font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                Button { withAnimation(.snappy) { offset = distance } } label: {
                    HStack {
                        Image(systemName: "calendar").foregroundStyle(Theme.lime)
                        label
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                    }.font(.subheadline.weight(.medium)).card(14)
                }.buttonStyle(.plain).accessibilityIdentifier("nextUnit")
            }
        }
    }

    private func dayRow(_ day: Day, _ week: [PlanUnit], _ done: [Workout]) -> some View {
        let here = done.filter { $0.date == day }
        // A unit that was done shows up on the day it really happened.
        let open = week.filter { $0.date == day && store.workout(for: $0) == nil }
        let running = store.running.flatMap { $0.date == day ? $0 : nil }
        let isToday = day == store.today
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.weekdayShort).font(.footnote).foregroundStyle(Theme.secondary)
                Text("\(day.dayOfMonth)").font(.title2.weight(.bold)).foregroundStyle(isToday ? Theme.lime : .white)
            }
            .frame(width: 34, alignment: .leading)
            .accessibilityElement(children: .combine)
            VStack(spacing: 8) {
                ForEach(here) { workout in
                    Button { past = workout.id } label: {
                        slotLabel(workout.name, trailing: Image(systemName: "checkmark").foregroundStyle(Theme.lime))
                    }.buttonStyle(.plain).accessibilityIdentifier("done-\(day.iso)")
                }
                if let running {
                    Button { model.tab = .today } label: {
                        slotLabel(running.name, trailing: Text("Läuft").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.lime))
                    }.buttonStyle(.plain).accessibilityIdentifier("running-\(day.iso)")
                }
                ForEach(open) { slot($0) }
                if here.isEmpty, open.isEmpty, running == nil { freeDay(day) }
            }
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, let unit = store.head(id), store.workout(for: unit) == nil else { return false }
            withAnimation(.snappy) { store.move(id, to: day) }
            return true
        }
    }

    private func slotLabel(_ name: String, trailing: some View) -> some View {
        HStack { Text(name).fontWeight(.medium).lineLimit(1); Spacer(); trailing }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(Theme.field, in: .rect(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.line) }
            .contentShape(.rect)
    }

    private func slot(_ unit: PlanUnit) -> some View {
        Menu {
            Button("Ansehen und ändern", systemImage: "pencil") { editing = .unit(unit.planID) }
            Menu(unit.date == nil ? "Auf einen Tag legen" : "Verschieben", systemImage: unit.date == nil ? "calendar.badge.plus" : "arrow.left.arrow.right") {
                let base = unit.date?.monday ?? monday
                ForEach(0..<7) { i in
                    let day = base + i
                    if day != unit.date { Button(day.short) { withAnimation(.snappy) { store.move(unit.planID, to: day) } } }
                }
            }
            let others = store.definitions.filter { $0.name.caseInsensitiveCompare(unit.name) != .orderedSame }
            if unit.date != nil, !others.isEmpty {
                Menu("Anderes Workout", systemImage: "arrow.triangle.2.circlepath") {
                    ForEach(others) { d in Button(d.name) { withAnimation(.snappy) { store.schedule(d, on: unit.date!, replacing: unit.planID) } } }
                }
            }
            if unit.date != nil { Button("Tag freimachen", systemImage: "moon") { withAnimation(.snappy) { store.clearSlot(unit.planID) } } }
            Button("Archivieren", systemImage: "archivebox") { withAnimation(.snappy) { store.archiveUnit(unit.planID) } }
        } label: {
            slotLabel(unit.name, trailing: Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Theme.secondary))
        }
        .buttonStyle(.plain)
        .draggable(unit.planID)
        .accessibilityIdentifier("slot-\(unit.date?.iso ?? "none")")
    }

    private func freeDay(_ day: Day) -> some View {
        Menu {
            ForEach(store.definitions) { d in Button(d.name) { withAnimation(.snappy) { store.schedule(d, on: day) } } }
            Divider()
            Button("Neue Einheit", systemImage: "plus") { editing = .new(day) }
        } label: {
            HStack { Text("Nichts geplant"); Spacer(); Image(systemName: "plus") }
                .foregroundStyle(Theme.secondary).padding(.horizontal, 14).frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("free-\(day.iso)")
    }
}
