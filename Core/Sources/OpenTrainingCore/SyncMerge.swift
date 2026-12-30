import Foundation

/// The sheet's content as read in one go.
struct SheetSnapshot {
    struct Tab {
        /// Column name → zero-based index.
        var header: [String: Int] = [:]
        var width = 0
        var rows: [(number: Int, id: String, row: Row)] = []
        /// Rows that repeat an earlier row exactly. They are blanked on the next push.
        var redundant: [Int] = []
        func rowNumber(_ id: String) -> Int? { rows.first { $0.id == id }?.number }
    }
    var tabs: [Table: Tab] = [:]
    /// Columns per row in which the sheet cannot be trusted, because one of our own writes may have hit the wrong row.
    var doubtful: [Table: [String: Set<String>]] = [:]
    var issues: [String] = []

    static func column(_ index: Int) -> String { String(UnicodeScalar(UInt8(65 + index))) }

    init(_ data: [Table: [[Cell]]]) throws {
        for table in Table.allCases {
            let cells = data[table] ?? []
            var tab = Tab()
            for (i, cell) in (cells.first ?? []).enumerated() {
                tab.width = i + 1
                guard case .string(let s) = cell else { continue }
                let name = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let known = table.columns.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }),
                      tab.header[known.name] == nil else { continue }
                tab.header[known.name] = i
            }
            if tab.header[table.idColumn] == nil, table != .changes, cells.contains(where: { $0.contains { !$0.isBlank } }) {
                throw SheetsError.schema("Im Blatt „\(table.rawValue)“ fehlt die Spalte „\(table.idColumn)“ in Zeile 1. Es wurde nichts verändert.")
            }
            var seen: [String: Row] = [:]
            for (i, line) in cells.enumerated().dropFirst() {
                var row: Row = [:]
                for column in table.columns {
                    if let at = tab.header[column.name], line.indices.contains(at) { row[column.name] = column.canonical(line[at]) }
                }
                guard !row.isEmpty else { continue }
                var id = row[table.idColumn]
                if id == nil, table == .changes { id = "sheet-" + Self.hash(row) }
                guard var id else { issues.append("\(table.rawValue), Zeile \(i + 1): \(table.idColumn) fehlt"); continue }
                if table == .plan { id += "\u{1}\(row[Col.version] ?? "1")\u{1}\(row[Col.order] ?? "z\(i)")" }
                if let earlier = seen[id] {
                    if earlier == row { if row[table.idColumn] != nil { tab.redundant.append(i + 1) }; continue }
                    if table != .plan {
                        issues.append("\(table.rawValue), Zeile \(i + 1): \(table.idColumn) „\(row[table.idColumn] ?? id)“ kommt doppelt vor")
                        continue
                    }
                }
                seen[id] = row
                tab.rows.append((i + 1, id, row))
            }
            tabs[table] = tab
        }
    }

    /// If rows moved between our read and our write, the write landed on another row. That row gets its values back.
    mutating func check(_ sent: [SentUpdate]) {
        for update in sent {
            guard let hit = tabs[update.table]?.rows.first(where: { $0.number == update.number }), hit.id != update.id else { continue }
            doubtful[update.table, default: [:]][hit.id, default: []].formUnion(update.columns)
        }
    }

    private static func hash(_ row: Row) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in row.sorted(by: { $0.key < $1.key }).flatMap({ Array("\($0.key)=\($0.value);".utf8) }) { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// Groups plan rows into versions. A Plan-ID stands for one unit, so mixed names or dates are reported, not guessed.
    mutating func planVersions() -> [String: [PlanVersion]] {
        var groups: [String: [Int: [(Int, Row)]]] = [:]
        for (number, _, row) in tabs[.plan]?.rows ?? [] {
            guard let id = row[Col.planID] else { continue }
            guard let version = row[Col.version] == nil ? 1 : Format.integer(row[Col.version]) else {
                issues.append("Plan, Zeile \(number): Version „\(row[Col.version]!)“ ist keine Zahl"); continue
            }
            groups[id, default: [:]][version, default: []].append((number, row))
        }
        var out: [String: [PlanVersion]] = [:]
        for (id, versions) in groups {
            for (version, rows) in versions.sorted(by: { $0.key < $1.key }) {
                let first = rows[0].1, line = rows[0].0
                if rows.contains(where: { $0.1[Col.workout] != first[Col.workout] || $0.1[Col.date] != first[Col.date] || $0.1[Col.status] != first[Col.status] }) {
                    issues.append("Plan ab Zeile \(line): „\(id)“ v\(version) mischt mehrere Einheiten. Jede Einheit braucht eine eigene Plan-ID.")
                    continue
                }
                var date: Day?
                if let text = first[Col.date] {
                    date = Day(text)
                    if date == nil { issues.append("Plan, Zeile \(line): Datum „\(text)“ nicht lesbar"); continue }
                }
                let status = first[Col.status] == nil ? PlanStatus.active : PlanStatus(loose: first[Col.status])
                guard let status else { issues.append("Plan, Zeile \(line): Status „\(first[Col.status]!)“ unbekannt"); continue }
                let sorted = rows.sorted { (Format.number($0.1[Col.order]) ?? .infinity, $0.0) < (Format.number($1.1[Col.order]) ?? .infinity, $1.0) }
                let items = sorted.compactMap { number, row in
                    row[Col.exerciseID].map { PlanItem(exerciseID: $0, sets: Format.integer(row[Col.targetSets]), reps: row[Col.reps]) }
                }
                out[id, default: []].append(PlanVersion(planID: id, version: version, content:
                    PlanContent(name: first[Col.workout] ?? "Training", date: date, status: status, items: items), synced: true))
            }
        }
        return out
    }
}

/// A change written into an existing row, remembered until the sheet has been read again.
struct SentUpdate: Codable { var table: Table; var number: Int; var id: String; var columns: Set<String> }

/// What still has to be sent.
struct Outgoing {
    var updates: [Table: [(number: Int, id: String, row: Row, columns: Set<String>)]] = [:]
    var appends: [Table: [Row]] = [:]
    var redundant: [Table: [Int]] = [:]
    var isEmpty: Bool { updates.isEmpty && appends.isEmpty && redundant.isEmpty }
}

extension TrainingStore {
    public var pendingCount: Int {
        records.values.reduce(0) { $0 + $1.values.count(where: \.isDirty) } + plans.values.reduce(0) { $0 + $1.count { !$0.synced } }
    }

    /// Forgets what the sheet is known to contain. Used when another sheet is connected: everything is sent again.
    @discardableResult
    public func forgetSheet() -> Bool {
        var changed: [(Table, Record)] = []
        for (table, list) in records { for var r in list.values { r.base = nil; changed.append((table, r)) } }
        let reset = plans.mapValues { $0.map { v in var v = v; v.synced = false; return v } }
        return commit(records: changed, plans: reset)
    }

    /// Three-way merge of the sheet into the device. Unsent local edits win, column by column;
    /// everything else follows the sheet.
    @discardableResult
    func merge(_ snapshot: inout SheetSnapshot) -> Bool {
        var changed: [(Table, Record)] = []
        var removed: [(Table, String)] = []
        for table in Table.allCases where table != .plan {
            var remoteIDs = Set<String>()
            let rows = snapshot.tabs[table]?.rows ?? []
            // A column that is empty in every row was renamed or cleared as a whole. That says nothing about single values.
            let emptied = Set(table.columns.map(\.name).filter { column in
                rows.allSatisfy { $0.row[column] == nil } && (records[table] ?? [:]).values.count { $0.base?[column] != nil } > 1
            })
            for (_, id, remote) in rows {
                remoteIDs.insert(id)
                guard var record = records[table]?[id] else {
                    changed.append((table, Record(id: id, local: remote, base: remote)))
                    continue
                }
                let before = record
                for column in table.columns.map(\.name) {
                    let untouched = record.base.map { $0[column] == record.local[column] } ?? (record.local[column] == nil)
                    guard untouched else { continue }
                    if remote[column] == nil {
                        // Logged values are corrected in the sheet, but never erased by an empty cell.
                        if table == .sets || table == .workouts || emptied.contains(column) { continue }
                    }
                    if snapshot.doubtful[table]?[id]?.contains(column) == true { continue }
                    record.local[column] = remote[column]
                }
                record.base = remote
                if record != before { changed.append((table, record)) }
            }
            for var record in (records[table] ?? [:]).values where record.base != nil && !remoteIDs.contains(record.id) {
                if table == .changes, record.local[Col.author] != "App" { removed.append((table, record.id)); continue }
                // A log that vanished from the sheet is put back. Removing things is done with a status.
                record.base = nil
                changed.append((table, record))
            }
        }
        let stored = commit(records: changed, removed: removed)
        mergePlans(snapshot.planVersions())
        return stored
    }

    private func mergePlans(_ remote: [String: [PlanVersion]]) {
        var changedPlans: [String: [PlanVersion]] = [:]
        var changedRecords: [(Table, Record)] = []
        for id in Set(plans.keys).union(remote.keys) {
            let local = plans[id] ?? [], sheet = remote[id] ?? []
            let known = local.filter(\.synced)
            var pending: [PlanVersion] = []
            var base = Self.head(known)?.content
            for version in local where !version.synced {
                if sheet.contains(where: { $0.version == version.version && $0.content == version.content }) {
                    if version.content.status != .proposal { base = version.content }
                } else { pending.append(version) }
            }
            var result = sheet
            if !pending.isEmpty {
                let highest = sheet.map(\.version).max() ?? 0
                if pending.contains(where: { $0.version <= highest }) {
                    // Someone else used the same version number. Ours move behind, workouts done with them follow.
                    var next = highest + 1
                    var renumbered: [Int: Int] = [:]
                    for i in pending.indices {
                        renumbered[pending[i].version] = next
                        pending[i].version = next
                        next += 1
                    }
                    for workout in workouts.values where workout.planID == id {
                        if let old = workout.planVersion, let new = renumbered[old], var record = records[.workouts]?[workout.id] {
                            record.local.set(Col.planVersion, String(new))
                            changedRecords.append((.workouts, record))
                        }
                    }
                }
                result += pending
                if let base, let theirs = Self.head(sheet)?.content, theirs != base, let ours = Self.head(pending)?.content {
                    let merged = Self.merged(base: base, ours: ours, theirs: theirs)
                    if merged.content != ours {
                        result.append(PlanVersion(planID: id, version: result.last!.version + 1, content: merged.content, synced: false))
                    }
                    if merged.conflict {
                        changedRecords.append(change("Plan gleichzeitig geändert, App-Stand gilt: \(ours.name)", "\(id) v\(result.last!.version)"))
                    }
                }
                // A proposal that arrived while our change was waiting stays open on top of it.
                if let proposal = Self.openProposal(sheet), !known.contains(where: { $0.version == proposal.version && $0.content == proposal.content }),
                   !pending.contains(where: { $0.content.status == .proposal }), let head = Self.head(result)?.content, head.status == .active {
                    var content = Self.merged(base: Self.head(sheet)?.content ?? head, ours: proposal.content, theirs: head).content
                    content.status = .proposal
                    result.append(PlanVersion(planID: id, version: result.last!.version + 1, content: content, synced: false))
                }
            }
            if result != local { changedPlans[id] = result }
        }
        if !changedPlans.isEmpty || !changedRecords.isEmpty { commit(records: changedRecords, plans: changedPlans) }
    }

    static func merged(base: PlanContent, ours: PlanContent, theirs: PlanContent) -> (content: PlanContent, conflict: Bool) {
        var out = ours
        var conflict = false
        func pick<T: Equatable>(_ path: WritableKeyPath<PlanContent, T>) {
            if ours[keyPath: path] == base[keyPath: path] { out[keyPath: path] = theirs[keyPath: path] }
            else if theirs[keyPath: path] != base[keyPath: path], theirs[keyPath: path] != ours[keyPath: path] { conflict = true }
        }
        pick(\.name); pick(\.date); pick(\.status); pick(\.items)
        return (out, conflict)
    }

    func outgoing(_ snapshot: SheetSnapshot) -> Outgoing {
        var out = Outgoing()
        for table in Table.allCases {
            if let rows = snapshot.tabs[table]?.redundant, !rows.isEmpty { out.redundant[table] = rows }
            if table == .plan {
                let rows = plans.sorted { $0.key < $1.key }.flatMap(\.value).filter { !$0.synced }.flatMap(Self.rows)
                if !rows.isEmpty { out.appends[.plan] = rows }
                continue
            }
            let numbers = Dictionary((snapshot.tabs[table]?.rows ?? []).map { ($0.id, $0.number) }, uniquingKeysWith: { a, _ in a })
            for record in (records[table] ?? [:]).values.filter(\.isDirty).sorted(by: { sortKey(table, $0) < sortKey(table, $1) }) {
                if let base = record.base, let number = numbers[record.id] {
                    let columns = Set(table.columns.map(\.name).filter { base[$0] != record.local[$0] })
                    if !columns.isEmpty { out.updates[table, default: []].append((number, record.id, record.local, columns)) }
                } else { out.appends[table, default: []].append(record.local) }
            }
        }
        return out
    }

    private func sortKey(_ table: Table, _ record: Record) -> (String, Int, Int, String) {
        switch table {
        case .sets:
            let workout = workouts[record.local[Col.workoutID] ?? ""]
            return ((workout?.date?.iso ?? "") + (workout?.id ?? ""), Format.integer(record.local[Col.position]) ?? 0,
                    Format.integer(record.local[Col.setNumber]) ?? 0, record.id)
        case .workouts: return (record.local[Col.date] ?? "", 0, 0, record.id)
        case .changes: return (record.local[Col.time] ?? "", 0, 0, record.id)
        default: return (record.local[Col.name] ?? "", 0, 0, record.id)
        }
    }

    static func rows(_ version: PlanVersion) -> [Row] {
        var head: Row = [:]
        head.set(Col.planID, version.planID); head.set(Col.date, version.content.date?.iso); head.set(Col.workout, version.content.name)
        head.set(Col.version, String(version.version)); head.set(Col.status, version.content.status.rawValue)
        guard !version.content.items.isEmpty else { return [head] }
        return version.content.items.enumerated().map { i, item in
            var row = head
            row.set(Col.exerciseID, item.exerciseID); row.set(Col.order, String(i + 1))
            row.set(Col.targetSets, item.sets.map(String.init)); row.set(Col.reps, item.reps)
            return row
        }
    }
}
