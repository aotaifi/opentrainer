import Foundation

/// One raw cell as the Sheets API sends and accepts it.
public enum Cell: Equatable, Sendable, Codable {
    /// In a write request: leave the existing cell untouched.
    case null
    case string(String)
    case number(Double)
    case bool(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .string(try c.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        }
    }

    public var isBlank: Bool {
        switch self {
        case .null: true
        case .string(let s): s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: false
        }
    }
}

public enum ColumnKind: Sendable { case text, number, date }

public struct Column: Sendable {
    public let name: String
    public let kind: ColumnKind
    init(_ name: String, _ kind: ColumnKind = .text) { self.name = name; self.kind = kind }
}

/// A row keyed by column name. A missing key means an empty cell; empty strings are never stored.
public typealias Row = [String: String]

/// The tabs of the training sheet. Columns are found by header name, so their order is free
/// and extra columns are left alone.
public enum Table: String, CaseIterable, Codable, Sendable {
    case exercises = "Exercises", plan = "Plan", workouts = "Workouts", sets = "Sets", changes = "Changes"

    public var columns: [Column] {
        switch self {
        case .exercises:
            [.init(Col.id), .init(Col.name), .init(Col.category), .init(Col.variant), .init(Col.alternatives),
             .init(Col.video), .init(Col.note), .init(Col.status)]
        case .plan:
            [.init(Col.planID), .init(Col.date, .date), .init(Col.workout), .init(Col.exerciseID),
             .init(Col.order, .number), .init(Col.targetSets, .number), .init(Col.reps), .init(Col.version, .number),
             .init(Col.status)]
        case .workouts:
            [.init(Col.workoutID), .init(Col.date, .date), .init(Col.planVersion, .number), .init(Col.status),
             .init(Col.note), .init(Col.planID), .init(Col.workout), .init(Col.snapshot)]
        case .sets:
            [.init(Col.setID), .init(Col.workoutID), .init(Col.plannedExercise), .init(Col.actualExercise),
             .init(Col.setNumber, .number), .init(Col.kg, .number), .init(Col.reps, .number), .init(Col.rir, .number),
             .init(Col.status), .init(Col.position, .number), .init(Col.source)]
        case .changes:
            [.init(Col.time), .init(Col.author), .init(Col.action), .init(Col.reference), .init(Col.changeID)]
        }
    }

    /// The column that identifies a row. Plan rows are identified by plan ID, version and order together.
    public var idColumn: String {
        switch self {
        case .exercises: Col.id
        case .plan: Col.planID
        case .workouts: Col.workoutID
        case .sets: Col.setID
        case .changes: Col.changeID
        }
    }

    func kind(of column: String) -> ColumnKind { columns.first { $0.name == column }?.kind ?? .text }
}

public enum Col {
    public static let id = "ID", name = "Name", category = "Kategorie", variant = "Gerät/Variante"
    public static let alternatives = "Alternativen-IDs", video = "Video-URL", note = "Notiz", status = "Status"
    public static let planID = "Plan-ID", date = "Datum", workout = "Workout", exerciseID = "Übungs-ID"
    public static let order = "Reihenfolge", targetSets = "Soll-Sätze", reps = "Wdh.", version = "Version"
    public static let workoutID = "Workout-ID", planVersion = "Plan-Version", snapshot = "Plan bei Start"
    public static let setID = "Set-ID", plannedExercise = "Geplante Übungs-ID", actualExercise = "Ausgeführte Übungs-ID"
    public static let setNumber = "Satz-Nr.", kg = "kg", rir = "RIR", position = "Position", source = "Quelle"
    public static let time = "Zeit", author = "Autor", action = "Aktion", reference = "Referenz", changeID = "Change-ID"
}

public enum Format {
    /// Shortest exact decimal with a point: 80, 82.5.
    public static func plain(_ n: Double) -> String {
        n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
    }

    /// Accepts both `82.5` and `82,5`.
    public static func number(_ text: String?) -> Double? {
        guard let text else { return nil }
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let n = Double(t), n.isFinite else { return nil }
        return n
    }

    public static func integer(_ text: String?) -> Int? {
        number(text).flatMap { $0 == $0.rounded() && abs($0) < 1e9 ? Int($0) : nil }
    }
}

extension Column {
    /// Cell to the canonical text that is stored and compared.
    func canonical(_ cell: Cell) -> String? {
        guard !cell.isBlank else { return nil }
        switch (kind, cell) {
        case (.date, .number(let n)): return Day(sheetsSerial: n).iso
        case (.date, .string(let s)): return Day(s)?.iso ?? s.trimmingCharacters(in: .whitespacesAndNewlines)
        case (.number, .string(let s)): return Format.number(s).map(Format.plain) ?? s.trimmingCharacters(in: .whitespacesAndNewlines)
        case (_, .number(let n)): return Format.plain(n)
        case (_, .bool(let b)): return b ? "TRUE" : "FALSE"
        case (_, .string(let s)): return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case (_, .null): return nil
        }
    }

    func cell(_ text: String?) -> Cell {
        guard let text, !text.isEmpty else { return .string("") }
        if kind == .number, let n = Format.number(text) { return .number(n) }
        return .string(text)
    }
}

extension Dictionary where Key == String, Value == String {
    /// Trims, and drops the key when nothing is left, so "missing" has exactly one representation.
    mutating func set(_ column: String, _ value: String?) {
        let t = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self[column] = t.isEmpty ? nil : t
    }
}
