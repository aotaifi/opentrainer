import Foundation
import OpenTrainingCore

/// An in-memory imitation of the Sheets API calls the app uses, including the ways they go wrong.
public final class FakeSheets: @unchecked Sendable {
    public enum Failure: Sendable {
        /// The device has no network. Nothing is applied.
        case offline
        /// The server applies the request, but the answer never arrives.
        case lostAnswer
        case status(Int)
    }

    private let lock = NSRecursiveLock()
    private var books: [String: [(id: Int, title: String, cells: [[Cell]])]] = [:]
    private var plannedFailures: [(match: String, failure: Failure)] = []
    private var _isOffline = false
    private var _isExpired = false
    private var _log: [String] = []
    private var _onRequest: (@Sendable (String) -> Void)?

    public init() {}

    private func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }

    public var isOffline: Bool { get { locked { _isOffline } } set { locked { _isOffline = newValue } } }
    /// Google no longer accepts the sign-in.
    public var isExpired: Bool { get { locked { _isExpired } } set { locked { _isExpired = newValue } } }
    public var log: [String] { locked { _log } }
    /// Runs before a request is handled; lets a test change the sheet between two calls of one sync.
    public var onRequest: (@Sendable (String) -> Void)? { get { locked { _onRequest } } set { locked { _onRequest = newValue } } }
    /// The next request whose path contains `match` fails this way.
    public func failNext(_ match: String, _ failure: Failure) { locked { plannedFailures.append((match, failure)) } }

    public var bookIDs: [String] { locked { books.keys.sorted() } }
    public func addBook(_ id: String, tabs: [String: [[Cell]]] = [:]) {
        locked { books[id] = tabs.sorted { $0.key < $1.key }.enumerated().map { ($0 + 1, $1.key, $1.value) } }
    }
    public func cells(_ tab: String, book: String? = nil) -> [[Cell]] {
        locked { books[book ?? books.keys.sorted().first ?? ""]?.first { $0.title == tab }?.cells ?? [] }
    }
    public func edit(_ tab: String, book: String? = nil, _ body: (inout [[Cell]]) -> Void) {
        locked {
            let id = book ?? books.keys.sorted().first ?? ""
            if let i = books[id]?.firstIndex(where: { $0.title == tab }) { body(&books[id]![i].cells) }
        }
    }
    /// Data rows as text dictionaries keyed by header, blank rows left out.
    public func rows(_ tab: String, book: String? = nil) -> [[String: String]] {
        let all = cells(tab, book: book)
        guard let header = all.first else { return [] }
        return all.dropFirst().compactMap { line in
            var row: [String: String] = [:]
            for (i, cell) in line.enumerated() where !cell.isBlank && i < header.count {
                guard case .string(let name) = header[i] else { continue }
                switch cell {
                case .string(let s): row[name] = s
                case .number(let n): row[name] = Format.plain(n)
                case .bool(let b): row[name] = String(b)
                case .null: break
                }
            }
            return row.isEmpty ? nil : row
        }
    }

    public var transport: Transport { { [self] request in try handle(request) } }

    public func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let path = url.path(percentEncoded: false)
        onRequest?(path)
        return try locked {
            _log.append("\(request.httpMethod ?? "GET") \(path)")
            if _isOffline { throw URLError(.notConnectedToInternet) }
            var lost = false
            if let i = plannedFailures.firstIndex(where: { path.contains($0.match) }) {
                switch plannedFailures.remove(at: i).failure {
                case .offline: throw URLError(.notConnectedToInternet)
                case .lostAnswer: lost = true
                case .status(let code): return reply(url, code, [:])
                }
            }
            guard !_isExpired, request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true else { return reply(url, 401, [:]) }
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let (code, json) = route(request.httpMethod ?? "GET", path, query, body)
            if lost { throw URLError(.networkConnectionLost) }
            return reply(url, code, json)
        }
    }

    private func reply(_ url: URL, _ code: Int, _ json: [String: Any]) -> (Data, HTTPURLResponse) {
        (try! JSONSerialization.data(withJSONObject: json), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }

    private func route(_ method: String, _ path: String, _ query: [URLQueryItem], _ body: [String: Any]) -> (Int, [String: Any]) {
        let root = "/v4/spreadsheets"
        guard path.hasPrefix(root) else { return (404, [:]) }
        if path == root, method == "POST" {
            let id = "fake-sheet-" + UUID().uuidString.lowercased()
            books[id] = (body["sheets"] as? [[String: Any]] ?? []).enumerated().map { i, sheet in
                let properties = sheet["properties"] as? [String: Any]
                let data = (sheet["data"] as? [[String: Any]])?.first?["rowData"] as? [[String: Any]] ?? []
                let cells = data.map { row in
                    (row["values"] as? [[String: Any]] ?? []).map { Self.cell(($0["userEnteredValue"] as? [String: Any])?["stringValue"]) }
                }
                return (properties?["sheetId"] as? Int ?? i, properties?["title"] as? String ?? "Sheet", cells)
            }
            return (200, ["spreadsheetId": id])
        }
        let rest = String(path.dropFirst(root.count + 1))
        let id = String(rest.prefix { $0 != "/" && $0 != ":" })
        let action = String(rest.dropFirst(id.count))
        guard books[id] != nil else { return (404, [:]) }
        func tabIndex(_ range: String) -> Int? { books[id]!.firstIndex { $0.title == range.prefix { $0 != "!" } } }

        switch (method, action) {
        case ("GET", ""):
            return (200, ["sheets": books[id]!.map { ["properties": ["sheetId": $0.id, "title": $0.title]] }])
        case ("GET", "/values:batchGet"):
            var ranges: [[String: Any]] = []
            for item in query where item.name == "ranges" {
                guard let tab = tabIndex(item.value ?? "") else { return (400, [:]) }
                var out: [String: Any] = ["range": item.value!]
                // Like the real API: trailing empty cells and rows are left out, and an empty tab has no "values".
                var values = books[id]![tab].cells.map { line -> [Any] in
                    var line = line
                    while let last = line.last, last == .null || last == .string("") { line.removeLast() }
                    return line.map(Self.json)
                }
                while values.last?.isEmpty == true { values.removeLast() }
                if !values.isEmpty { out["values"] = values }
                ranges.append(out)
            }
            return (200, ["valueRanges": ranges])
        case ("POST", "/values:batchUpdate"):
            guard body["valueInputOption"] as? String == "RAW" else { return (400, [:]) }
            for data in body["data"] as? [[String: Any]] ?? [] {
                guard let range = data["range"] as? String, let tab = tabIndex(range),
                      let start = range.split(separator: "!").last?.split(separator: ":").first,
                      let column = start.first?.asciiValue.map({ Int($0) - 65 }), let row = Int(start.dropFirst()) else { return (400, [:]) }
                for (dy, line) in (data["values"] as? [[Any]] ?? []).enumerated() {
                    for (dx, value) in line.enumerated() where !(value is NSNull) { set(id, tab, row - 1 + dy, column + dx, Self.cell(value)) }
                }
            }
            return (200, [:])
        case ("POST", let a) where a.hasPrefix("/values/") && a.hasSuffix(":append"):
            guard let tab = tabIndex(String(a.dropFirst(8))), query.contains(where: { $0.name == "valueInputOption" && $0.value == "RAW" }) else { return (400, [:]) }
            // Rows are inserted after the last row that has content.
            let cells = books[id]![tab].cells
            let end = (cells.lastIndex { $0.contains { !$0.isBlank } } ?? -1) + 1
            let new = (body["values"] as? [[Any]] ?? []).map { $0.map { $0 is NSNull ? Cell.null : Self.cell($0) } }
            books[id]![tab].cells.insert(contentsOf: new, at: end)
            return (200, [:])
        case ("POST", ":batchUpdate"):
            for request in body["requests"] as? [[String: Any]] ?? [] {
                if let title = ((request["addSheet"] as? [String: Any])?["properties"] as? [String: Any])?["title"] as? String {
                    guard !books[id]!.contains(where: { $0.title == title }) else { return (400, [:]) }
                    books[id]!.append(((books[id]!.map(\.id).max() ?? 0) + 1, title, []))
                }
            }
            return (200, [:])
        default: return (404, [:])
        }
    }

    private func set(_ id: String, _ tab: Int, _ row: Int, _ column: Int, _ cell: Cell) {
        while books[id]![tab].cells.count <= row { books[id]![tab].cells.append([]) }
        while books[id]![tab].cells[row].count <= column { books[id]![tab].cells[row].append(.null) }
        books[id]![tab].cells[row][column] = cell
    }

    private static func cell(_ value: Any?) -> Cell {
        switch value {
        case let s as String: .string(s)
        case let n as NSNumber: CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool(n.boolValue) : .number(n.doubleValue)
        default: .null
        }
    }

    private static func json(_ cell: Cell) -> Any {
        switch cell {
        case .null: ""
        case .string(let s): s
        case .number(let n): n
        case .bool(let b): b
        }
    }
}
