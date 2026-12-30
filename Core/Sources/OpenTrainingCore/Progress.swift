import Foundation

/// One workout's sets of one exact variant.
public struct Session: Identifiable, Hashable, Sendable {
    public var id: String { workoutID }
    public let workoutID: String
    public let workoutName: String
    public let date: Day
    public let sets: [SetEntry]
    /// Nil when no weight was logged. Never zero as a stand-in.
    public var topKg: Double? { sets.compactMap(\.kg).max() }
    public var totalReps: Int? {
        let reps = sets.compactMap(\.reps)
        return reps.isEmpty ? nil : reps.reduce(0, +)
    }
}

extension TrainingStore {
    /// Sessions of exactly this exercise or variant, oldest first. Other variants are never mixed in.
    public func sessions(of exerciseID: String) -> [Session] {
        workouts.values.compactMap { w -> Session? in
            guard w.status != .discarded, let date = w.date else { return nil }
            let done = sets(in: w.id).filter { $0.status == .done && $0.exerciseID == exerciseID }
            return done.isEmpty ? nil : Session(workoutID: w.id, workoutName: w.name, date: date, sets: done)
        }
        .sorted { ($0.date, $0.workoutID) < ($1.date, $1.workoutID) }
    }

    /// The last time this exact variant was done before the given workout.
    public func lastSession(of exerciseID: String, before workoutID: String? = nil) -> Session? {
        let limit = workoutID.flatMap { workouts[$0]?.date } ?? today
        return sessions(of: exerciseID).last { $0.workoutID != workoutID && $0.date <= limit }
    }

    /// Exercises with at least one logged set, most recent first.
    public var trackedExercises: [String] {
        var latest: [String: Day] = [:]
        for w in workouts.values where w.status != .discarded {
            guard let date = w.date else { continue }
            for s in sets(in: w.id) where s.status == .done && !s.exerciseID.isEmpty {
                latest[s.exerciseID] = max(latest[s.exerciseID] ?? date, date)
            }
        }
        return latest.sorted { ($1.value, exerciseName($0.key)) < ($0.value, exerciseName($1.key)) }.map(\.key)
    }

    public struct Week: Identifiable, Hashable, Sendable {
        public var id: Int { monday.number }
        public let monday: Day
        /// Nil when nothing was logged that week.
        public let count: Int?
    }

    /// Finished workouts per week, from the first logged week on.
    public func weeklyFrequency(last limit: Int) -> [Week] {
        let counts = Dictionary(grouping: history, by: { $0.date!.monday }).mapValues(\.count)
        guard let first = counts.keys.min() else { return [] }
        let current = today.monday
        let start = max(first, current - 7 * (limit - 1))
        guard start <= current else { return [] }
        return stride(from: start.number, through: current.number, by: 7).map { Week(monday: Day(number: $0), count: counts[Day(number: $0)]) }
    }

    public var totalLoggedSets: Int {
        workouts.values.filter { $0.status != .discarded }.reduce(0) { $0 + sets(in: $1.id).count { $0.status == .done } }
    }
}
