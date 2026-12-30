import Foundation
import Testing
@testable import FakeSheets
@testable import OpenTrainingCore

/// Ways logged sets could get lost.
@MainActor
struct LossTests {
    /// A synced workout with three sets: 80, 82.5, 85 kg.
    private func trained(url: URL? = nil) async throws -> (World, String) {
        let w = try await World(url: url).connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        for (i, kg) in [80, 82.5, 85].enumerated() { w.store.log(id, position: 1, number: i + 1, kg: kg, reps: 8) }
        _ = try await w.engine.sync()
        #expect(w.store.pendingCount == 0)
        return (w, id)
    }
    private func kilos(_ w: World, _ id: String) -> [Double?] { w.store.sets(in: id).map(\.kg) }

    @Test(arguments: ["kg", "Workout-ID", "Status"]) func renamedColumnDoesNotEmptyTheLog(name: String) async throws {
        let (w, id) = try await trained()
        w.sheets.edit("Sets") { cells in cells[0][cells[0].firstIndex(of: .string(name))!] = .string("Umbenannt") }
        _ = try await w.engine.sync()
        _ = try await w.engine.sync()
        #expect(kilos(w, id) == [80, 82.5, 85])
        #expect(w.sheets.rows("Sets").allSatisfy { $0[name] != nil })
        #expect(w.store.pendingCount == 0)
    }

    @Test func renamedExerciseColumnKeepsItsContent() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        w.sheets.edit("Exercises") { $0[0][1] = .string("Übung") }
        _ = try await w.engine.sync()
        #expect(w.store.exerciseName("bench") == "Bench")
        #expect(w.sheets.rows("Exercises").map { $0["Name"] } == ["Bench", "Bench-Machine", "Row"])
    }

    @Test func emptiedCellsInTheLogComeBack() async throws {
        let (w, id) = try await trained()
        w.sheets.edit("Sets") { cells in for c in 1..<cells[2].count { cells[2][c] = .string("") } }
        _ = try await w.engine.sync()
        #expect(kilos(w, id) == [80, 82.5, 85])
        #expect(w.sheets.rows("Sets").map { $0["kg"] } == ["80", "82.5", "85"])
    }

    /// The coach inserts a row between the app's read and its write, so a correction lands one row too high.
    @Test(arguments: [false, true]) func rowInsertedBetweenReadAndWriteIsRepaired(answerLost: Bool) async throws {
        let (w, id) = try await trained()
        w.store.log(id, position: 1, number: 2, kg: 90, reps: 7)
        let sheets = w.sheets
        sheets.onRequest = { path in
            guard path.hasSuffix("values:batchUpdate") else { return }
            sheets.onRequest = nil
            sheets.edit("Sets") { $0.insert([], at: 1) }
            if answerLost { sheets.failNext("values:batchUpdate", .lostAnswer) }
        }
        for _ in 0..<3 { _ = try? await w.engine.sync() }
        #expect(kilos(w, id) == [80, 90, 85])
        #expect(w.sheets.rows("Sets").map { $0["kg"] } == ["80", "90", "85"])
        #expect(w.sheets.rows("Sets").map { $0["Wdh."] } == ["8", "7", "8"])
        #expect(w.store.pendingCount == 0)
    }

    @Test func expiredSignInLosesNothing() async throws {
        let (w, id) = try await trained()
        w.sheets.isExpired = true
        w.store.log(id, position: 2, number: 1, kg: 50, reps: 10)
        await #expect(throws: SheetsError.signInNeeded) { try await w.engine.sync() }
        w.store.log(id, position: 2, number: 2, kg: 52.5, reps: 9)
        w.store.finish(id)
        #expect(w.sheets.rows("Sets").count == 3 && w.store.pendingCount > 0)
        w.sheets.isExpired = false
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets").map { $0["kg"] } == ["80", "82.5", "85", "50", "52.5"])
        #expect(w.store.pendingCount == 0)
    }

    /// A new Google project: the old sheet is let go untouched, the next one receives everything.
    @Test func newGoogleProjectCarriesEverythingOver() async throws {
        let (w, id) = try await trained()
        SyncEngine.releaseForeignSheet(w.store, client: "old")
        #expect(w.store.meta(SyncEngine.sheetKey) != nil && w.store.pendingCount == 0)
        let old = w.sheets.bookIDs[0], before = Table.allCases.map { w.sheets.rows($0.rawValue, book: old) }
        SyncEngine.releaseForeignSheet(w.store, client: "new")
        #expect(w.store.meta(SyncEngine.sheetKey) == nil)
        #expect(kilos(w, id) == [80, 82.5, 85])
        let new = try await w.engine.createSheet()
        _ = try await w.engine.sync()
        #expect(new != old && w.store.pendingCount == 0)
        #expect(Table.allCases.map { w.sheets.rows($0.rawValue, book: old) } == before)
        #expect(Set(w.sheets.rows("Sets", book: new).map { $0["kg"] }) == ["80", "82.5", "85"])
        #expect(w.sheets.rows("Plan", book: new).count == 4 && w.sheets.rows("Exercises", book: new).count == 3)
    }

    @Test func sortedSheetKeepsEverySetApart() async throws {
        let (w, id) = try await trained()
        w.sheets.edit("Sets") { $0 = [$0[0]] + $0.dropFirst().reversed() }
        w.store.log(id, position: 1, number: 1, kg: 77.5, reps: 8)
        _ = try await w.engine.sync()
        #expect(kilos(w, id) == [77.5, 82.5, 85])
        #expect(Set(w.sheets.rows("Sets").map { $0["kg"] }) == ["77.5", "82.5", "85"])
    }

    /// The app is killed at every possible request of a sync, then opened again from the same file.
    @Test func killedAtAnyPointOfASync() async throws {
        for step in 0..<12 {
            let url = FileManager.default.temporaryDirectory.appending(path: "loss-\(UUID().uuidString)/training.sqlite")
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            let (w, id) = try await trained(url: url)
            w.store.log(id, position: 1, number: 2, kg: 90, reps: 7)
            w.store.log(id, position: 2, number: 1, kg: 50, reps: 10)
            w.store.finish(id)
            let sheets = w.sheets, count = Counter()
            sheets.onRequest = { _ in if count.next() >= step { sheets.isOffline = true } }
            _ = try? await w.engine.sync()
            sheets.onRequest = nil
            sheets.isOffline = false
            let again = try World(sheets: sheets, url: url)
            #expect(again.store.sets(in: id).map(\.kg) == [80, 90, 85, 50])
            _ = try await again.engine.sync()
            #expect(sheets.rows("Sets").count == 4 && Set(sheets.rows("Sets").map { $0["kg"] }) == ["80", "90", "85", "50"], "step \(step)")
            #expect(sheets.rows("Workouts").map { $0["Status"] } == ["erledigt"])
            #expect(again.store.pendingCount == 0)
        }
    }
}

private final class Counter: @unchecked Sendable {
    private var value = -1
    func next() -> Int { value += 1; return value }
}
