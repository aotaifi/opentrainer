import Foundation
import Testing
@testable import FakeSheets
@testable import OpenTrainingCore

final class Clock: @unchecked Sendable {
    var day: Day
    init(_ day: String) { self.day = Day(day)! }
}

/// One phone, one sheet.
@MainActor
struct World {
    let sheets: FakeSheets
    let clock: Clock
    let store: TrainingStore
    let engine: SyncEngine

    init(sheets: FakeSheets = FakeSheets(), day: String = "2026-12-30", url: URL? = nil) throws {
        let clock = Clock(day)
        self.sheets = sheets
        self.clock = clock
        store = try TrainingStore(url: url) { clock.day.date }
        engine = SyncEngine(store: store, client: SheetsClient(transport: sheets.transport, token: { _ in "t" }, pause: { _ in }))
    }

    func connected() async throws -> World {
        _ = try await engine.createSheet()
        _ = try await engine.sync()
        return self
    }

    /// Types rows into the sheet the way the coach would, by column name.
    func coach(_ table: Table, _ rows: [[String: Cell]]) {
        sheets.edit(table.rawValue) { cells in
            let header = cells[0]
            for row in rows { cells.append(header.map { h in if case .string(let n) = h { row[n] ?? .null } else { .null } }) }
        }
    }

    func coachPlan(_ id: String, _ version: Int, _ name: String, _ date: String?, _ items: [(String, Int, String)], status: String? = nil) {
        coach(.plan, items.enumerated().map { i, item in
            var row: [String: Cell] = ["Plan-ID": .string(id), "Version": .number(Double(version)), "Workout": .string(name), "Übungs-ID": .string(item.0),
                                       "Reihenfolge": .number(Double(i + 1)), "Soll-Sätze": .number(Double(item.1)), "Wdh.": .string(item.2)]
            if let date { row["Datum"] = .string(date) }
            if let status { row["Status"] = .string(status) }
            return row
        })
    }

    func standard() {
        coach(.exercises, ["bench", "bench-machine", "row"].map { ["ID": .string($0), "Name": .string($0.capitalized)] })
        coachPlan("p1", 1, "Upper", "2026-12-30", [("bench", 3, "8-10"), ("row", 3, "8-12")])
        coachPlan("p2", 1, "Upper", "2027-01-02", [("bench", 3, "8-10"), ("row", 3, "8-12")])
    }
}
