import XCTest

/// The acceptance run from the product draft, against the local Sheets stand-in.
/// Start it with scripts/test-ui.sh, which also starts the stand-in.
/// Each scenario is a class of its own with its own stand-in, so they can run side by side.
@MainActor
class Scenario: XCTestCase {
    var port: Int { 8101 }
    var base: String { "http://localhost:\(port)" }
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        try await admin("reset")
    }

    // MARK: Helpers

    @discardableResult
    func admin(_ path: String, _ body: Any? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: "\(base)/__admin/\(path)")!)
        if let body { request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, path)
        return data
    }

    func rows(_ tab: String) async throws -> [[String: String]] {
        try JSONSerialization.jsonObject(with: await admin("rows?tab=\(tab)")) as! [[String: String]]
    }

    func waitForRows(_ tab: String, _ what: String, timeout: Double = 25, _ test: @escaping ([[String: String]]) -> Bool) async throws {
        let end = Date() + timeout
        while Date() < end {
            if test(try await rows(tab)) { return }
            try await Task.sleep(for: .milliseconds(300))
        }
        XCTFail("\(what): \(try await rows(tab))")
    }

    func day(_ offset: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: offset, to: Date())!)
    }

    func plan(_ id: String, _ version: Int, _ name: String, _ date: String, _ items: [(String, Int, String)], status: String = "") -> [[String: Any]] {
        items.enumerated().map { i, item in
            ["Plan-ID": id, "Version": version, "Workout": name, "Datum": date, "Übungs-ID": item.0, "Reihenfolge": i + 1, "Soll-Sätze": item.1, "Wdh.": item.2, "Status": status]
        }
    }

    func launch(reset: Bool = true) {
        app = XCUIApplication()
        app.launchEnvironment = ["OT_SHEETS_BASE": base, "OT_RESET": reset ? "1" : "0"]
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
    }

    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: 10), "missing \(id)", file: file, line: line)
        for _ in 0..<6 where !e.isHittable { app.swipeUp(velocity: .slow) }
        e.tap()
    }

    func type(_ id: String, _ text: String) {
        tap(id)
        el(id).typeText(text)
    }

    func logSet(_ position: Int, _ number: Int, kg: String?, reps: String?) {
        if let kg { type("kg-\(position)-\(number)", kg) }
        if let reps { type("reps-\(position)-\(number)", reps) }
        if app.keyboards.firstMatch.exists { app.toolbars.buttons["Fertig"].firstMatch.tap() }
        tap("check-\(position)-\(number)")
    }

    func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func pullDown(_ answer: String) {
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'refreshNote' AND label BEGINSWITH %@", answer)).firstMatch
        // An earlier answer has to be gone first.
        XCTAssertTrue(note.waitForNonExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(note.waitForExistence(timeout: 15), "no answer: \(answer)")
    }

    func syncNow() {
        tap("settings"); tap("syncNow")
        let ok = app.staticTexts["Alles übertragen"]
        XCTAssertTrue(ok.waitForExistence(timeout: 15))
        tap("closeSettings")
    }

    func connect() async throws {
        launch()
        tap("startReal"); tap("settings"); tap("createSheet")
        XCTAssertTrue(app.staticTexts["Alles übertragen"].waitForExistence(timeout: 15))
        tap("closeSettings")
        try await admin("coach?tab=Exercises", [
            ["ID": "bench", "Name": "Bankdrücken", "Gerät/Variante": "Langhantel", "Kategorie": "Brust"],
            ["ID": "bench-m", "Name": "Brustpresse", "Gerät/Variante": "Maschine", "Kategorie": "Brust"],
            ["ID": "row", "Name": "Rudern", "Gerät/Variante": "Kabelzug", "Kategorie": "Rücken"],
            ["ID": "squat", "Name": "Kniebeuge", "Gerät/Variante": "Langhantel", "Kategorie": "Beine"],
        ])
        let items = [("bench", 2, "8-10"), ("row", 1, "8-12"), ("squat", 1, "5")]
        try await admin("coach?tab=Plan", plan("p1", 1, "Oberkörper A", day(0), items) + plan("p2", 1, "Oberkörper A", day(3), items) + plan("p3", 1, "Ski-Vorbereitung", day(1), [("squat", 3, "45 s")]))
        syncNow()
    }

}

/// First gym session: offline sets, restart in between, sync on return, skip, swap for today, new link.
@MainActor
final class FirstSessionTests: Scenario {
    override var port: Int { 8101 }

    func testFirstSession() async throws {
        try await connect()
        XCTAssertTrue(app.buttons["Ski-Vorbereitung"].exists, "workout names come from the sheet")
        tap("startWorkout")
        try await admin("offline?on=1")
        logSet(1, 1, kg: "82,5", reps: "8")
        logSet(1, 2, kg: nil, reps: "7")
        app.terminate()
        launch(reset: false)
        XCTAssertTrue(app.staticTexts["2 von 4 Sätzen"].waitForExistence(timeout: 10), "sets survive a restart offline")
        // Open the second exercise's menu row: swap for today only.
        if !el("swap").waitForExistence(timeout: 3) { tap("exercise-2") }
        tap("swap")
        tap("pick-Brustpresse")
        XCTAssertTrue(app.staticTexts["statt Rudern"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["82,5"].exists)
        logSet(2, 1, kg: "40", reps: "12")
        snap("workout")
        tap("skip")
        XCTAssertTrue(app.staticTexts["Ausgelassen"].waitForExistence(timeout: 5))
        let offline = try? await rows("Sets")
        XCTAssertEqual(offline?.count, 0)
        // The network returns, and the first answer gets lost on the way.
        try await admin("lose?match=Sets")
        try await admin("offline?on=0")
        tap("finishWorkout"); type("workoutNote", "Schulter ok")
        try await Task.sleep(for: .seconds(1))
        tap("confirmFinish")
        XCTAssertTrue(el("doneToday").waitForExistence(timeout: 5))
        snap("done")
        app.terminate()
        launch(reset: false)
        try await waitForRows("Workouts", "finished workout arrives") { $0.count == 1 && $0[0]["Status"] == "erledigt" && $0[0]["Notiz"] == "Schulter ok" }
        try await waitForRows("Sets", "four rows, once each") { $0.count == 4 }
        syncNow(); syncNow()
        let sets = try await rows("Sets")
        XCTAssertEqual(sets.count, 4)
        XCTAssertEqual(Set(sets.map { $0["Set-ID"] }).count, 4)
        XCTAssertEqual(sets[0]["kg"], "82.5"); XCTAssertEqual(sets[1]["kg"], "82.5"); XCTAssertEqual(sets[1]["Wdh."], "7")
        XCTAssertEqual(sets[2]["Geplante Übungs-ID"], "row"); XCTAssertEqual(sets[2]["Ausgeführte Übungs-ID"], "bench-m")
        XCTAssertEqual(sets[3]["Status"], "ausgelassen"); XCTAssertNil(sets[3]["kg"]); XCTAssertNil(sets[3]["Wdh."])
        let planRows = try await rows("Plan")
        XCTAssertEqual(planRows.count, 7, "a swap for today does not touch the plan")
        // Store a new video link.
        app.tabBars.buttons["Übungen"].tap()
        tap("exercise-Rudern"); type("exerciseVideo", "youtube.com/watch?v=abc"); tap("saveExercise")
        try await waitForRows("Exercises", "link arrives") { $0.first { $0["ID"] == "row" }?["Video-URL"] == "youtube.com/watch?v=abc" }
    }
}

/// Second gym session: permanent swap, coach changes the plan, old logs stay.
@MainActor
final class SecondSessionTests: Scenario {
    override var port: Int { 8102 }

    func testSecondSession() async throws {
        try await connect()
        tap("startWorkout")
        logSet(1, 1, kg: "80", reps: "8")
        tap("swap")
        app.buttons["Dauerhaft im Plan"].tap()
        snap("swap")
        tap("pick-Brustpresse")
        XCTAssertTrue(app.staticTexts["statt Bankdrücken"].waitForExistence(timeout: 5))
        logSet(1, 2, kg: "35", reps: "10")
        tap("finishWorkout"); tap("confirmFinish")
        try await waitForRows("Plan", "later unit has the new exercise") { rows in
            rows.contains { $0["Plan-ID"] == "p2" && $0["Version"] == "2" && $0["Übungs-ID"] == "bench-m" }
        }
        var planRows = try await rows("Plan")
        XCTAssertFalse(planRows.contains { $0["Plan-ID"] == "p3" && $0["Version"] == "2" })
        XCTAssertEqual(planRows.filter { $0["Plan-ID"] == "p2" && $0["Version"] == "1" }.map { $0["Übungs-ID"] }, ["bench", "row", "squat"])
        try await waitForRows("Workouts", "finished workout arrives") { $0.first?["Status"] == "erledigt" }
        let sets = try await rows("Sets"), workouts = try await rows("Workouts")
        XCTAssertEqual(sets.map { $0["Ausgeführte Übungs-ID"] }, ["bench", "bench-m"])
        XCTAssertEqual(workouts[0]["Plan-Version"], "1")
        // The coach proposes a change and rewrites the unit that is already done.
        try await admin("coach?tab=Plan", plan("p3", 2, "Ski-Vorbereitung", day(1), [("squat", 4, "60 s")], status: "Vorschlag") + plan("p1", 9, "Anders", day(0), [("squat", 9, "9")]))
        syncNow()
        tap("proposals"); snap("proposal"); tap("acceptProposal")
        syncNow()
        planRows = try await rows("Plan")
        XCTAssertTrue(planRows.contains { $0["Plan-ID"] == "p3" && $0["Version"] == "3" && $0["Status"] == "aktiv" && $0["Wdh."] == "60 s" })
        let setsAfter = try await rows("Sets"), workoutsAfter = try await rows("Workouts")
        XCTAssertEqual(setsAfter, sets); XCTAssertEqual(workoutsAfter, workouts)
        app.tabBars.buttons["Fortschritt"].tap()
        XCTAssertTrue(app.staticTexts["80 kg × 8"].waitForExistence(timeout: 5) || app.staticTexts["35 kg × 10"].exists)
        snap("progress")
    }
}

/// A unit defined by hand; no split is built in.
@MainActor
final class OwnUnitTests: Scenario {
    override var port: Int { 8103 }

    func testOwnUnitWithoutSheet() async throws {
        launch()
        tap("startReal"); tap("newUnit"); type("unitName", "Ganzkörper"); tap("addToUnit")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("Klimmzug")
        tap("createExercise"); tap("saveUnit")
        XCTAssertTrue(app.staticTexts["Ganzkörper"].waitForExistence(timeout: 5))
        tap("startWorkout"); logSet(1, 1, kg: nil, reps: "9")
        XCTAssertTrue(app.staticTexts["1 von 3 Sätzen"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        // A correction still being typed is stored when the app is left and closed.
        type("reps-1-1", "1")
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        app.terminate()
        launch(reset: false)
        XCTAssertTrue(app.staticTexts["1 von 3 Sätzen"].waitForExistence(timeout: 10))
        let stored = el("reps-1-1").value as? String ?? ""
        XCTAssertTrue(["19", "91"].contains(stored), "correction kept, got \(stored)")
        // Typed but never ticked: finishing says so.
        type("reps-1-2", "7")
        tap("finishWorkout")
        XCTAssertTrue(el("unticked").waitForExistence(timeout: 5))
        snap("unticked")
        app.terminate()
        launch(reset: false)
        // The week shows the running workout on its day, and a tap leads back to it.
        app.tabBars.buttons["Woche"].tap()
        let running = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'running-'")).firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 5))
        running.tap()
        XCTAssertTrue(app.staticTexts["1 von 3 Sätzen"].waitForExistence(timeout: 5))
    }
}

/// A plan that arrives while a workout is running stays visible, and proposals can be answered.
@MainActor
final class PlanDuringWorkoutTests: Scenario {
    override var port: Int { 8106 }

    func testPlanArrivesDuringWorkout() async throws {
        launch()
        tap("startReal"); tap("settings"); tap("createSheet")
        XCTAssertTrue(app.staticTexts["Alles übertragen"].waitForExistence(timeout: 15))
        tap("closeSettings"); tap("freeWorkout")
        XCTAssertTrue(el("workoutTitle").waitForExistence(timeout: 5))
        XCTAssertFalse(el("restOfPlan").exists, "nothing planned yet")
        try await admin("coach?tab=Exercises", [["ID": "e1", "Name": "Rudern", "Status": "aktiv"], ["ID": "e2", "Name": "Balance", "Status": "Idee"]])
        try await admin("coach?tab=Plan", plan("a", 1, "Einheit A", "", [("e1", 3, "6-10")], status: "aktiv") + plan("b", 1, "Einheit B", "", [("e1", 2, "8-12")], status: "aktiv")
            + plan("c", 1, "Einheit C", "", [("e1", 2, "8-12, optional")], status: "Vorschlag") + plan("d", 1, "D / E", "", [("e2", 2, "30 s je Seite")], status: "Vorschlag"))
        app.tabBars.buttons["Woche"].tap()
        syncNow()
        // The week lists undated units and proposals without scrolling.
        XCTAssertTrue(el("proposals").waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "slot-none").count, 2)
        snap("week")
        // Something planned only in a later week: this week says so and leads there.
        try await admin("coach?tab=Plan", plan("later", 1, "Einheit F", day(14), [("e1", 3, "5")], status: "aktiv"))
        // Pulling down reads the sheet, on every tab and during a workout, and says how it went.
        pullDown("Aktualisiert")
        XCTAssertTrue(el("nextUnit").waitForExistence(timeout: 5))
        snap("next")
        tap("nextUnit")
        XCTAssertTrue(el("slot-\(day(14))").waitForExistence(timeout: 5))
        // An empty day claims nothing, and plus puts a unit on it.
        XCTAssertTrue(app.staticTexts["Nichts geplant"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Erholung"].exists)
        let free = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'free-'")).firstMatch
        let slot = free.identifier.replacingOccurrences(of: "free-", with: "slot-")
        for _ in 0..<4 where !free.isHittable { app.swipeUp(velocity: .slow) }
        free.tap()
        app.collectionViews.buttons["Einheit A"].firstMatch.tap()
        XCTAssertTrue(el(slot).waitForExistence(timeout: 5))
        app.tabBars.buttons["Heute"].tap()
        XCTAssertTrue(el("restOfPlan").waitForExistence(timeout: 5), "the running workout must not hide the plan")
        snap("running")
        pullDown("Aktualisiert")
        for tab in ["Übungen", "Fortschritt"] { app.tabBars.buttons[tab].tap(); pullDown("Aktualisiert") }
        try await admin("offline?on=1")
        pullDown("Offline")
        try await admin("offline?on=0")
        app.tabBars.buttons["Woche"].tap(); pullDown("Aktualisiert")
        app.tabBars.buttons["Heute"].tap()
        tap("restOfPlan")
        XCTAssertTrue(el("planned-Einheit A").waitForExistence(timeout: 5) && el("planned-Einheit B").exists)
        snap("plan")
        tap("proposals")
        XCTAssertTrue(app.staticTexts["Einheit C"].waitForExistence(timeout: 5))
        tap("acceptProposal"); tap("acceptProposal")
        XCTAssertTrue(el("planned-D / E").waitForExistence(timeout: 5) && el("planned-Einheit C").waitForExistence(timeout: 5))
        tap("closePlan")
        // The workout is still the same one. Without it, every unit can be started.
        XCTAssertTrue(el("workoutTitle").waitForExistence(timeout: 5))
        tap("workoutMenu"); app.buttons["Einheit verwerfen"].tap(); app.buttons["Verwerfen"].firstMatch.tap()
        for name in ["Einheit A", "Einheit B", "Einheit C", "D / E"] { XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5), name) }
        try await waitForRows("Plan", "accepted proposals are new versions, nothing is lost") { rows in
            rows.count == 8 && rows.filter { $0["Version"] == "2" && $0["Status"] == "aktiv" }.count == 2
        }
    }
}

/// Demo data is marked on every tab and never leaves the phone.
@MainActor
final class DemoTests: Scenario {
    override var port: Int { 8104 }

    func testDemoIsMarkedAndSeparate() async throws {
        launch()
        tap("startDemo")
        for tab in ["Heute", "Woche", "Übungen", "Fortschritt"] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(el("demoBadge").waitForExistence(timeout: 5), tab)
        }
        XCTAssertTrue(app.staticTexts["Muster-Verlauf, keine echten Daten"].exists)
        tap("settings"); tap("leaveDemo")
        app.tabBars.buttons["Übungen"].tap()
        XCTAssertFalse(app.staticTexts["Cable Row"].exists)
        XCTAssertFalse(el("demoBadge").exists)
    }
}

/// Google ends the sign-in while training. Logging goes on, and one new sign-in sends everything.
@MainActor
final class ExpiredSignInTests: Scenario {
    override var port: Int { 8105 }

    func testExpiredSignIn() async throws {
        try await connect()
        try await admin("expired?on=1")
        tap("startWorkout")
        logSet(1, 1, kg: "80", reps: "8")
        logSet(1, 2, kg: nil, reps: "7")
        tap("finishWorkout")
        try await Task.sleep(for: .seconds(1))
        tap("confirmFinish")
        XCTAssertTrue(el("signInAgain").waitForExistence(timeout: 10))
        snap("expired")
        let before = try await rows("Sets")
        XCTAssertEqual(before.count, 0)
        app.terminate()
        launch(reset: false)
        tap("signInAgain")
        try await admin("expired?on=0")
        tap("signIn")
        XCTAssertTrue(app.staticTexts["Alles übertragen"].waitForExistence(timeout: 15))
        tap("closeSettings")
        XCTAssertFalse(el("signInAgain").exists)
        let sets = try await rows("Sets")
        XCTAssertEqual(sets.map { $0["Wdh."] }, ["8", "7"])
        let workouts = try await rows("Workouts")
        XCTAssertEqual(workouts.first?["Status"], "erledigt")
    }
}
