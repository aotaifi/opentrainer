import Foundation
import Observation

/// The app's single source of state. Holds everything in memory, writes every change to disk
/// before showing it, and never needs the network.
@MainActor @Observable
public final class TrainingStore {
    public private(set) var exercises: [String: Exercise] = [:]
    public private(set) var workouts: [String: Workout] = [:]
    public private(set) var changes: [String: ChangeEntry] = [:]
    /// Versions of each planned unit, oldest first.
    public private(set) var plans: [String: [PlanVersion]] = [:]
    private var setsByWorkout: [String: [String: SetEntry]] = [:]
    /// Set when a change could not be written to disk. The change was then not applied.
    public var storageError: String?

    var records: [Table: [String: Record]] = [:]
    @ObservationIgnored private let db: Database
    @ObservationIgnored var clock: () -> Date
    /// Called after every change that reached the disk.
    @ObservationIgnored public var onChange: (() -> Void)?

    /// - Parameter url: the database file, or nil for a store that lives in memory only.
    public init(url: URL?, clock: @escaping () -> Date = { Date() }) throws {
        db = try Database(url: url)
        self.clock = clock
        let decoder = JSONDecoder()
        for table in Table.allCases where table != .plan {
            for data in try db.all(kind: table.rawValue) {
                index(table, try decoder.decode(Record.self, from: data))
            }
        }
        for data in try db.all(kind: Table.plan.rawValue) {
            let versions = try decoder.decode([PlanVersion].self, from: data)
            if let id = versions.first?.planID { plans[id] = versions }
        }
    }

    public var today: Day { _ = dayTick; return Day(clock()) }
    private var dayTick = 0
    /// Tells the views that the date may have changed while the app was asleep.
    public func refreshDay() { dayTick += 1 }

    // MARK: Writing

    private func index(_ table: Table, _ record: Record) {
        records[table, default: [:]][record.id] = record
        switch table {
        case .exercises: exercises[record.id] = Exercise(id: record.id, row: record.local)
        case .workouts: workouts[record.id] = Workout(id: record.id, row: record.local)
        case .changes: changes[record.id] = ChangeEntry(id: record.id, row: record.local)
        case .sets:
            let entry = SetEntry(id: record.id, row: record.local)
            for key in setsByWorkout.keys where key != entry.workoutID && setsByWorkout[key]?[entry.id] != nil {
                setsByWorkout[key]?[entry.id] = nil
            }
            setsByWorkout[entry.workoutID, default: [:]][entry.id] = entry
        case .plan: break
        }
    }

    private func unindex(_ table: Table, _ id: String) {
        records[table]?[id] = nil
        switch table {
        case .exercises: exercises[id] = nil
        case .workouts: workouts[id] = nil
        case .changes: changes[id] = nil
        case .sets: for key in setsByWorkout.keys { setsByWorkout[key]?[id] = nil }
        case .plan: break
        }
    }

    /// Applies several changes as one unit: all of them reach the disk, or none.
    @discardableResult
    func commit(records changed: [(Table, Record)] = [], removed: [(Table, String)] = [],
                plans changedPlans: [String: [PlanVersion]] = [:]) -> Bool {
        do {
            let encoder = JSONEncoder()
            try db.transaction {
                for (table, record) in changed { try db.put(kind: table.rawValue, id: record.id, json: encoder.encode(record)) }
                for (table, id) in removed { try db.delete(kind: table.rawValue, id: id) }
                for (id, versions) in changedPlans {
                    if versions.isEmpty { try db.delete(kind: Table.plan.rawValue, id: id) }
                    else { try db.put(kind: Table.plan.rawValue, id: id, json: encoder.encode(versions)) }
                }
            }
        } catch {
            storageError = error.localizedDescription
            return false
        }
        for (table, record) in changed { index(table, record) }
        for (table, id) in removed { unindex(table, id) }
        for (id, versions) in changedPlans { plans[id] = versions.isEmpty ? nil : versions }
        onChange?()
        return true
    }

    /// Only for the demo database.
    public func eraseAll() {
        commit(records: [], removed: records.flatMap { table, list in list.keys.map { (table, $0) } }, plans: plans.mapValues { _ in [] })
    }

    private func updated(_ table: Table, _ id: String, _ body: (inout Row) -> Void) -> (Table, Record) {
        var record = records[table]?[id] ?? Record(id: id, local: [:], base: nil)
        body(&record.local)
        return (table, record)
    }

    func change(_ action: String, _ reference: String) -> (Table, Record) {
        let id = Self.newID("c")
        return updated(.changes, id) { row in
            row.set(Col.changeID, id); row.set(Col.time, clock().ISO8601Format(.iso8601(timeZone: .current)))
            row.set(Col.author, "App"); row.set(Col.action, action); row.set(Col.reference, reference)
        }
    }

    static func newID(_ prefix: String) -> String { prefix + "-" + UUID().uuidString.lowercased() }

    // MARK: Meta

    public func meta(_ key: String) -> String? {
        (try? db.all(kind: "meta"))?.compactMap { try? JSONDecoder().decode([String].self, from: $0) }
            .first { $0.first == key }?.last
    }

    public func setMeta(_ key: String, _ value: String?) {
        do {
            if let value { try db.put(kind: "meta", id: key, json: JSONEncoder().encode([key, value])) }
            else { try db.delete(kind: "meta", id: key) }
        } catch { storageError = error.localizedDescription }
    }

    // MARK: Exercises

    public func exerciseName(_ id: String) -> String { exercises[id]?.name ?? id }

    public var library: [Exercise] {
        exercises.values.filter { $0.status != .archived }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public var categories: [String] {
        Array(Set(library.compactMap(\.category))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Creates or updates. A new exercise passes an empty ID.
    @discardableResult
    public func save(_ exercise: Exercise) -> String {
        var e = exercise
        let isNew = e.id.isEmpty
        if isNew { e.id = Self.newID("ex") }
        var list = [updated(.exercises, e.id) { e.write(to: &$0) }]
        if isNew { list.append(change("Übung angelegt: \(e.name)", e.id)) }
        commit(records: list)
        return e.id
    }

    public func archiveExercise(_ id: String) {
        guard let e = exercises[id] else { return }
        commit(records: [updated(.exercises, id) { $0.set(Col.status, Exercise.Status.archived.rawValue) },
                         change("Übung archiviert: \(e.name)", id)])
    }

    // MARK: Plan

    public func head(_ planID: String) -> PlanUnit? {
        plans[planID].flatMap(Self.head).map { PlanUnit(planID: planID, version: $0.version, content: $0.content) }
    }

    static func head(_ versions: [PlanVersion]) -> PlanVersion? { versions.last { $0.content.status != .proposal } }

    /// A proposal waiting for an answer: newer than the version in force.
    static func openProposal(_ versions: [PlanVersion]) -> PlanVersion? {
        versions.last.flatMap { $0.content.status == .proposal ? $0 : nil }
    }

    /// All planned units in force, without archived ones.
    public var units: [PlanUnit] {
        plans.keys.compactMap(head).filter { $0.content.status == .active }.sorted {
            ($0.date ?? Day(number: .max), $0.name, $0.planID) < ($1.date ?? Day(number: .max), $1.name, $1.planID)
        }
    }

    public var proposals: [PlanUnit] {
        plans.values.compactMap(Self.openProposal)
            .map { PlanUnit(planID: $0.planID, version: $0.version, content: $0.content) }
            .sorted { ($0.date ?? Day(number: .max), $0.name) < ($1.date ?? Day(number: .max), $1.name) }
    }

    static func sameName(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// One unit per workout name: today's, else the next, else an undated one, else the latest past one.
    /// This is the list of workouts the person or the coach has defined; the code knows no names of its own.
    public var definitions: [PlanUnit] {
        let now = today
        func rank(_ u: PlanUnit) -> (Int, Int) {
            guard let d = u.date else { return (1, 0) }
            return d >= now ? (0, d.number) : (2, -d.number)
        }
        var best: [PlanUnit] = []
        for unit in units {
            if let i = best.firstIndex(where: { Self.sameName($0.name, unit.name) }) {
                if rank(unit) < rank(best[i]) { best[i] = unit }
            } else { best.append(unit) }
        }
        return best.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Undated units to offer beside the calendar. One that is already planned for today or later under the same name
    /// is left out, so a plan with a template and dated units shows each workout once.
    public var anytimeUnits: [PlanUnit] {
        let all = units, now = today
        let planned = all.filter { unit in unit.date.map { $0 >= now } ?? false && workout(for: unit) == nil }
        return all.filter { unit in unit.date == nil && !planned.contains { Self.sameName($0.name, unit.name) } }
    }

    /// The workout that was done for a planned unit, if any.
    public func workout(for unit: PlanUnit) -> Workout? {
        workouts.values.filter { $0.planID == unit.planID && $0.status != .discarded }.max { ($0.date ?? .init(number: 0)) < ($1.date ?? .init(number: 0)) }
    }

    @discardableResult
    public func createUnit(_ content: PlanContent) -> String {
        let id = Self.newID("p")
        commit(records: [change("Einheit angelegt: \(content.name)", "\(id) v1")],
               plans: [id: [PlanVersion(planID: id, version: 1, content: content, synced: false)]])
        return id
    }

    /// Adds a new version to a unit. An unanswered proposal stays open and gets the same change.
    static func appending(_ versions: [PlanVersion], _ transform: (inout PlanContent) -> Void) -> [PlanVersion]? {
        guard let first = versions.first, let last = versions.last, let head = head(versions) else { return nil }
        var content = head.content
        transform(&content)
        guard content != head.content else { return nil }
        var out = versions
        out.append(PlanVersion(planID: first.planID, version: last.version + 1, content: content, synced: false))
        if var proposal = openProposal(versions)?.content {
            transform(&proposal)
            out.append(PlanVersion(planID: first.planID, version: last.version + 2, content: proposal, synced: false))
        }
        return out
    }

    public func editUnit(_ planID: String, action: String, _ transform: (inout PlanContent) -> Void) {
        guard let versions = plans[planID], let next = Self.appending(versions, transform), let new = Self.head(next) else { return }
        commit(records: [change("\(action): \(new.content.name)", "\(planID) v\(new.version)")], plans: [planID: next])
    }

    /// Open units of the same workout after this one, which can take over an edit.
    public func laterUnits(like planID: String) -> [PlanUnit] {
        guard let unit = head(planID) else { return [] }
        return units.filter {
            $0.planID != planID && Self.sameName($0.name, unit.name) && workout(for: $0) == nil
                && ($0.date.map { $0 >= max(today, unit.date ?? today) } ?? true)
        }
    }

    public func move(_ planID: String, to date: Day?) {
        editUnit(planID, action: date.map { "Einheit verschoben auf \($0.iso)" } ?? "Einheit ohne Termin") { $0.date = date }
    }

    public func archiveUnit(_ planID: String) { editUnit(planID, action: "Einheit archiviert") { $0.status = .archived } }

    /// Puts a defined workout on a day. `replacing` keeps its place in the week but gets the new content.
    public func schedule(_ definition: PlanUnit, on date: Day, replacing planID: String? = nil) {
        if let planID {
            editUnit(planID, action: "Einheit ersetzt") { $0.name = definition.name; $0.items = definition.items }
        } else {
            createUnit(PlanContent(name: definition.name, date: date, items: definition.items))
        }
    }

    /// Makes the day free. The workout itself stays available, undated if this was its only unit.
    public func clearSlot(_ planID: String) {
        guard let unit = head(planID) else { return }
        if units.contains(where: { $0.planID != planID && Self.sameName($0.name, unit.name) }) { archiveUnit(planID) }
        else { move(planID, to: nil) }
    }

    /// Copies one week's units to another week, skipping days that already have the same workout.
    @discardableResult
    public func copyWeek(from monday: Day, to target: Day) -> Int {
        let all = units
        let source = all.filter { $0.date.map { $0 >= monday && $0 < monday + 7 } ?? false }
        var count = 0
        for unit in source {
            let date = unit.date! - monday.number + target.number
            if all.contains(where: { $0.date == date && Self.sameName($0.name, unit.name) }) { continue }
            createUnit(PlanContent(name: unit.name, date: date, items: unit.items))
            count += 1
        }
        return count
    }

    public func answerProposal(_ planID: String, accept: Bool) {
        guard let versions = plans[planID], let proposal = Self.openProposal(versions) else { return }
        var content = proposal.content
        if accept { content.status = .active }
        else if let head = Self.head(versions) { content = head.content }
        else { content.status = .archived }
        let new = PlanVersion(planID: planID, version: proposal.version + 1, content: content, synced: false)
        commit(records: [change("Vorschlag \(accept ? "übernommen" : "abgelehnt"): \(proposal.content.name)", "\(planID) v\(proposal.version)")],
               plans: [planID: versions + [new]])
    }

    // MARK: Workouts

    public var running: Workout? { workouts.values.filter { $0.status == .running }.min { $0.id < $1.id } }

    /// Finished workouts, newest first.
    public var history: [Workout] {
        workouts.values.filter { $0.status == .done && $0.date != nil }.sorted { ($0.date!, $0.id) > ($1.date!, $1.id) }
    }

    /// Starts a workout from a unit, or a free one. Returns the running one if there already is one.
    @discardableResult
    public func start(_ unit: PlanUnit?) -> String? {
        if let running { return running.id }
        let id = Self.newID("w")
        let record = updated(.workouts, id) { row in
            row.set(Col.workoutID, id); row.set(Col.date, today.iso); row.set(Col.status, WorkoutStatus.running.rawValue)
            row.set(Col.workout, unit?.name ?? "Freies Training")
            row.set(Col.planID, unit?.planID); row.set(Col.planVersion, unit.map { String($0.version) })
            row.set(Col.snapshot, unit.flatMap { Workout.encode($0.items) })
        }
        return commit(records: [record]) ? id : nil
    }

    public func items(of workoutID: String) -> [WorkoutItem] {
        if let json = records[.workouts]?[workoutID]?.extra["items"],
           let items = try? JSONDecoder().decode([WorkoutItem].self, from: Data(json.utf8)) { return items }
        guard let workout = workouts[workoutID] else { return [] }
        // Seen for the first time on this device: rebuild from the plan at start plus the logged sets.
        var items = workout.snapshot.enumerated().map { i, p in
            WorkoutItem(position: i + 1, plannedExerciseID: p.exerciseID, exerciseID: p.exerciseID, sets: p.sets, reps: p.reps)
        }
        for entry in sets(in: workoutID) where entry.status != .withdrawn {
            if let i = items.firstIndex(where: { item in
                entry.position.map { $0 == item.position } ?? (item.plannedExerciseID == entry.plannedExerciseID && entry.plannedExerciseID != nil)
            }) {
                items[i].exerciseID = entry.exerciseID
            } else if !items.contains(where: { $0.exerciseID == entry.exerciseID }) || entry.position != nil {
                items.append(WorkoutItem(position: entry.position ?? (items.map(\.position).max() ?? 0) + 1,
                                         plannedExerciseID: entry.plannedExerciseID, exerciseID: entry.exerciseID))
            }
        }
        return items
    }

    private func saving(_ items: [WorkoutItem], in workoutID: String) -> (Table, Record)? {
        guard var record = records[.workouts]?[workoutID], let data = try? JSONEncoder().encode(items) else { return nil }
        record.extra["items"] = String(decoding: data, as: UTF8.self)
        return (.workouts, record)
    }

    private func editItems(_ workoutID: String, also extra: [(Table, Record)] = [], plans: [String: [PlanVersion]] = [:],
                           _ body: (inout [WorkoutItem]) -> Void) {
        var list = items(of: workoutID)
        body(&list)
        guard let record = saving(list, in: workoutID) else { return }
        commit(records: [record] + extra, plans: plans)
    }

    public func addItem(_ exerciseID: String, to workoutID: String) {
        editItems(workoutID) { items in
            items.append(WorkoutItem(position: (items.map(\.position).max() ?? 0) + 1, plannedExerciseID: nil, exerciseID: exerciseID, sets: 1))
        }
    }

    /// One more set in this workout only. The plan stays as it is.
    public func addSetSlot(_ workoutID: String, position: Int) {
        let count = slotCount(workoutID, position: position)
        editItems(workoutID) { items in
            if let i = items.firstIndex(where: { $0.position == position }) { items[i].sets = count + 1 }
        }
    }

    public func slotCount(_ workoutID: String, position: Int) -> Int {
        guard let item = items(of: workoutID).first(where: { $0.position == position }) else { return 0 }
        let highest = loggedSets(workoutID, item: item).compactMap(\.number).max() ?? 0
        return max(item.sets ?? 1, highest)
    }

    // MARK: Sets

    /// Every stored set row of a workout, including skipped and withdrawn ones.
    public func sets(in workoutID: String) -> [SetEntry] {
        (setsByWorkout[workoutID] ?? [:]).values.sorted {
            ($0.position ?? .max, $0.number ?? .max, $0.id) < ($1.position ?? .max, $1.number ?? .max, $1.id)
        }
    }

    private func belongs(_ entry: SetEntry, to item: WorkoutItem) -> Bool {
        if let p = entry.position { return p == item.position }
        return entry.plannedExerciseID.map { $0 == item.plannedExerciseID } ?? (entry.exerciseID == item.exerciseID)
    }

    public func loggedSets(_ workoutID: String, item: WorkoutItem) -> [SetEntry] {
        sets(in: workoutID).filter { $0.status == .done && belongs($0, to: item) }
    }

    public func isSkipped(_ workoutID: String, item: WorkoutItem) -> Bool {
        sets(in: workoutID).contains { $0.status == .skipped && belongs($0, to: item) }
    }

    /// Stores a set. The slot (position, number) keeps its Set-ID for good, so correcting or
    /// re-ticking changes the same row. Empty values stay empty.
    @discardableResult
    public func log(_ workoutID: String, position: Int, number: Int, kg: Double?, reps: Int?, rir: Double? = nil) -> String? {
        guard let item = items(of: workoutID).first(where: { $0.position == position }) else { return nil }
        let existing = sets(in: workoutID).first { $0.number == number && $0.status != .skipped && belongs($0, to: item) }
        let id = existing?.id ?? Self.newID("s")
        // A correction keeps the exercise the set was done with, even if the slot was swapped afterwards.
        let isCorrection = existing?.status == .done
        let exerciseID = isCorrection ? existing!.exerciseID : item.exerciseID
        if isCorrection, let e = existing, e.kg == kg, e.reps == reps, e.rir == rir { return id }
        var list = [updated(.sets, id) { row in
            row.set(Col.setID, id); row.set(Col.workoutID, workoutID)
            row.set(Col.plannedExercise, item.plannedExerciseID); row.set(Col.actualExercise, exerciseID)
            row.set(Col.setNumber, String(number)); row.set(Col.position, String(position))
            row.set(Col.kg, kg.map(Format.plain)); row.set(Col.reps, reps.map(String.init)); row.set(Col.rir, rir.map(Format.plain))
            row.set(Col.status, SetStatus.done.rawValue)
            if existing == nil { row.set(Col.source, "App") }
        }]
        if isCorrection { list.append(change("Satz korrigiert: \(exerciseName(exerciseID)), Satz \(number)", id)) }
        for skip in sets(in: workoutID) where skip.status == .skipped && belongs(skip, to: item) {
            list.append(updated(.sets, skip.id) { $0.set(Col.status, SetStatus.withdrawn.rawValue) })
        }
        return commit(records: list) ? id : nil
    }

    public func withdraw(_ setID: String) {
        guard records[.sets]?[setID] != nil else { return }
        commit(records: [updated(.sets, setID) { $0.set(Col.status, SetStatus.withdrawn.rawValue) }])
    }

    public func setSkipped(_ skipped: Bool, _ workoutID: String, position: Int) {
        guard let item = items(of: workoutID).first(where: { $0.position == position }), isSkipped(workoutID, item: item) != skipped else { return }
        let existing = sets(in: workoutID).first { $0.number == nil && $0.status != .done && belongs($0, to: item) }
        let id = existing?.id ?? Self.newID("s")
        commit(records: [updated(.sets, id) { row in
            row.set(Col.setID, id); row.set(Col.workoutID, workoutID)
            row.set(Col.plannedExercise, item.plannedExerciseID); row.set(Col.actualExercise, item.exerciseID)
            row.set(Col.position, String(position)); row.set(Col.source, "App")
            row.set(Col.status, (skipped ? SetStatus.skipped : .withdrawn).rawValue)
        }])
    }

    // MARK: Swapping

    /// The later units a permanent swap would change.
    public func permanentSwapTargets(_ workoutID: String, position: Int) -> [PlanUnit] {
        guard let workout = workouts[workoutID], let item = items(of: workoutID).first(where: { $0.position == position }) else { return [] }
        return units.filter { unit in
            Self.sameName(unit.name, workout.name) && unit.planID != workout.planID
                && (unit.date.map { $0 > today } ?? true) && self.workout(for: unit) == nil
                && Self.swapIndex(unit.items, item) != nil
        }
    }

    private static func swapIndex(_ items: [PlanItem], _ item: WorkoutItem) -> Int? {
        for id in [item.plannedExerciseID, item.exerciseID].compactMap({ $0 }) {
            let same = item.position - 1
            if items.indices.contains(same), items[same].exerciseID == id { return same }
            if let i = items.firstIndex(where: { $0.exerciseID == id }) { return i }
        }
        return nil
    }

    /// Does another exercise in this slot. Sets already logged keep the exercise they were done with,
    /// and no weight is carried over. With `permanent`, later units of the same workout change too;
    /// this workout keeps the plan version it started with.
    public func swap(_ workoutID: String, position: Int, to newID: String, permanent: Bool = false) {
        guard let workout = workouts[workoutID], let item = items(of: workoutID).first(where: { $0.position == position }),
              item.exerciseID != newID || permanent else { return }
        var extra: [(Table, Record)] = []
        var changedPlans: [String: [PlanVersion]] = [:]
        let old = item.plannedExerciseID ?? item.exerciseID
        if permanent {
            var ids = permanentSwapTargets(workoutID, position: position).map(\.planID)
            // The unit itself gets a new version, so that copies made from it later use the new exercise.
            if let own = workout.planID, let unit = head(own), unit.content.status == .active { ids.append(own) }
            for id in ids {
                guard let versions = plans[id] else { continue }
                changedPlans[id] = Self.appending(versions) { content in
                    if let i = Self.swapIndex(content.items, item) { content.items[i].exerciseID = newID }
                }
            }
        }
        extra.append(change("\(permanent ? "Dauerhaft" : "Nur heute") getauscht: \(exerciseName(old)) → \(exerciseName(newID))",
                            "\(workoutID) Position \(position)"))
        if var e = exercises[old], old != newID, !e.alternatives.contains(newID) {
            e.alternatives.append(newID)
            extra.append(updated(.exercises, old) { e.write(to: &$0) })
        }
        editItems(workoutID, also: extra, plans: changedPlans) { items in
            if let i = items.firstIndex(where: { $0.position == position }) { items[i].exerciseID = newID }
        }
    }

    // MARK: Finishing

    private func setStatus(_ workoutID: String, _ status: WorkoutStatus, _ action: String) {
        guard let workout = workouts[workoutID] else { return }
        commit(records: [updated(.workouts, workoutID) { $0.set(Col.status, status.rawValue) }, change("\(action): \(workout.name)", workoutID)])
    }

    public func finish(_ workoutID: String) { setStatus(workoutID, .done, "Einheit abgeschlossen") }
    /// Keeps the rows, but they no longer count anywhere.
    public func discard(_ workoutID: String) { setStatus(workoutID, .discarded, "Einheit verworfen") }

    public func setNote(_ workoutID: String, _ note: String) {
        guard workouts[workoutID]?.note ?? "" != note.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        commit(records: [updated(.workouts, workoutID) { $0.set(Col.note, note) }])
    }
}
