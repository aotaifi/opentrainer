import Foundation

/// Invented sample data for trying the app. It lives in its own database and is never sent anywhere.
public enum DemoData {
    private static let library: [(id: String, name: String, category: String, variant: String, alternatives: String?, note: String?)] = [
        ("incline-db", "Incline DB Press", "Push", "Kurzhantel · Bank", "chest-press, flat-bench", "Bank auf 30°, Schultern tief"),
        ("flat-bench", "Flat Bench", "Push", "Langhantel", "chest-press", nil),
        ("chest-press", "Chest Press", "Push", "Maschine", nil, nil),
        ("lateral-raise", "Cable Lateral Raise", "Push", "Kabelzug", nil, nil),
        ("cable-fly", "Cable Fly", "Push", "Kabelzug", nil, nil),
        ("overhead-triceps", "Overhead Triceps", "Push", "Kabelzug", nil, nil),
        ("cable-row", "Cable Row", "Pull", "Kabelzug", "chest-row", "Brust raus, Ellbogen eng"),
        ("chest-row", "Chest Supported Row", "Pull", "Maschine", nil, nil),
        ("lat-pulldown", "Lat Pulldown", "Pull", "Maschine", nil, nil),
        ("hip-thrust", "Hip Thrust", "Legs", "Langhantel", nil, "Kinn zur Brust, oben kurz halten"),
        ("leg-press", "Leg Press", "Legs", "Maschine", nil, nil),
        ("leg-curl", "Leg Curl", "Legs", "Maschine", nil, nil),
        ("wall-sit", "Wall Sit", "Ski", "Körpergewicht", nil, nil),
        ("lateral-jumps", "Lateral Jumps", "Ski", "Körpergewicht", nil, nil),
        ("hip-mobility", "Hüftmobilität 90/90", "Mobility", "Matte", nil, nil),
    ]

    private static let workouts: [(name: String, weekday: Int, items: [(String, Int, String)])] = [
        ("Push", 0, [("incline-db", 3, "6-10"), ("flat-bench", 2, "6-10"), ("lateral-raise", 3, "12-20"), ("overhead-triceps", 2, "10-15")]),
        ("Pull", 1, [("cable-row", 3, "8-12"), ("lat-pulldown", 3, "8-12")]),
        ("Legs", 3, [("hip-thrust", 3, "8-12"), ("leg-press", 3, "8-12"), ("leg-curl", 2, "10-15")]),
        ("Upper", 4, [("flat-bench", 3, "6-10"), ("lat-pulldown", 3, "8-12"), ("cable-fly", 2, "12-15")]),
        ("Ski", 6, [("wall-sit", 3, "45 s"), ("lateral-jumps", 3, "20"), ("hip-mobility", 2, "60 s")]),
    ]

    private static let weights: [String: [Double]] = [
        "incline-db": [14, 16, 18, 18, 20, 22], "flat-bench": [50, 50, 52.5, 55, 55, 57.5], "lateral-raise": [5, 5, 7.5, 7.5, 7.5, 7.5],
        "overhead-triceps": [15, 17.5, 17.5, 20, 20, 20], "cable-row": [40, 45, 45, 50, 50, 55], "lat-pulldown": [45, 45, 50, 50, 55, 55],
        "hip-thrust": [60, 70, 70, 80, 80, 90], "leg-press": [100, 110, 120, 120, 130, 140], "leg-curl": [30, 30, 35, 35, 40, 40],
    ]

    @MainActor
    public static func fill(_ store: TrainingStore) {
        var records: [(Table, Record)] = []
        var plans: [String: [PlanVersion]] = [:]
        func add(_ table: Table, _ id: String, _ values: [String: String?]) {
            var row: Row = [:]
            for (column, value) in values { row.set(column, value) }
            row.set(table.idColumn, id)
            records.append((table, Record(id: id, local: row, base: row)))
        }
        for e in library {
            add(.exercises, e.id, [Col.name: e.name, Col.category: e.category, Col.variant: e.variant, Col.alternatives: e.alternatives, Col.note: e.note])
        }
        let today = store.today
        for week in -6...1 {
            for (index, workout) in workouts.enumerated() {
                let date = today.monday + week * 7 + workout.weekday
                let id = "demo-\(week)-\(index)"
                let items = workout.items.map { PlanItem(exerciseID: $0.0, sets: $0.1, reps: $0.2) }
                plans[id] = [PlanVersion(planID: id, version: 1, content: PlanContent(name: workout.name, date: date, items: items), synced: true)]
                // Real weeks are uneven, so some units stay open.
                guard date < today, (week + 6 + index * 2) % 7 != 5 else { continue }
                add(.workouts, "w-" + id, [Col.date: date.iso, Col.planVersion: "1", Col.status: WorkoutStatus.done.rawValue, Col.planID: id,
                                           Col.workout: workout.name, Col.snapshot: Workout.encode(items)])
                for (position, item) in items.enumerated() {
                    for number in 1...(item.sets ?? 1) {
                        let kg = weights[item.exerciseID].map { $0[min(max(week + 6, 0), 5)] }
                        let low = Int((item.reps ?? "").prefix { $0.isNumber })
                        add(.sets, "s-\(id)-\(position)-\(number)", [
                            Col.workoutID: "w-" + id, Col.plannedExercise: item.exerciseID, Col.actualExercise: item.exerciseID,
                            Col.setNumber: String(number), Col.position: String(position + 1), Col.kg: kg.map(Format.plain),
                            Col.reps: item.reps?.hasSuffix("s") == true ? nil : low.map { String($0 + 3 - number + (week & 1)) },
                            Col.status: SetStatus.done.rawValue, Col.source: "App",
                        ])
                    }
                }
            }
        }
        store.commit(records: records, plans: plans)
    }
}
