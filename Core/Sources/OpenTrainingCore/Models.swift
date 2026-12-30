import Foundation

public struct Exercise: Identifiable, Hashable, Sendable {
    public enum Status: String, Sendable { case active = "aktiv", idea = "Idee", archived = "archiviert" }

    public var id: String
    public var name: String
    public var category: String?
    public var variant: String?
    public var alternatives: [String]
    public var video: String?
    public var note: String?
    public var status: Status

    public init(id: String, name: String, category: String? = nil, variant: String? = nil, alternatives: [String] = [],
                video: String? = nil, note: String? = nil, status: Status = .active) {
        self.id = id; self.name = name; self.category = category; self.variant = variant
        self.alternatives = alternatives; self.video = video; self.note = note; self.status = status
    }

    init(id: String, row: Row) {
        self.id = id
        name = row[Col.name] ?? id
        category = row[Col.category]
        variant = row[Col.variant]
        alternatives = (row[Col.alternatives] ?? "").split(whereSeparator: { ",;\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        video = row[Col.video]
        note = row[Col.note]
        status = Status(loose: row[Col.status]) ?? .active
    }

    func write(to row: inout Row) {
        row.set(Col.id, id); row.set(Col.name, name); row.set(Col.category, category); row.set(Col.variant, variant)
        row.set(Col.alternatives, alternatives.joined(separator: ", ")); row.set(Col.video, video)
        row.set(Col.note, note); row.set(Col.status, status.rawValue)
    }

    public var videoURL: URL? { WebLink.url(video) }
}

public enum WebLink {
    /// Only web links are opened. A missing scheme is completed with https.
    public static func url(_ text: String?) -> URL? {
        guard var t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, !t.contains(" ") else { return nil }
        if !t.contains("://") { t = "https://" + t }
        guard let url = URL(string: t), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host()?.contains(".") == true else { return nil }
        return url
    }
}

extension RawRepresentable where RawValue == String, Self: CaseIterable {
    init?(loose text: String?) {
        guard let t = text?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        guard let hit = Self.allCases.first(where: { $0.rawValue.lowercased() == t }) else { return nil }
        self = hit
    }
}
extension Exercise.Status: CaseIterable {}

public struct PlanItem: Hashable, Sendable, Codable {
    public var exerciseID: String
    public var sets: Int?
    public var reps: String?
    public init(exerciseID: String, sets: Int? = nil, reps: String? = nil) {
        self.exerciseID = exerciseID; self.sets = sets; self.reps = reps
    }
    /// "3 × 8–12", or whatever part of it is known.
    public var target: String? {
        let r = reps?.replacingOccurrences(of: "-", with: "–")
        switch (sets, r) {
        case (let s?, let r?): return "\(s) × \(r)"
        case (let s?, nil): return s == 1 ? "1 Satz" : "\(s) Sätze"
        case (nil, let r?): return r
        default: return nil
        }
    }
}

public enum PlanStatus: String, Sendable, Codable, CaseIterable {
    case active = "aktiv", proposal = "Vorschlag", archived = "archiviert"
}

/// What a planned unit says, independent of its version.
public struct PlanContent: Hashable, Sendable, Codable {
    public var name: String
    public var date: Day?
    public var status: PlanStatus
    public var items: [PlanItem]
    public init(name: String, date: Day? = nil, status: PlanStatus = .active, items: [PlanItem] = []) {
        self.name = name; self.date = date; self.status = status; self.items = items
    }
}

/// One immutable version of a planned unit. Every change adds a version; old ones stay.
public struct PlanVersion: Hashable, Sendable, Codable {
    public var planID: String
    public var version: Int
    public var content: PlanContent
    /// False until the sheet has been seen to contain exactly this version.
    public var synced: Bool
}

/// A planned unit at its current version.
public struct PlanUnit: Identifiable, Hashable, Sendable {
    public var id: String { planID }
    public let planID: String
    public let version: Int
    public let content: PlanContent
    public var name: String { content.name }
    public var date: Day? { content.date }
    public var items: [PlanItem] { content.items }
}

public enum WorkoutStatus: String, Sendable, CaseIterable {
    case running = "läuft", done = "erledigt", discarded = "verworfen"
}

public struct Workout: Identifiable, Hashable, Sendable {
    public let id: String
    public var date: Day?
    public var planID: String?
    public var planVersion: Int?
    public var name: String
    public var status: WorkoutStatus
    public var note: String?
    /// The plan as it was when the workout started. Later plan changes never touch it.
    public var snapshot: [PlanItem]

    init(id: String, row: Row) {
        self.id = id
        date = row[Col.date].flatMap { Day($0) }
        planID = row[Col.planID]
        planVersion = Format.integer(row[Col.planVersion])
        name = row[Col.workout] ?? "Training"
        status = WorkoutStatus(loose: row[Col.status]) ?? .done
        note = row[Col.note]
        snapshot = Self.decode(row[Col.snapshot])
    }

    private struct SnapshotItem: Codable { var übung: String; var sätze: Int?; var wdh: String? }

    static func encode(_ items: [PlanItem]) -> String? {
        guard !items.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try? encoder.encode(items.map { SnapshotItem(übung: $0.exerciseID, sätze: $0.sets, wdh: $0.reps) })
        return data.map { String(decoding: $0, as: UTF8.self) }
    }

    static func decode(_ text: String?) -> [PlanItem] {
        guard let text, let items = try? JSONDecoder().decode([SnapshotItem].self, from: Data(text.utf8)) else { return [] }
        return items.map { PlanItem(exerciseID: $0.übung, sets: $0.sätze, reps: $0.wdh) }
    }
}

public enum SetStatus: String, Sendable, CaseIterable {
    case done = "erledigt", skipped = "ausgelassen", withdrawn = "zurückgenommen"
}

public struct SetEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public var workoutID: String
    public var plannedExerciseID: String?
    public var exerciseID: String
    public var number: Int?
    public var kg: Double?
    public var reps: Int?
    public var rir: Double?
    public var status: SetStatus
    public var position: Int?
    /// False for rows that somebody else typed into the sheet.
    public var fromApp: Bool

    init(id: String, row: Row) {
        self.id = id
        workoutID = row[Col.workoutID] ?? ""
        plannedExerciseID = row[Col.plannedExercise]
        exerciseID = row[Col.actualExercise] ?? row[Col.plannedExercise] ?? ""
        number = Format.integer(row[Col.setNumber])
        kg = Format.number(row[Col.kg])
        reps = Format.integer(row[Col.reps])
        rir = Format.number(row[Col.rir])
        status = SetStatus(loose: row[Col.status]) ?? .done
        position = Format.integer(row[Col.position])
        fromApp = row[Col.source] == "App"
    }
}

/// One exercise slot inside a workout: what was planned, and what is done instead.
public struct WorkoutItem: Identifiable, Hashable, Sendable, Codable {
    public var id: Int { position }
    /// 1-based. Planned slots first, added ones after.
    public var position: Int
    public var plannedExerciseID: String?
    public var exerciseID: String
    public var sets: Int?
    public var reps: String?
    public var isSwapped: Bool { plannedExerciseID != nil && plannedExerciseID != exerciseID }
    public var target: String? { PlanItem(exerciseID: exerciseID, sets: sets, reps: reps).target }
}

public struct ChangeEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public var time: String
    public var author: String
    public var action: String
    public var reference: String
    init(id: String, row: Row) {
        self.id = id
        time = row[Col.time] ?? ""; author = row[Col.author] ?? ""
        action = row[Col.action] ?? ""; reference = row[Col.reference] ?? ""
    }
}

/// A synced row. `base` is the sheet's content as last seen; the row has unsent changes while `local != base`.
public struct Record: Codable, Hashable, Sendable {
    public var id: String
    public var local: Row
    public var base: Row?
    /// Device-only data that is never sent.
    public var extra: Row = [:]
    public var isDirty: Bool { local != base }
}
