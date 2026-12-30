import Foundation
import Testing
@testable import FakeSheets
@testable import OpenTrainingCore

@MainActor @Suite struct SyncTests {
    @Test func createsSheetWithSpecTabsAndHeaders() async throws {
        let w = try await World().connected()
        for table in Table.allCases {
            #expect(w.sheets.cells(table.rawValue).first == table.columns.map { .string($0.name) })
        }
        #expect(!w.sheets.cells(CoachGuide.tab).isEmpty)
    }

    @Test func offlineSetsArriveOnceAfterReconnect() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        w.sheets.isOffline = true
        let id = try #require(w.store.start(w.store.head("p1")))
        for n in 1...3 { w.store.log(id, position: 1, number: n, kg: 80, reps: 8) }
        await #expect(throws: SheetsError.offline) { try await w.engine.sync() }
        #expect(w.sheets.rows("Sets").isEmpty)
        #expect(w.store.pendingCount > 0)
        w.sheets.isOffline = false
        for _ in 1...4 { _ = try await w.engine.sync() }
        #expect(w.sheets.rows("Sets").count == 3)
        #expect(w.sheets.rows("Workouts").count == 1)
        #expect(w.store.pendingCount == 0)
    }

    @Test(arguments: ["Exercises", "Plan", "Workouts", "Sets", "Changes"]) func lostAnswerNeverDuplicates(tab: String) async throws {
        let w = try await World().connected()
        let ex = w.store.save(Exercise(id: "", name: "Dips"))
        let plan = w.store.createUnit(PlanContent(name: "Push", date: w.store.today, items: [PlanItem(exerciseID: ex, sets: 2, reps: "8")]))
        let id = try #require(w.store.start(w.store.head(plan)))
        w.store.log(id, position: 1, number: 1, kg: nil, reps: 8)
        w.sheets.failNext("\(tab)!A:Z:append", .lostAnswer)
        await #expect(throws: SheetsError.offline) { try await w.engine.sync() }
        _ = try await w.engine.sync()
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Exercises").count == 1)
        #expect(w.sheets.rows("Plan").count == 1)
        #expect(w.sheets.rows("Workouts").count == 1)
        #expect(w.sheets.rows("Sets").count == 1)
        #expect(Set(w.sheets.rows("Changes").map { $0["Change-ID"] }).count == w.sheets.rows("Changes").count)
        #expect(w.store.pendingCount == 0)
        #expect(w.store.plans[plan]?.count == 1)
    }

    @Test func lateDuplicateRowsAreRemoved() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        _ = try await w.engine.sync()
        // A delayed request is applied a second time by the server.
        w.sheets.edit("Sets") { $0.append($0[1]) }
        w.sheets.edit("Plan") { $0.append($0[1]) }
        #expect(w.sheets.rows("Sets").count == 2)
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets").count == 1)
        #expect(w.store.head("p1")?.items.count == 2)
        #expect(w.store.sets(in: id).count == 1)
    }

    @Test func missingValuesStayEmpty() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        let set = try #require(w.store.log(id, position: 1, number: 1, kg: nil, reps: 12))
        _ = try await w.engine.sync()
        var row = try #require(w.sheets.rows("Sets").first)
        #expect(row["kg"] == nil && row["RIR"] == nil && row["Wdh."] == "12")
        w.store.log(id, position: 1, number: 1, kg: 20, reps: nil)
        _ = try await w.engine.sync()
        row = try #require(w.sheets.rows("Sets").first)
        #expect(row["kg"] == "20" && row["Wdh."] == nil)
        #expect(w.store.sets(in: id).first?.reps == nil)
        #expect(w.store.sets(in: id).first?.id == set)
        #expect(w.store.sessions(of: "row").isEmpty)
    }

    @Test func anySplitIsReadFromTheSheet() async throws {
        let w = try await World().connected()
        w.coachPlan("a", 1, "Ganzkörper Zürich", "2026-12-31", [("x", 3, "5")])
        w.coachPlan("b", 1, "Ski-Vorbereitung", nil, [("wall-sit", 3, "45 s")])
        _ = try await w.engine.sync()
        #expect(w.store.definitions.map(\.name) == ["Ganzkörper Zürich", "Ski-Vorbereitung"])
        #expect(w.store.head("b")?.items.first?.reps == "45 s")
    }

    @Test func readsDatesAndDecimalsTheWayPeopleTypeThem() async throws {
        let w = try await World().connected()
        w.coach(.plan, [["Plan-ID": .string("a"), "Datum": .number(46386), "Workout": .string("A"), "Übungs-ID": .string("x"), "Soll-Sätze": .string("3")],
                        ["Plan-ID": .string("b"), "Datum": .string("31.12.2026"), "Workout": .string("B"), "Übungs-ID": .string("x")]])
        w.coach(.workouts, [["Workout-ID": .string("w"), "Datum": .string("2026-12-01"), "Status": .string("erledigt")]])
        w.coach(.sets, [["Set-ID": .string("s"), "Workout-ID": .string("w"), "Ausgeführte Übungs-ID": .string("x"), "kg": .string("82,5"), "Wdh.": .number(8)]])
        _ = try await w.engine.sync()
        #expect(w.store.head("a")?.date == Day("2026-12-30"))
        #expect(w.store.head("a")?.items.first?.sets == 3)
        #expect(w.store.head("b")?.date == Day("2026-12-31"))
        #expect(w.store.sessions(of: "x").first?.topKg == 82.5)
        #expect(w.store.sets(in: "w").first?.fromApp == false)
    }

    @Test func coachChangesPlanButOldLogsStay() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        w.store.finish(id)
        _ = try await w.engine.sync()
        let before = w.sheets.rows("Workouts"), sets = w.sheets.rows("Sets")
        // A careful coach adds a version; a careless one overwrites the old rows. Neither may touch the log.
        w.coachPlan("p1", 2, "Umbenannt", "2026-12-30", [("row", 5, "5")])
        w.sheets.edit("Plan") { cells in for i in 1...2 { cells[i][3] = .string("bench-machine") } }
        _ = try await w.engine.sync()
        #expect(w.store.head("p1")?.name == "Umbenannt")
        #expect(w.sheets.rows("Workouts") == before && w.sheets.rows("Sets") == sets)
        #expect(w.store.workouts[id]?.name == "Upper")
        #expect(w.store.workouts[id]?.planVersion == 1)
        #expect(w.store.items(of: id).map(\.exerciseID) == ["bench", "row"])
    }

    @Test func sameVersionFromBothSidesKeepsBothChanges() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        w.store.move("p2", to: Day("2027-01-03"))
        let id = try #require(w.store.start(w.store.head("p2")))
        #expect(w.store.workouts[id]?.planVersion == 2)
        w.coachPlan("p2", 2, "Upper", "2027-01-02", [("bench-machine", 4, "10")])
        _ = try await w.engine.sync()
        let head = try #require(w.store.head("p2"))
        #expect(head.date == Day("2027-01-03"))
        #expect(head.items.map(\.exerciseID) == ["bench-machine"])
        // The workout still points at the version it was done with.
        let version = try #require(w.store.workouts[id]?.planVersion)
        #expect(w.store.plans["p2"]?.first { $0.version == version }?.content.items.map(\.exerciseID) == ["bench", "row"])
        _ = try await w.engine.sync()
        #expect(w.store.pendingCount == 0)
        let keys = w.sheets.rows("Plan").map { "\($0["Plan-ID"]!)/\($0["Version"]!)/\($0["Reihenfolge"]!)" }
        #expect(Set(keys).count == keys.count)
    }

    @Test func proposalsWaitForAnAnswer() async throws {
        let w = try await World().connected()
        w.standard()
        w.coachPlan("p2", 2, "Upper", "2027-01-02", [("bench-machine", 3, "8")], status: "Vorschlag")
        w.coachPlan("p3", 1, "Neu", "2027-01-04", [("row", 3, "8")], status: "Vorschlag")
        _ = try await w.engine.sync()
        #expect(w.store.head("p2")?.items.first?.exerciseID == "bench")
        #expect(w.store.proposals.map(\.planID) == ["p2", "p3"])
        #expect(!w.store.units.contains { $0.planID == "p3" })
        w.store.move("p2", to: Day("2027-01-05"))
        #expect(w.store.proposals.first { $0.planID == "p2" }?.date == Day("2027-01-05"))
        w.store.answerProposal("p2", accept: true)
        w.store.answerProposal("p3", accept: false)
        _ = try await w.engine.sync()
        #expect(w.store.head("p2")?.items.first?.exerciseID == "bench-machine")
        #expect(w.store.proposals.isEmpty)
        #expect(!w.store.units.contains { $0.planID == "p3" })
        #expect(w.store.pendingCount == 0)
    }

    @Test func proposalArrivingDuringOfflineEditStaysOpen() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        w.store.move("p2", to: Day("2027-01-05"))
        w.coachPlan("p2", 2, "Upper", "2027-01-02", [("bench-machine", 3, "8")], status: "Vorschlag")
        _ = try await w.engine.sync()
        #expect(w.store.head("p2")?.date == Day("2027-01-05"))
        let proposal = try #require(w.store.proposals.first)
        #expect(proposal.items.first?.exerciseID == "bench-machine" && proposal.date == Day("2027-01-05"))
        w.store.answerProposal("p2", accept: false)
        _ = try await w.engine.sync()
        _ = try await w.engine.sync()
        #expect(w.store.proposals.isEmpty)
    }

    /// The coach replaces the plan while an own, empty unit is being trained: undated units, proposals, and the running unit archived.
    @Test func coachArchivesTheUnitThatIsRunning() async throws {
        let w = try await World().connected()
        w.store.createUnit(PlanContent(name: "Test", date: w.store.today, items: []))
        let rowing = w.store.save(Exercise(id: "", name: "Rowing"))
        let running = try #require(w.store.start(w.store.units.first))
        w.store.addItem(rowing, to: running)
        w.store.log(running, position: 1, number: 1, kg: 40, reps: 8)
        _ = try await w.engine.sync()
        let plan = try #require(w.store.workouts[running]?.planID)
        w.standard()
        w.coachPlan("a", 1, "A", nil, [("bench", 3, "6-10"), ("row", 2, "12-15")], status: "aktiv")
        w.coachPlan("b", 1, "B", nil, [("row", 3, "6-10")], status: "aktiv")
        w.coachPlan("c", 1, "C", nil, [("bench", 2, "8-12, mit Text")], status: "Vorschlag")
        w.coachPlan("d", 1, "D / E", nil, [("row", 2, "30 s je Seite")], status: "Vorschlag")
        w.coach(.plan, [["Plan-ID": .string(plan), "Datum": .string("2026-12-30"), "Workout": .string("Test"), "Version": .number(2), "Status": .string("archiviert")]])
        let report = try await w.engine.sync()
        #expect(report == .init(issues: [], pending: 0))
        // The running workout goes on and ends normally.
        #expect(w.store.running?.id == running && w.store.items(of: running).count == 1)
        w.store.log(running, position: 1, number: 2, kg: 45, reps: 6)
        w.store.finish(running)
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets").map { $0["kg"] } == ["40", "45"])
        #expect(w.sheets.rows("Workouts").map { $0["Status"] } == ["erledigt"])
        #expect(w.sheets.rows("Workouts").map { $0["Plan-Version"] } == ["1"])
        #expect(w.store.history.map(\.id) == [running] && w.store.pendingCount == 0)
        // Its unit is gone from the plan; proposals wait and are not offered as workouts.
        #expect(!w.store.units.contains { $0.planID == plan })
        #expect(w.store.proposals.map(\.name) == ["C", "D / E"])
        #expect(Set(w.store.definitions.map(\.name)) == ["A", "B", "Upper"])
        // An undated unit can be trained again and again.
        for _ in 0..<2 {
            let unit = try #require(w.store.definitions.first { $0.name == "A" })
            let id = try #require(w.store.start(unit))
            #expect(w.store.items(of: id).map(\.target) == ["3 × 6–10", "2 × 12–15"])
            w.store.log(id, position: 1, number: 1, kg: 60, reps: 8)
            w.store.finish(id)
            w.clock.day = w.clock.day + 3
        }
        #expect(w.store.history.count == 3)
    }

    /// Undated units as templates plus dated units of the same name: each workout is offered once.
    @Test func datedUnitsBesideTheirUndatedTemplate() async throws {
        let w = try await World().connected()
        w.coach(.exercises, [["ID": .string("row"), "Name": .string("Rowing")]])
        w.coachPlan("a", 1, "A", nil, [("row", 3, "6-10")], status: "aktiv")
        w.coachPlan("b", 1, "B", nil, [("row", 2, "8-12")], status: "aktiv")
        let today = w.store.today
        for (i, offset) in [0, 3].enumerated() { w.coachPlan("a\(i)", 1, "A", (today + offset).iso, [("row", 3, "6-10")], status: "aktiv") }
        _ = try await w.engine.sync()
        #expect(w.store.definitions.map(\.name) == ["A", "B"])
        #expect(w.store.definitions.first?.planID == "a0")
        #expect(w.store.anytimeUnits.map(\.planID) == ["b"])
        // Once both dates are used up, the template is offered again.
        for id in ["a0", "a1"] {
            let running = try #require(w.store.start(w.store.head(id)))
            w.store.log(running, position: 1, number: 1, kg: 40, reps: 8)
            w.store.finish(running)
        }
        #expect(w.store.anytimeUnits.map(\.planID) == ["a", "b"])
    }

    @Test func exerciseEditsMergeByField() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        var e = try #require(w.store.exercises["bench"])
        e.video = "https://example.com/v"
        w.store.save(e)
        w.sheets.edit("Exercises") { $0[1][6] = .string("Schultern tief") }
        _ = try await w.engine.sync()
        #expect(w.store.exercises["bench"]?.note == "Schultern tief")
        #expect(w.sheets.rows("Exercises")[0]["Video-URL"] == "https://example.com/v")
        #expect(w.sheets.rows("Exercises")[0]["Notiz"] == "Schultern tief")
    }

    @Test func foreignColumnsAndColumnOrderAreRespected() async throws {
        let sheets = FakeSheets()
        let id = "book-aaaaaaaaaaaaaaaaaaaa"
        sheets.addBook(id, tabs: ["Exercises": [[.string("Name"), .string("Meins"), .string("ID")], [.string("Bench"), .string("privat"), .string("bench")]]])
        let w = try World(sheets: sheets)
        w.engine.connect(id)
        _ = try await w.engine.sync()
        var e = try #require(w.store.exercises["bench"])
        e.name = "Bankdrücken"
        w.store.save(e)
        _ = try await w.engine.sync()
        #expect(sheets.rows("Exercises")[0]["Meins"] == "privat")
        #expect(sheets.rows("Exercises")[0]["Name"] == "Bankdrücken")
        #expect(sheets.cells("Sets").first?.count == Table.sets.columns.count)
    }

    @Test func brokenHeaderStopsWithoutWriting() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        w.store.start(w.store.head("p1"))
        w.sheets.edit("Sets") { $0[0][0] = .string("kaputt"); $0.append([.string("x")]) }
        let before = w.sheets.cells("Workouts")
        await #expect(throws: SheetsError.self) { try await w.engine.sync() }
        #expect(w.sheets.cells("Workouts") == before)
        #expect(w.store.pendingCount > 0)
    }

    @Test func badPlanRowsAreReportedNotGuessed() async throws {
        let w = try await World().connected()
        w.coach(.plan, [["Plan-ID": .string("woche"), "Datum": .string("2026-12-30"), "Workout": .string("A"), "Übungs-ID": .string("x")],
                        ["Plan-ID": .string("woche"), "Datum": .string("2026-12-31"), "Workout": .string("B"), "Übungs-ID": .string("x")],
                        ["Workout": .string("ohne ID")]])
        let report = try await w.engine.sync()
        #expect(report.issues.count == 2)
        #expect(w.store.units.isEmpty)
    }

    @Test func deletedLogRowsComeBackDeletedPlanRowsDoNot() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        _ = try await w.engine.sync()
        w.sheets.edit("Sets") { $0.removeLast() }
        w.sheets.edit("Plan") { $0.removeAll { $0.first == .string("p2") } }
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets").count == 1)
        #expect(w.store.head("p2") == nil)
    }

    @Test func newPhoneRestoresEverythingFromTheSheet() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        w.store.swap(id, position: 2, to: "bench-machine")
        w.store.log(id, position: 2, number: 1, kg: 30, reps: 12)
        w.store.finish(id)
        _ = try await w.engine.sync()
        let rows = Table.allCases.map { w.sheets.rows($0.rawValue) }
        let other = try World(sheets: w.sheets)
        other.engine.connect(w.sheets.bookIDs[0])
        _ = try await other.engine.sync()
        #expect(other.store.pendingCount == 0)
        #expect(Table.allCases.map { w.sheets.rows($0.rawValue) } == rows)
        let items = other.store.items(of: id)
        #expect(items.map(\.plannedExerciseID) == ["bench", "row"] && items.map(\.exerciseID) == ["bench", "bench-machine"])
        #expect(items[0].target == "3 × 8–10")
        #expect(other.store.loggedSets(id, item: items[1]).first?.kg == 30)
    }

    @Test func editsMadeDuringASyncAreNotLost() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        async let running = w.engine.sync()
        await Task.yield()
        w.store.log(id, position: 1, number: 1, kg: 85, reps: 7)
        w.store.log(id, position: 1, number: 2, kg: 85, reps: 6)
        _ = try await running
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets").map { $0["kg"] } == ["85", "85"])
        #expect(w.store.pendingCount == 0)
    }

    @Test func correctionByHandInTheSheetReachesTheApp() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 800, reps: 8)
        _ = try await w.engine.sync()
        w.sheets.edit("Sets") { $0[1][5] = .number(80) }
        _ = try await w.engine.sync()
        #expect(w.store.sets(in: id).first?.kg == 80)
    }

    @Test func retriesReadsButNeverRepeatsAFailedWrite() async throws {
        let w = try await World().connected()
        w.store.save(Exercise(id: "", name: "Dips"))
        w.sheets.failNext("values:batchGet", .status(503))
        w.sheets.failNext("Exercises!A:Z:append", .status(500))
        await #expect(throws: SheetsError.server(500)) { try await w.engine.sync() }
        #expect(w.sheets.log.count { $0.contains("Exercises!A:Z:append") } == 1)
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Exercises").count == 1)
    }

    @Test func switchingSheetsDuringASyncLosesNothing() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        w.sheets.addBook("zz-new-book-aaaaaaaaaaaa")
        async let old = w.engine.sync()
        await Task.yield()
        w.engine.connect("zz-new-book-aaaaaaaaaaaa")
        _ = try? await old
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets", book: "zz-new-book-aaaaaaaaaaaa").count == 1)
        #expect(w.sheets.rows("Exercises", book: "zz-new-book-aaaaaaaaaaaa").count == 3)
        #expect(w.store.pendingCount == 0)
    }

    @Test func connectingAnotherSheetSendsEverythingThere() async throws {
        let w = try await World().connected()
        w.standard()
        _ = try await w.engine.sync()
        let id = try #require(w.store.start(w.store.head("p1")))
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        w.sheets.addBook("zz-new-book-aaaaaaaaaaaa")
        w.engine.connect("zz-new-book-aaaaaaaaaaaa")
        _ = try await w.engine.sync()
        #expect(w.sheets.rows("Sets", book: "zz-new-book-aaaaaaaaaaaa").count == 1)
        #expect(w.sheets.rows("Plan", book: "zz-new-book-aaaaaaaaaaaa").count == 4)
        #expect(w.store.pendingCount == 0)
    }
}
