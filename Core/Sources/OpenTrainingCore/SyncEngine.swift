import Foundation

/// Brings device and sheet together: read, merge, send what is missing, read again.
/// A change counts as sent only once it has been seen in the sheet, so a lost answer
/// or a repeated run can never create a second copy.
@MainActor
public final class SyncEngine {
    public struct Report: Sendable, Equatable {
        /// Things in the sheet the app could not use, in plain words.
        public var issues: [String]
        public var pending: Int
    }

    public static let sheetKey = "spreadsheetID"
    private static let formattedKey = "formattedSheet"
    private static let sentKey = "sentUpdates"

    let store: TrainingStore
    let client: SheetsClient
    private var current: Task<Report, Error>?

    public init(store: TrainingStore, client: SheetsClient) { self.store = store; self.client = client }

    /// Calls that arrive while a sync is running join it.
    public func sync() async throws -> Report {
        if let current { return try await current.value }
        let task = Task { try await run() }
        current = task
        defer { current = nil }
        return try await task.value
    }

    public static func sheetURL(_ id: String) -> URL { URL(string: "https://docs.google.com/spreadsheets/d/\(id)/edit")! }

    /// Reads the ID out of a pasted sheet link, or accepts the bare ID.
    public static func sheetID(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let id: Substring
        if let r = t.range(of: "/spreadsheets/d/") { id = t[r.upperBound...].prefix { $0 != "/" && $0 != "?" && $0 != "#" } } else { id = t[...] }
        let ok = id.count >= 20 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return ok ? String(id) : nil
    }

    /// Creates the private sheet and connects to it.
    public func createSheet() async throws -> String {
        let made = try await client.create(title: "OpenTraining", tabs:
            Table.allCases.map { ($0.rawValue, [$0.columns.map(\.name)]) } + [(CoachGuide.tab, CoachGuide.lines.map { [$0] })])
        connect(made.id)
        return made.id
    }

    public func connect(_ id: String) {
        guard store.meta(Self.sheetKey) != id else { return }
        guard store.forgetSheet() else { return }
        store.setMeta(Self.sentKey, nil)
        store.setMeta(Self.sheetKey, id)
    }

    /// The Google project a sheet was created with. The app may open a sheet only through that project.
    public static let clientKey = "sheetClient"

    /// Lets go of a sheet that belongs to another Google project. Everything stays on the phone and goes into the next sheet.
    public static func releaseForeignSheet(_ store: TrainingStore, client: String) {
        guard store.meta(sheetKey) != nil else { return }
        // Connected before the project was recorded: it can only be this one.
        guard let known = store.meta(clientKey) else { return store.setMeta(clientKey, client) }
        guard known != client, store.forgetSheet() else { return }
        for key in [sheetKey, sentKey, clientKey] { store.setMeta(key, nil) }
    }

    private func run() async throws -> Report {
        guard let id = store.meta(Self.sheetKey) else { throw SheetsError.schema("Noch keine Tabelle verbunden.") }
        var snapshot = try await prepare(id)
        merge(&snapshot)
        let outgoing = store.outgoing(snapshot)
        if !outgoing.isEmpty {
            try await push(id, outgoing, snapshot)
            snapshot = try await fetch(id)
            merge(&snapshot)
        }
        return Report(issues: snapshot.issues, pending: store.pendingCount)
    }

    private func merge(_ snapshot: inout SheetSnapshot) {
        // Kept on disk, so it also works when the app was closed right after writing.
        let sent = store.meta(Self.sentKey).flatMap { try? JSONDecoder().decode([SentUpdate].self, from: Data($0.utf8)) } ?? []
        snapshot.check(sent)
        if store.merge(&snapshot), !sent.isEmpty { store.setMeta(Self.sentKey, nil) }
    }

    private func fetch(_ id: String) async throws -> SheetSnapshot {
        let data = try await client.read(id, tabs: Table.allCases.map(\.rawValue))
        // Another sheet was connected meanwhile: this answer must not be taken for its content.
        guard store.meta(Self.sheetKey) == id else { throw CancellationError() }
        return try SheetSnapshot(Dictionary(uniqueKeysWithValues: zip(Table.allCases, data)))
    }

    /// Adds missing tabs and columns. Existing content is not moved or changed.
    private func prepare(_ id: String) async throws -> SheetSnapshot {
        var tabs = try await client.tabs(of: id)
        let missing = Table.allCases.map(\.rawValue).filter { name in !tabs.contains { $0.title == name } }
        if !missing.isEmpty {
            try await client.addTabs(id, missing)
            tabs = try await client.tabs(of: id)
        }
        var snapshot = try await fetch(id)
        var writes: [(range: String, rows: [[Cell]])] = []
        for table in Table.allCases {
            let tab = snapshot.tabs[table]!
            let new = table.columns.map(\.name).filter { tab.header[$0] == nil }
            guard !new.isEmpty else { continue }
            guard tab.width + new.count <= 26 else { throw SheetsError.schema("Das Blatt „\(table.rawValue)“ hat zu viele Spalten.") }
            let from = SheetSnapshot.column(tab.width), to = SheetSnapshot.column(tab.width + new.count - 1)
            writes.append(("\(table.rawValue)!\(from)1:\(to)1", [new.map { .string($0) }]))
        }
        if !writes.isEmpty {
            try await client.write(id, writes)
            snapshot = try await fetch(id)
        }
        if store.meta(Self.formattedKey) != id {
            var columns: [(tab: Int, column: Int)] = []
            for table in Table.allCases {
                guard let tabID = tabs.first(where: { $0.title == table.rawValue })?.id else { continue }
                for column in table.columns where column.kind != .number {
                    if let at = snapshot.tabs[table]?.header[column.name] { columns.append((tabID, at)) }
                }
            }
            try await client.formatAsText(id, columns)
            store.setMeta(Self.formattedKey, id)
        }
        return snapshot
    }

    private func push(_ id: String, _ out: Outgoing, _ snapshot: SheetSnapshot) async throws {
        var writes: [(range: String, rows: [[Cell]])] = []
        let sent = out.updates.flatMap { table, list in list.map { SentUpdate(table: table, number: $0.number, id: $0.id, columns: $0.columns) } }
        if !sent.isEmpty { store.setMeta(Self.sentKey, String(decoding: try JSONEncoder().encode(sent), as: UTF8.self)) }
        for table in Table.allCases {
            let tab = snapshot.tabs[table]!
            let last = SheetSnapshot.column(max(tab.width - 1, 0))
            for update in out.updates[table] ?? [] {
                writes.append(("\(table.rawValue)!A\(update.number):\(last)\(update.number)",
                               [line(table, tab, update.row, only: update.columns)]))
            }
            for number in out.redundant[table] ?? [] {
                writes.append(("\(table.rawValue)!A\(number):\(last)\(number)", [line(table, tab, [:], only: Set(table.columns.map(\.name)))]))
            }
        }
        if !writes.isEmpty { try await client.write(id, writes) }
        for table in Table.allCases {
            guard let rows = out.appends[table] else { continue }
            let tab = snapshot.tabs[table]!
            try await client.append(id, tab: table.rawValue, rows: rows.map { line(table, tab, $0, only: Set($0.keys)) })
        }
    }

    /// Builds one sheet row. Columns the app does not own are sent as null, which leaves them untouched.
    private func line(_ table: Table, _ tab: SheetSnapshot.Tab, _ row: Row, only: Set<String>) -> [Cell] {
        var cells = [Cell](repeating: .null, count: tab.width)
        for column in table.columns where only.contains(column.name) {
            if let at = tab.header[column.name] { cells[at] = column.cell(row[column.name]) }
        }
        return cells
    }
}

/// The rules the coach finds inside the sheet itself.
public enum CoachGuide {
    public static let tab = "Anleitung"
    public static let lines = [
        "OpenTraining: So arbeiten Coach und App mit dieser Tabelle",
        "1. Exercises: eine Zeile pro Übung oder Gerätevariante, mit eigener, fester ID. Andere Maschine = andere Zeile. Status: aktiv, Idee oder archiviert.",
        "2. Plan: Eine Plan-ID steht für genau eine Einheit (ein Workout an einem Datum), eine Zeile pro Übung. Workout-Namen sind frei. Mit Datum steht die Einheit in der App an diesem Tag, ohne Datum unter „Jederzeit“. Für feste Trainingstage: pro Tag eine neue Plan-ID mit allen Übungen, Version 1 und Datum.",
        "3. Plan ändern: Nie alte Zeilen überschreiben. Alle Zeilen der Einheit neu anhängen, gleiche Plan-ID, Version um 1 höher. Die höchste Version gilt.",
        "4. Status im Plan: aktiv (im Chat besprochen und freigegeben), Vorschlag (wird in der App angenommen oder abgelehnt) oder archiviert. Leer = aktiv.",
        "5. Datum als 2026-12-31. Wdh. im Plan ist Text, zum Beispiel 8-12 oder 30 s.",
        "6. Workouts und Sets sind das echte Trainingsprotokoll. Nur lesen. Nichts ergänzen, schätzen oder korrigieren.",
        "7. Leere Zellen heißen: nicht erfasst. Sie bedeuten nicht null.",
        "8. Sets: „Geplante Übungs-ID“ ist der Plan, „Ausgeführte Übungs-ID“ das, was wirklich gemacht wurde. Zeilen mit Status zurückgenommen zählen nicht. ausgelassen = bewusst übersprungen.",
        "9. Gewichte nur innerhalb derselben Ausgeführten Übungs-ID vergleichen. Workouts mit Status verworfen zählen nicht.",
        "10. Changes: Nach jeder Planänderung eine Zeile mit Zeit, Autor Coach, Aktion und Referenz (Plan-ID und Version).",
    ]
}
