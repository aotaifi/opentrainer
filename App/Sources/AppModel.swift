import Network
import OpenTrainingCore
import SwiftUI
import UIKit
import UserNotifications

/// Text typed into a set that has not been ticked yet.
struct SetDraft: Codable, Equatable {
    var kg: String?, reps: String?, rir: String?
    var isEmpty: Bool { kg == nil && reps == nil && rir == nil }

    /// The typed numbers, or nil if one of them cannot be right.
    static func values(_ kg: String, _ reps: String, _ rir: String) -> (kg: Double?, reps: Int?, rir: Double?)? {
        func bad(_ text: String, _ value: Double?, _ limit: Double) -> Bool { !text.isEmpty && !(value.map { (0...limit).contains($0) } ?? false) }
        let k = Format.number(kg), r = Format.integer(reps), i = Format.number(rir)
        return bad(kg, k, 999) || bad(reps, r.map(Double.init), 999) || bad(rir, i, 10) ? nil : (k, r, i)
    }
}

@Observable
final class AppModel {
    enum Mode: String { case demo, real }
    enum SyncState: Equatable { case idle, syncing, offline, failed(String), signInNeeded }

    private(set) var mode: Mode?
    private(set) var store: TrainingStore
    private(set) var syncState = SyncState.idle
    struct RefreshNote: Equatable { let id = UUID(); let text: String; let ok: Bool }
    private(set) var refreshNote: RefreshNote?
    private(set) var syncIssues: [String] = []
    private(set) var lastSync: Date?
    private(set) var isSignedIn = false
    /// Google no longer accepts the sign-in. Logging goes on, and everything waits on the phone. Stays set until a sync works.
    private(set) var signInExpired = false
    /// A connected sheet that cannot be reached until the person signs in again.
    var needsSignIn: Bool { isConnected && canUseGoogle && (signInExpired || !isSignedIn) }
    private(set) var sheetID: String?
    var tab = AppTab.today
    let timer = RestTimer()

    var drafts: [String: SetDraft] { didSet { defaults.set(try? JSONEncoder().encode(drafts), forKey: "drafts") } }
    var coachLink: String { didSet { defaults.set(coachLink, forKey: "coachLink") } }
    var showsRIR: Bool { didSet { defaults.set(showsRIR, forKey: "showsRIR") } }
    var autoTimer: Bool { didSet { defaults.set(autoTimer, forKey: "autoTimer") } }
    var restSeconds: Int { didSet { defaults.set(restSeconds, forKey: "restSeconds") } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var engine: SyncEngine?
    /// One store and one engine per mode for the life of the app, so two never work on the same file.
    @ObservationIgnored private var stores: [Mode: TrainingStore] = [:]
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var isOnline = true
    @ObservationIgnored private let test = TestSetup.current
    let google = GoogleSession()

    init() {
        defaults = test?.prepareDefaults() ?? .standard
        coachLink = defaults.string(forKey: "coachLink") ?? ""
        showsRIR = defaults.bool(forKey: "showsRIR")
        autoTimer = defaults.bool(forKey: "autoTimer")
        restSeconds = defaults.object(forKey: "restSeconds") as? Int ?? 90
        drafts = defaults.data(forKey: "drafts").flatMap { try? JSONDecoder().decode([String: SetDraft].self, from: $0) } ?? [:]
        let saved = defaults.string(forKey: "mode").flatMap(Mode.init)
        mode = saved
        lastSync = defaults.object(forKey: "lastSync") as? Date
        store = Self.open(saved ?? .real, test)
        stores[saved ?? .real] = store
        activate()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online) }
        }
        monitor.start(queue: .global())
    }

    var isDemo: Bool { mode == .demo }
    var isConnected: Bool { !isDemo && sheetID != nil }
    var coachURL: URL? { WebLink.url(coachLink) }
    var canUseGoogle: Bool { test != nil || google.isConfigured }

    // MARK: Installation

    let installationEnd = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(Installation.end)

    /// Set during the last two days, when the Mac has not renewed the app in time.
    var endsSoon: Date? { installationEnd.flatMap { $0.timeIntervalSinceNow < 2 * 86400 ? $0 : nil } }

    /// A reminder one day before the end. It only appears if notifications are allowed already.
    private func scheduleEndReminder() {
        guard let installationEnd else { return }
        let left = installationEnd.timeIntervalSinceNow - 86400
        guard left > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "OpenTraining bald erneuern"
        content.body = "Öffne die App kurz. Sie zeigt dir, ob sie schon erneuert ist."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "installationEnd", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }

    // MARK: Mode

    private static func open(_ mode: Mode, _ test: TestSetup?) -> TrainingStore {
        let folder = URL.applicationSupportDirectory.appending(path: test == nil ? "OpenTraining" : "OpenTrainingTest")
        let file = folder.appending(path: mode == .demo ? "demo.sqlite" : "training.sqlite")
        do { return try TrainingStore(url: file) } catch {
            // Better an empty session with a loud message than a crash loop in the gym. The file is not touched.
            let store = try! TrainingStore(url: nil)
            store.storageError = "Die gespeicherten Daten konnten nicht geöffnet werden (\(error.localizedDescription)). Neue Eingaben gehen beim Schließen verloren."
            return store
        }
    }

    func use(_ new: Mode) {
        scheduled?.cancel()
        store = stores[new] ?? Self.open(new, test)
        stores[new] = store
        mode = new
        tab = .today
        defaults.set(new.rawValue, forKey: "mode")
        syncState = .idle
        syncIssues = []
        activate()
        requestSync(after: 0)
    }

    func resetDemo() {
        guard isDemo else { return }
        store.eraseAll()
        DemoData.fill(store)
        drafts = [:]
    }

    private func activate() {
        if isDemo {
            if store.exercises.isEmpty { DemoData.fill(store) }
            sheetID = nil
            return
        }
        saveCorrections()
        store.onChange = { [weak self] in self?.storeChanged() }
        if test == nil, google.isConfigured {
            SyncEngine.releaseForeignSheet(store, client: google.clientID)
        }
        sheetID = store.meta(SyncEngine.sheetKey)
        if let test {
            isSignedIn = true
            engine = engine ?? SyncEngine(store: store, client: SheetsClient(base: test.sheets, token: { _ in "test" }))
        } else {
            isSignedIn = google.isSignedIn
            if engine == nil, let keeper = google.keeper {
                engine = SyncEngine(store: store, client: SheetsClient(token: { try await keeper.token(refresh: $0) }))
            }
            // After deleting and reinstalling the app, the sheet used before is found again.
            if isSignedIn, sheetID == nil, let known = google.lastSheetID { connect(known) }
        }
    }

    // MARK: Drafts

    static func draftKey(_ workoutID: String, _ position: Int, _ number: Int) -> String { "\(workoutID)/\(position)/\(number)" }

    /// Stores corrections typed into sets that are already ticked. Usually that happens when a row is left;
    /// this covers closing the app, folding the exercise or finishing while still typing.
    func saveCorrections() {
        for workout in store.workouts.values where drafts.keys.contains(where: { $0.hasPrefix(workout.id + "/") }) {
            for item in store.items(of: workout.id) {
                for set in store.loggedSets(workout.id, item: item) {
                    let key = Self.draftKey(workout.id, item.position, set.number ?? 0)
                    guard let number = set.number, let draft = drafts[key],
                          let v = SetDraft.values(draft.kg ?? set.kg?.kgText ?? "", draft.reps ?? set.reps.map(String.init) ?? "", draft.rir ?? set.rir?.kgText ?? ""),
                          store.log(workout.id, position: item.position, number: number, kg: v.kg, reps: v.reps, rir: v.rir) != nil else { continue }
                    drafts[key] = nil
                }
            }
        }
    }

    /// Sets with typed repetitions that were never ticked.
    func untickedCount(_ workoutID: String) -> Int {
        store.items(of: workoutID).filter { !store.isSkipped(workoutID, item: $0) }.reduce(0) { sum, item in
            let done = Set(store.loggedSets(workoutID, item: item).compactMap(\.number))
            return sum + (1...store.slotCount(workoutID, position: item.position)).count {
                !done.contains($0) && drafts[Self.draftKey(workoutID, item.position, $0)]?.reps?.isEmpty == false
            }
        }
    }

    // MARK: Google

    func signIn() async throws {
        if test == nil { try await google.signIn() }
        signInExpired = false
        activate()
        requestSync(after: 0)
    }

    func signOut() {
        google.signOut()
        activate()
        syncState = .idle
    }

    func createSheet() async throws {
        guard let engine else { throw SheetsError.signInNeeded }
        connect(try await engine.createSheet())
    }

    func connect(_ id: String) {
        guard let engine else { return }
        engine.connect(id)
        sheetID = store.meta(SyncEngine.sheetKey)
        guard sheetID == id else { return }
        if test == nil {
            store.setMeta(SyncEngine.clientKey, google.clientID)
            google.lastSheetID = id
        }
        requestSync(after: 0)
    }

    // MARK: Sync

    private func storeChanged() {
        guard syncState != .syncing else { return }
        requestSync(after: 2)
    }

    private func networkChanged(_ online: Bool) {
        defer { isOnline = online }
        if online, !isOnline { requestSync(after: 1) }
    }

    func phaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            store.refreshDay()
            scheduleEndReminder()
            requestSync(after: 0)
        case .background:
            saveCorrections()
            guard isConnected, isSignedIn, store.pendingCount > 0 else { return }
            let grace = BackgroundGrace()
            Task { await sync(); grace.end() }
        default: break
        }
    }

    func requestSync(after seconds: Double) {
        guard isConnected, isSignedIn else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            // Detached from this handle: rescheduling must not cancel a request in flight.
            Task { await self?.sync() }
        }
    }

    /// Pull to refresh: always reads the sheet anew and says briefly how it went.
    func refresh() async {
        guard !isDemo else { return showRefreshNote("Demo, nichts zu übertragen") }
        guard isConnected, isSignedIn, !needsSignIn else {
            return showRefreshNote(needsSignIn ? "Bei Google neu anmelden" : "Keine Tabelle verbunden", ok: false)
        }
        // A transfer already under way may have read the sheet before the latest change there.
        while syncState == .syncing { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { break } }
        await sync()
        switch syncState {
        case .offline: showRefreshNote("Offline, nicht aktualisiert", ok: false)
        case .signInNeeded: showRefreshNote("Bei Google neu anmelden", ok: false)
        case .failed(let text): showRefreshNote(text, ok: false)
        default: showRefreshNote("Aktualisiert")
        }
    }

    private func showRefreshNote(_ text: String, ok: Bool = true) {
        let note = RefreshNote(text: text, ok: ok)
        withAnimation(.snappy) { refreshNote = note }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(ok ? 5 : 8))
            if self?.refreshNote?.id == note.id { withAnimation(.snappy) { self?.refreshNote = nil } }
        }
    }

    func sync() async {
        guard let engine, isConnected, isSignedIn, syncState != .syncing else { return }
        let syncing = store
        syncState = .syncing
        do {
            let report = try await engine.sync()
            guard syncing === store else { return }
            signInExpired = false
            syncIssues = report.issues
            lastSync = Date()
            defaults.set(lastSync, forKey: "lastSync")
            syncState = .idle
            if report.pending > 0 { requestSync(after: 2) }
        } catch {
            guard syncing === store else { return }
            switch error as? SheetsError {
            case .offline?: syncState = .offline; requestSync(after: 30)
            case .signInNeeded?: syncState = .signInNeeded; signInExpired = true
            case nil where error is CancellationError: syncState = .idle; requestSync(after: 0)
            case .busy?, .server?: syncState = .failed(error.localizedDescription); requestSync(after: 60)
            default: syncState = .failed(error.localizedDescription)
            }
        }
    }
}

/// Asks iOS for a few more seconds to finish a transfer after the app is left.
private final class BackgroundGrace {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Lets UI tests run against the local Sheets stand-in with fresh data. Compiled into debug builds only.
struct TestSetup {
    let sheets: URL
    let reset: Bool

    static var current: TestSetup? {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard let base = env["OT_SHEETS_BASE"].flatMap(URL.init) else { return nil }
        return TestSetup(sheets: base, reset: env["OT_RESET"] == "1")
        #else
        return nil
        #endif
    }

    func prepareDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: "test")!
        if reset {
            defaults.removePersistentDomain(forName: "test")
            try? FileManager.default.removeItem(at: .applicationSupportDirectory.appending(path: "OpenTrainingTest"))
        }
        return defaults
    }
}
