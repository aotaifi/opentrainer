import OpenTrainingCore
import SwiftUI

/// Logging a workout. Also used to correct a finished one.
struct WorkoutView: View {
    struct Field: Hashable { var position: Int; var number: Int; var kind: Kind; enum Kind { case kg, reps, rir } }

    @Environment(AppModel.self) private var model
    let workoutID: String
    @State private var open: Int?
    @State private var swapping: WorkoutItem?
    @State private var addsExercise = false
    @State private var showsPlan = false
    @State private var finishes = false
    @State private var asksDiscard = false
    @FocusState private var focus: Field?

    private var store: TrainingStore { model.store }
    private var isRunning: Bool { store.workouts[workoutID]?.status == .running }

    var body: some View {
        let items = store.items(of: workoutID)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(items)
                    if isRunning { RefreshNoteView(); planLink }
                    ForEach(items) { item in
                        ExerciseCard(workoutID: workoutID, item: item, isOpen: open == item.position, focus: $focus,
                                     toggle: { model.saveCorrections(); withAnimation(.snappy) { open = open == item.position ? nil : item.position } },
                                     swap: { swapping = item },
                                     logged: { advance(from: item, scroll) })
                            .id(item.position)
                    }
                    Button { addsExercise = true } label: {
                        Label("Übung hinzufügen", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                    }.accessibilityIdentifier("addToWorkout")
                    if isRunning {
                        Button("Einheit abschließen") { focus = nil; model.saveCorrections(); finishes = true }.buttonStyle(LimeButton()).accessibilityIdentifier("finishWorkout")
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await model.refresh() }
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) { if model.timer.end != nil, focus == nil { TimerBar().transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .animation(.snappy, value: model.timer.end != nil && focus == nil)
        .onDisappear { model.saveCorrections() }
        .onAppear { if open == nil { open = items.first { !isComplete($0) }?.position ?? (isRunning ? items.first?.position : nil) } }
        .sheet(item: $swapping) { SwapSheet(workoutID: workoutID, item: $0) }
        .sheet(isPresented: $addsExercise) {
            ExercisePicker(title: "Übung hinzufügen") { id in
                store.addItem(id, to: workoutID)
                open = store.items(of: workoutID).last?.position
            }
        }
        .sheet(isPresented: $showsPlan) { PlanSheet() }
        .sheet(isPresented: $finishes) { FinishSheet(workoutID: workoutID) }
        .confirmationDialog("Einheit verwerfen? Sie zählt dann nirgends mehr mit.", isPresented: $asksDiscard, titleVisibility: .visible) {
            Button("Verwerfen", role: .destructive) { model.timer.stop(); withAnimation { store.discard(workoutID) } }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(focus?.kind == .kg ? "Weiter" : "Fertig") {
                    if let f = focus, f.kind == .kg { focus = Field(position: f.position, number: f.number, kind: .reps) } else { focus = nil }
                }.fontWeight(.semibold)
            }
        }
    }

    /// The running workout takes the place of the plan on this tab. One quiet line says that the rest is still there.
    @ViewBuilder private var planLink: some View {
        let proposals = store.proposals.count
        let others = store.definitions.map(\.name).filter { $0.caseInsensitiveCompare(store.workouts[workoutID]?.name ?? "") != .orderedSame }
        if proposals > 0 || !others.isEmpty {
            Button { showsPlan = true } label: {
                HStack {
                    Text(([others.joined(separator: ", ")] + [proposals == 0 ? "" : proposals == 1 ? "1 Vorschlag" : "\(proposals) Vorschläge"])
                        .filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 4).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityIdentifier("restOfPlan").accessibilityHint("Zeigt deinen Plan")
        }
    }

    private func isComplete(_ item: WorkoutItem) -> Bool {
        store.isSkipped(workoutID, item: item) || store.loggedSets(workoutID, item: item).count >= store.slotCount(workoutID, position: item.position)
    }

    /// Opens the next unfinished exercise once this one is done.
    private func advance(from item: WorkoutItem, _ scroll: ScrollViewProxy) {
        let items = store.items(of: workoutID)
        guard isRunning, let now = items.first(where: { $0.position == item.position }), isComplete(now) else { return }
        let next = items.first { $0.position > item.position && !isComplete($0) } ?? items.first { !isComplete($0) }
        withAnimation(.snappy) {
            open = next?.position
            if let next { scroll.scrollTo(next.position, anchor: .center) }
        }
    }

    @ViewBuilder private func header(_ items: [WorkoutItem]) -> some View {
        let workout = store.workouts[workoutID]
        let active = items.filter { !store.isSkipped(workoutID, item: $0) }
        let total = active.reduce(0) { $0 + store.slotCount(workoutID, position: $1.position) }
        let done = active.reduce(0) { $0 + store.loggedSets(workoutID, item: $1).count }
        let share = total == 0 ? 0 : Double(done) / Double(total)
        if isRunning {
            HStack {
                Logo()
                Spacer()
                if model.isDemo { Badge(text: "DEMO") }
                Menu {
                    Button("Einheit verwerfen", systemImage: "trash", role: .destructive) { asksDiscard = true }
                } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.secondary).frame(width: 44, height: 44) }
                    .accessibilityLabel("Mehr").accessibilityIdentifier("workoutMenu")
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    if !isRunning, let date = workout?.date { Text(date.short).font(.subheadline.weight(.medium)).opacity(0.7) }
                    Text(workout?.name ?? "").font(.system(size: 28, weight: .semibold)).tracking(-0.8).accessibilityIdentifier("workoutTitle")
                }
                Spacer()
                Text("\(Int((share * 100).rounded()))%").font(.system(size: 30, weight: .bold)).contentTransition(.numericText(value: share))
            }
            Capsule().fill(Theme.ink.opacity(0.22)).frame(height: 6)
                .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(Theme.ink).frame(width: g.size.width * share) } }
                .accessibilityHidden(true)
            HStack {
                Text("\(done) von \(total) Sätzen").contentTransition(.numericText()).accessibilityIdentifier("setCount")
                Spacer()
                if isRunning {
                    Button { model.timer.start(model.restSeconds) } label: { Label("Pause", systemImage: "timer").font(.subheadline.weight(.semibold)) }
                        .foregroundStyle(Theme.ink).frame(minHeight: 44).accessibilityIdentifier("rest")
                        // Hidden instead of removed, so the header keeps its height while the timer runs.
                        .opacity(model.timer.end == nil ? 1 : 0).disabled(model.timer.end != nil).accessibilityHidden(model.timer.end != nil)
                }
            }
            if let note = workout?.note { Text(note).font(.subheadline) }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, isRunning ? 8 : 18)
        .background(Theme.lime, in: .rect(cornerRadius: 22))
        .animation(.snappy, value: done)
    }
}

struct ExerciseCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let workoutID: String
    let item: WorkoutItem
    let isOpen: Bool
    var focus: FocusState<WorkoutView.Field?>.Binding
    let toggle: () -> Void
    let swap: () -> Void
    let logged: () -> Void

    private var store: TrainingStore { model.store }

    var body: some View {
        let exercise = store.exercises[item.exerciseID]
        let count = store.slotCount(workoutID, position: item.position)
        let done = store.loggedSets(workoutID, item: item)
        let isSkipped = store.isSkipped(workoutID, item: item)
        VStack(alignment: .leading, spacing: 14) {
            Button(action: toggle) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(exercise?.name ?? item.exerciseID).font(.title3.weight(.semibold))
                        Text([exercise?.variant, item.target].compactMap(\.self).joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                        if item.isSwapped, let planned = item.plannedExerciseID {
                            Text("statt \(store.exerciseName(planned))").font(.subheadline).foregroundStyle(Theme.lime)
                        }
                    }
                    Spacer()
                    Badge(text: isSkipped ? "Ausgelassen" : "\(done.count)/\(count)")
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise-\(item.position)")
            .accessibilityHint(isOpen ? "Schließen" : "Öffnen")
            if isOpen {
                if isSkipped {
                    Button("Doch machen") { withAnimation(.snappy) { store.setSkipped(false, workoutID, position: item.position) } }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        LastValues(exerciseID: item.exerciseID, before: workoutID)
                        if let note = exercise?.note { Label(note, systemImage: "lightbulb").font(.footnote).foregroundStyle(Theme.secondary) }
                    }
                    VStack(spacing: 8) {
                        ForEach(1...count, id: \.self) { number in
                            SetRow(workoutID: workoutID, item: item, number: number, focus: focus, logged: logged)
                        }
                    }
                    actions(exercise)
                }
            }
        }
        .card()
        .clipShape(.rect(cornerRadius: 20))
        .opacity(isSkipped && !isOpen ? 0.55 : 1)
    }

    private func actions(_ exercise: Exercise?) -> some View {
        HStack(spacing: 18) {
            Button("Tauschen", action: swap).accessibilityIdentifier("swap")
            Button("Auslassen") {
                withAnimation(.snappy) { store.setSkipped(true, workoutID, position: item.position) }
                logged()
            }
            .disabled(!store.loggedSets(workoutID, item: item).isEmpty)
            .accessibilityIdentifier("skip")
            Spacer()
            if let url = exercise?.videoURL {
                Button { openURL(url) } label: { Image(systemName: "play.rectangle") }.accessibilityLabel("Video öffnen")
            }
            Button { withAnimation(.snappy) { store.addSetSlot(workoutID, position: item.position) } } label: { Label("Satz", systemImage: "plus") }
                .accessibilityIdentifier("addSet")
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
    }
}

/// Weight, reps, tick. Faint numbers are last time's values; one tap takes them over, the next logs them.
struct SetRow: View {
    @Environment(AppModel.self) private var model
    let workoutID: String
    let item: WorkoutItem
    let number: Int
    var focus: FocusState<WorkoutView.Field?>.Binding
    let logged: () -> Void
    @State private var shake = 0

    private var store: TrainingStore { model.store }
    private var key: String { AppModel.draftKey(workoutID, item.position, number) }
    private var entry: SetEntry? { store.loggedSets(workoutID, item: item).first { $0.number == number } }

    /// Last time's set with the same number, of exactly this variant.
    private var ghost: SetEntry? { store.lastSession(of: item.exerciseID, before: workoutID)?.sets.first { $0.number == number } }

    /// Today's previous weight, only within the same variant.
    private var carried: String? {
        store.loggedSets(workoutID, item: item).last { ($0.number ?? 0) < number && $0.exerciseID == item.exerciseID }?.kg?.kgText
    }

    private func text(_ path: WritableKeyPath<SetDraft, String?>, _ stored: String?) -> Binding<String> {
        Binding { model.drafts[key]?[keyPath: path] ?? stored ?? "" }
        set: { new in
            guard new != (model.drafts[key]?[keyPath: path] ?? stored ?? "") else { return }
            var draft = model.drafts[key] ?? SetDraft()
            draft[keyPath: path] = new
            model.drafts[key] = draft
        }
    }

    var body: some View {
        let entry = entry, ghost = ghost
        let kg = text(\.kg, entry.map { $0.kg?.kgText ?? "" } ?? carried)
        let reps = text(\.reps, entry?.reps.map(String.init))
        let rir = text(\.rir, entry?.rir?.kgText)
        HStack(spacing: 8) {
            Text("\(number)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.secondary).frame(width: 18)
            field(kg, ghost?.kg?.kgText, "kg", .kg, .decimalPad)
            field(reps, ghost?.reps.map(String.init), "Wdh.", .reps, .numberPad)
            if model.showsRIR { field(rir, nil, "RIR", .rir, .decimalPad) }
            Button {
                if let entry { withdraw(entry) }
                else if !fillFromGhost(kg.wrappedValue, reps.wrappedValue) { save(kg.wrappedValue, reps.wrappedValue, rir.wrappedValue) }
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(entry == nil ? Theme.secondary : Theme.ink)
                    .frame(width: 56, height: 50)
                    .background(entry == nil ? Theme.field : Theme.lime, in: .rect(cornerRadius: 13))
                    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(entry == nil ? Theme.line : .clear) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Satz \(number)")
            .accessibilityValue(entry == nil ? "offen" : "erledigt")
            .accessibilityRemoveTraits(entry == nil ? .isSelected : [])
            .accessibilityIdentifier("check-\(item.position)-\(number)")
        }
        .modifier(Shake(amount: CGFloat(shake)))
        .onChange(of: focus.wrappedValue) { old, new in
            // Leaving a row that is already ticked stores the correction.
            guard let old, old.position == item.position, old.number == number, new?.position != item.position || new?.number != number,
                  self.entry != nil, model.drafts[key] != nil else { return }
            save(kg.wrappedValue, reps.wrappedValue, rir.wrappedValue)
        }
        .sensoryFeedback(.success, trigger: entry != nil) { old, new in !old && new }
        .sensoryFeedback(.error, trigger: shake)
    }

    private func field(_ text: Binding<String>, _ placeholder: String?, _ unit: String, _ kind: WorkoutView.Field.Kind, _ keyboard: UIKeyboardType) -> some View {
        let field = WorkoutView.Field(position: item.position, number: number, kind: kind)
        return HStack(spacing: 4) {
            TextField("", text: text, prompt: Text(placeholder ?? "–").foregroundStyle(Theme.secondary.opacity(0.55)))
                .font(.title3.weight(.semibold)).monospacedDigit()
                .keyboardType(keyboard)
                .focused(focus, equals: field)
                .accessibilityLabel("Satz \(number), \(unit)")
                .accessibilityIdentifier("\(kind)-\(item.position)-\(number)")
            Text(unit).font(.caption).foregroundStyle(Theme.secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Theme.field, in: .rect(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(focus.wrappedValue == field ? Theme.lime : Theme.line) }
        .contentShape(.rect)
        .onTapGesture { focus.wrappedValue = field }
    }

    /// The first tap on an untouched row turns the faint values into real ones, the second logs them.
    /// So nothing is stored that was not plainly visible. A field cleared by hand stays empty.
    private func fillFromGhost(_ kg: String, _ reps: String) -> Bool {
        guard let ghost else { return false }
        var draft = model.drafts[key] ?? SetDraft()
        let before = draft
        if kg.isEmpty, draft.kg == nil { draft.kg = ghost.kg?.kgText }
        if reps.isEmpty, draft.reps == nil { draft.reps = ghost.reps.map(String.init) }
        guard draft != before else { return false }
        withAnimation(.snappy) { model.drafts[key] = draft }
        return true
    }

    private func save(_ kg: String, _ reps: String, _ rir: String) {
        guard let v = SetDraft.values(kg, reps, rir) else {
            withAnimation(.linear(duration: 0.35)) { shake += 1 }
            return
        }
        let isNew = entry == nil
        guard store.log(workoutID, position: item.position, number: number, kg: v.kg, reps: v.reps, rir: v.rir) != nil else { return }
        model.drafts[key] = nil
        guard isNew else { return }
        if focus.wrappedValue?.position == item.position, focus.wrappedValue?.number == number { focus.wrappedValue = nil }
        if model.autoTimer, store.workouts[workoutID]?.status == .running { model.timer.start(model.restSeconds) }
        logged()
    }

    private func withdraw(_ entry: SetEntry) {
        // The numbers stay in the fields, so an accidental tap costs one more tap.
        model.drafts[key] = SetDraft(kg: entry.kg?.kgText, reps: entry.reps.map(String.init), rir: entry.rir?.kgText)
        store.withdraw(entry.id)
    }
}

struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { .init(CGAffineTransform(translationX: 7 * sin(amount * .pi * 6), y: 0)) }
}

struct TimerBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let left = max(0, (model.timer.end ?? .now).timeIntervalSince(context.date))
            let seconds = Int(left.rounded(.up))
            HStack(spacing: 16) {
                Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).font(.title2.weight(.bold)).monospacedDigit().accessibilityIdentifier("timer")
                Capsule().fill(Theme.line).frame(height: 5).overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(Theme.lime).frame(width: g.size.width * min(1, left / max(model.timer.total, 1))) }
                }
                Button("+30") { model.timer.add(30) }.frame(minWidth: 44, minHeight: 44).accessibilityLabel("30 Sekunden mehr")
                Button { withAnimation { model.timer.stop() } } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Pause beenden")
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 6)
        .background(Theme.card, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.lime.opacity(0.4)) }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }
}

struct FinishSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workoutID: String
    @State private var note = ""

    var body: some View {
        let sets = model.store.sets(in: workoutID).count { $0.status == .done }
        let unticked = model.untickedCount(workoutID)
        VStack(alignment: .leading, spacing: 16) {
            Text(sets == 1 ? "1 Satz erfasst" : "\(sets) Sätze erfasst").font(.title.weight(.semibold))
            if unticked > 0 {
                Label(unticked == 1 ? "1 Satz ist ausgefüllt, aber nicht abgehakt." : "\(unticked) Sätze sind ausgefüllt, aber nicht abgehakt.", systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(.orange).accessibilityIdentifier("unticked")
            }
            TextField("Notiz, wenn du magst", text: $note, axis: .vertical)
                .lineLimit(2...5).padding(14).background(Theme.field, in: .rect(cornerRadius: 14)).accessibilityIdentifier("workoutNote")
            Button("Abschließen") {
                model.store.setNote(workoutID, note)
                model.timer.stop()
                dismiss()
                withAnimation { model.store.finish(workoutID) }
            }.buttonStyle(LimeButton()).accessibilityIdentifier("confirmFinish")
        }
        .padding(24)
        .presentationDetents([.height(unticked > 0 ? 330 : 290), .medium])
        .presentationBackground(Theme.card)
        .onAppear { note = model.store.workouts[workoutID]?.note ?? "" }
    }
}
