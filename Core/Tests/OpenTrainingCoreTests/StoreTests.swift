import Foundation
import Testing
@testable import OpenTrainingCore

@MainActor @Suite struct StoreTests {
    func filled() throws -> (World, String) {
        let w = try World()
        for id in ["bench", "bench-machine", "row"] { w.store.save(Exercise(id: id, name: id)) }
        for (name, date) in [("Upper", "2026-12-23"), ("Upper", "2026-12-30"), ("Upper", "2027-01-02"), ("Lower", "2027-01-03")] {
            w.store.createUnit(PlanContent(name: name, date: Day(date), items: [PlanItem(exerciseID: "bench", sets: 3, reps: "8-10"), PlanItem(exerciseID: "row", sets: 2)]))
        }
        let today = try #require(w.store.units.first { $0.date == w.store.today })
        return (w, try #require(w.store.start(today)))
    }

    @Test func survivesRestart() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ot-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        var id = ""
        do {
            let store = try TrainingStore(url: url)
            let plan = store.createUnit(PlanContent(name: "A", items: [PlanItem(exerciseID: "x", sets: 3)]))
            id = store.start(store.head(plan))!
            store.log(id, position: 1, number: 1, kg: 82.5, reps: 8)
            store.addSetSlot(id, position: 1)
        }
        let store = try TrainingStore(url: url)
        #expect(store.running?.id == id)
        #expect(store.sets(in: id).first?.kg == 82.5)
        #expect(store.slotCount(id, position: 1) == 4)
    }

    @Test func swapIsTodayOnlyByDefault() throws {
        let (w, id) = try filled()
        let plans = w.store.plans
        w.store.swap(id, position: 1, to: "bench-machine")
        #expect(w.store.plans == plans)
        #expect(w.store.items(of: id)[0].exerciseID == "bench-machine")
        w.store.log(id, position: 1, number: 1, kg: 40, reps: 10)
        let set = try #require(w.store.sets(in: id).first)
        #expect(set.plannedExerciseID == "bench" && set.exerciseID == "bench-machine")
        #expect(w.store.exercises["bench"]?.alternatives == ["bench-machine"])
    }

    @Test func permanentSwapChangesOnlyLaterUnitsOfThatWorkout() throws {
        let (w, id) = try filled()
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        #expect(w.store.permanentSwapTargets(id, position: 1).map(\.date) == [Day("2027-01-02")])
        w.store.swap(id, position: 1, to: "bench-machine", permanent: true)
        let first = { (date: String) in w.store.units.first { $0.date == Day(date) }!.items[0].exerciseID }
        #expect(first("2026-12-23") == "bench")
        #expect(first("2027-01-02") == "bench-machine")
        #expect(first("2027-01-03") == "bench")
        let workout = try #require(w.store.workouts[id])
        #expect(workout.planVersion == 1 && workout.snapshot[0].exerciseID == "bench")
        #expect(w.store.sets(in: id)[0].exerciseID == "bench")
    }

    @Test func weightsNeverCrossVariants() throws {
        let (w, id) = try filled()
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        w.store.finish(id)
        w.clock.day = Day("2027-01-02")!
        let next = try #require(w.store.start(w.store.units.first { $0.date == w.clock.day }))
        #expect(w.store.lastSession(of: "bench", before: next)?.topKg == 80)
        w.store.swap(next, position: 1, to: "bench-machine")
        #expect(w.store.lastSession(of: "bench-machine", before: next) == nil)
        #expect(w.store.sessions(of: "bench-machine").isEmpty)
    }

    @Test func untickAndRetickKeepOneRow() throws {
        let (w, id) = try filled()
        let set = try #require(w.store.log(id, position: 1, number: 1, kg: 80, reps: 8))
        w.store.withdraw(set)
        #expect(w.store.loggedSets(id, item: w.store.items(of: id)[0]).isEmpty)
        #expect(w.store.log(id, position: 1, number: 1, kg: 82.5, reps: 8) == set)
        #expect(w.store.sets(in: id).count == 1)
    }

    @Test func correctionKeepsTheExerciseThatWasDone() throws {
        let (w, id) = try filled()
        w.store.log(id, position: 1, number: 1, kg: 80, reps: 8)
        w.store.swap(id, position: 1, to: "bench-machine")
        w.store.log(id, position: 1, number: 1, kg: 81, reps: 8)
        w.store.log(id, position: 1, number: 2, kg: 40, reps: 10)
        #expect(w.store.sets(in: id).map(\.exerciseID) == ["bench", "bench-machine"])
        #expect(w.store.changes.values.contains { $0.action.hasPrefix("Satz korrigiert") })
    }

    @Test func skippingLeavesNoInventedValues() throws {
        let (w, id) = try filled()
        w.store.setSkipped(true, id, position: 2)
        let item = w.store.items(of: id)[1]
        #expect(w.store.isSkipped(id, item: item))
        let row = try #require(w.store.sets(in: id).first)
        #expect(row.kg == nil && row.reps == nil && row.number == nil)
        w.store.log(id, position: 2, number: 1, kg: 50, reps: 10)
        #expect(!w.store.isSkipped(id, item: item))
        #expect(w.store.loggedSets(id, item: item).count == 1)
    }

    @Test func weekSlots() throws {
        let (w, _) = try filled()
        let upper = try #require(w.store.definitions.first { $0.name == "Upper" })
        w.store.schedule(upper, on: Day("2027-01-01")!)
        #expect(w.store.units.contains { $0.date == Day("2027-01-01") && $0.name == "Upper" })
        let lower = try #require(w.store.units.first { $0.name == "Lower" })
        w.store.clearSlot(lower.planID)
        #expect(w.store.head(lower.planID)?.date == nil && w.store.definitions.contains { $0.name == "Lower" })
        #expect(w.store.copyWeek(from: Day("2026-12-28")!, to: Day("2027-01-04")!) == 3)
        #expect(w.store.copyWeek(from: Day("2026-12-28")!, to: Day("2027-01-04")!) == 0)
    }

    @Test func emptyWeeksAreGapsNotZeros() throws {
        let (w, id) = try filled()
        w.store.finish(id)
        #expect(w.store.weeklyFrequency(last: 8).count == 1)
        w.clock.day = Day("2027-01-12")!
        #expect(w.store.weeklyFrequency(last: 8).map(\.count) == [1, nil, nil])
        #expect(w.store.sessions(of: "row").isEmpty)
    }

    @Test func days() {
        #expect(Day("2026-12-30")!.weekday == 2)
        #expect(Day("2026-12-30")!.monday.iso == "2026-12-28")
        #expect((Day("2026-12-31")! + 1).iso == "2027-01-01")
        #expect(Day("2026-02-30") == nil && Day("8-10") == nil)
    }
}

@Suite struct OAuthTests {
    let oauth = GoogleOAuth(clientID: "123-abc.apps.googleusercontent.com") { request in
        let form = String(decoding: request.httpBody!, as: UTF8.self)
        #expect(!form.contains("client_secret"))
        let code = form.contains("refresh_token=gone") ? 400 : 200
        return (Data(#"{"access_token":"a","expires_in":3600\#(form.contains("authorization_code") ? #","refresh_token":"r""# : "")}"#.utf8),
                HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }!

    @Test func pkceMatchesTheRFCExample() {
        #expect(GoogleOAuth.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func readsTheEndOfTheInstallation() {
        let xml = "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>ExpirationDate</key><date>2027-01-06T11:43:19Z</date></dict></plist>"
        #expect(Installation.end(profile: Data([0x30, 0x80, 0xff]) + Data(xml.utf8) + Data([0, 1])) == ISO8601DateFormatter().date(from: "2027-01-06T11:43:19Z"))
        #expect(Installation.end(profile: Data("x".utf8)) == nil)
    }

    @Test func asksForOneFileScopeOnly() {
        let items = URLComponents(url: oauth.begin().url, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(items.first { $0.name == "scope" }?.value == "https://www.googleapis.com/auth/drive.file")
        #expect(items.first { $0.name == "redirect_uri" }?.value == "com.googleusercontent.apps.123-abc:/oauth2redirect")
        #expect(GoogleOAuth(clientID: "") == nil)
    }

    @Test func rejectsForeignStateAndKeepsRefreshToken() async throws {
        let attempt = oauth.begin()
        await #expect(throws: SheetsError.signInNeeded) { try await oauth.finish(attempt, callback: URL(string: "x:/oauth2redirect?code=1&state=evil")!) }
        let tokens = try await oauth.finish(attempt, callback: URL(string: "x:/oauth2redirect?code=1&state=\(attempt.state)")!)
        #expect(tokens.refreshToken == "r")
        #expect(try await oauth.refresh(tokens).refreshToken == "r")
        await #expect(throws: SheetsError.signInNeeded) { try await oauth.refresh(.init(accessToken: "", refreshToken: "gone", expires: .now)) }
    }
}
