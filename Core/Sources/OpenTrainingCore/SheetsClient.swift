import Foundation

public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

public enum SheetsError: Error, Equatable, LocalizedError {
    case offline, signInNeeded, noAccess, notFound, busy
    case server(Int)
    case unreadable(String)
    case schema(String)

    public var errorDescription: String? {
        switch self {
        case .offline: "Keine Verbindung. Alles ist auf dem iPhone gespeichert."
        case .signInNeeded: "Bitte erneut bei Google anmelden."
        case .noAccess: "Kein Zugriff auf diese Tabelle."
        case .notFound: "Tabelle nicht gefunden. Liegt sie im Papierkorb?"
        case .busy: "Google ist gerade ausgelastet. Nächster Versuch folgt."
        case .server(let code): "Google meldet einen Fehler (\(code))."
        case .unreadable(let what): "Antwort nicht lesbar: \(what)"
        case .schema(let what): what
        }
    }
}

/// Supplies a valid access token. `refresh` is true after the server rejected the last one.
public typealias TokenSource = @Sendable (_ refresh: Bool) async throws -> String

/// The few Sheets API calls the app needs.
public struct SheetsClient: Sendable {
    public static let google = URL(string: "https://sheets.googleapis.com")!

    let base: URL
    let transport: Transport
    let token: TokenSource
    let pause: @Sendable (Double) async throws -> Void

    public init(base: URL = SheetsClient.google, transport: @escaping Transport = SheetsClient.urlSession, token: @escaping TokenSource,
                pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.base = base; self.transport = transport; self.token = token; self.pause = pause
    }

    public static let urlSession: Transport = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw SheetsError.unreadable("kein HTTP") }
            return (data, http)
        }
    }()

    private func call<Out: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil) async throws -> Out {
        var parts = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        var refreshed = false
        var attempt = 0
        while true {
            request.setValue("Bearer \(try await token(refreshed))", forHTTPHeaderField: "Authorization")
            let data: Data, response: HTTPURLResponse
            do { (data, response) = try await transport(request) }
            catch is URLError { throw SheetsError.offline }
            switch response.statusCode {
            case 200..<300:
                do { return try JSONDecoder().decode(Out.self, from: data) }
                catch { throw SheetsError.unreadable(path) }
            case 401 where !refreshed: refreshed = true
            case 401: throw SheetsError.signInNeeded
            case 403: throw SheetsError.noAccess
            case 404: throw SheetsError.notFound
            // A write that failed with 5xx may still have been applied, so it is never repeated blindly.
            // The next sync reads the sheet first and sends only what is really missing.
            case 429 where attempt < 3, 500..<600 where attempt < 3 && method == "GET":
                try await pause(min(pow(2, Double(attempt)) + .random(in: 0...1), 32))
                attempt += 1
            case 429: throw SheetsError.busy
            default: throw SheetsError.server(response.statusCode)
            }
        }
    }

    private struct Empty: Decodable {}
    private struct Properties: Codable {
        var sheetId: Int?; var title: String?; var gridProperties: Grid?
        struct Grid: Codable { var frozenRowCount: Int? }
    }
    private struct Sheet: Codable { var properties: Properties; var data: [GridData]? }
    private struct GridData: Codable { var rowData: [RowData] }
    private struct RowData: Codable { var values: [CellData] }
    private struct CellData: Codable { var userEnteredValue: Value; struct Value: Codable { var stringValue: String } }
    private struct Book: Codable {
        var spreadsheetId: String?; var properties: Title?; var sheets: [Sheet]?
        struct Title: Codable { var title: String; var locale: String? }
    }

    public struct Tab: Sendable { public let id: Int; public let title: String }

    /// Creates the private training sheet with all tabs and header rows in one call.
    func create(title: String, tabs: [(String, [[String]])]) async throws -> (id: String, tabs: [Tab]) {
        let sheets = tabs.enumerated().map { i, tab in
            Sheet(properties: .init(sheetId: i + 1, title: tab.0, gridProperties: .init(frozenRowCount: 1)),
                  data: [GridData(rowData: tab.1.map { RowData(values: $0.map { CellData(userEnteredValue: .init(stringValue: $0)) }) })])
        }
        let book: Book = try await call("POST", "v4/spreadsheets", body: Book(properties: .init(title: title, locale: "de_DE"), sheets: sheets))
        guard let id = book.spreadsheetId else { throw SheetsError.unreadable("spreadsheetId") }
        return (id, tabs.enumerated().map { Tab(id: $0 + 1, title: $1.0) })
    }

    func tabs(of id: String) async throws -> [Tab] {
        let book: Book = try await call("GET", "v4/spreadsheets/\(id)", query: [.init(name: "fields", value: "sheets.properties(sheetId,title)")])
        return (book.sheets ?? []).compactMap { s in s.properties.title.map { Tab(id: s.properties.sheetId ?? 0, title: $0) } }
    }

    private struct ValueRange: Codable { var range: String?; var values: [[Cell]]? }

    func read(_ id: String, tabs: [String]) async throws -> [[[Cell]]] {
        struct Reply: Decodable { var valueRanges: [ValueRange]? }
        let reply: Reply = try await call("GET", "v4/spreadsheets/\(id)/values:batchGet", query: tabs.map { .init(name: "ranges", value: "\($0)!A:Z") } + [
            .init(name: "valueRenderOption", value: "UNFORMATTED_VALUE"), .init(name: "dateTimeRenderOption", value: "SERIAL_NUMBER"),
        ])
        guard let ranges = reply.valueRanges, ranges.count == tabs.count else { throw SheetsError.unreadable("valueRanges") }
        return ranges.map { $0.values ?? [] }
    }

    func write(_ id: String, _ data: [(range: String, rows: [[Cell]])]) async throws {
        struct Body: Encodable { var valueInputOption = "RAW"; var data: [ValueRange] }
        let _: Empty = try await call("POST", "v4/spreadsheets/\(id)/values:batchUpdate", body: Body(data: data.map { ValueRange(range: $0.range, values: $0.rows) }))
    }

    /// Always inserts new rows, so it can never write over something below the table.
    func append(_ id: String, tab: String, rows: [[Cell]]) async throws {
        let _: Empty = try await call("POST", "v4/spreadsheets/\(id)/values/\(tab)!A:Z:append", query: [
            .init(name: "valueInputOption", value: "RAW"), .init(name: "insertDataOption", value: "INSERT_ROWS"),
        ], body: ValueRange(values: rows))
    }

    private struct Update: Encodable {
        struct Request: Encodable {
            struct AddSheet: Encodable { var properties: Properties }
            struct RepeatCell: Encodable {
                struct Range: Encodable { var sheetId: Int; var startRowIndex = 1; var startColumnIndex: Int; var endColumnIndex: Int }
                struct Format: Encodable { var userEnteredFormat = ["numberFormat": ["type": "TEXT"]] }
                var range: Range; var cell = Format(); var fields = "userEnteredFormat.numberFormat"
            }
            var addSheet: AddSheet?
            var repeatCell: RepeatCell?
        }
        var requests: [Request]
    }

    func addTabs(_ id: String, _ titles: [String]) async throws {
        let _: Empty = try await call("POST", "v4/spreadsheets/\(id):batchUpdate", body: Update(requests: titles.map {
            .init(addSheet: .init(properties: .init(sheetId: nil, title: $0, gridProperties: .init(frozenRowCount: 1))))
        }))
    }

    /// Marks columns as plain text, so that typing `8-10` or a date into the sheet is not turned into a date value.
    func formatAsText(_ id: String, _ columns: [(tab: Int, column: Int)]) async throws {
        let _: Empty = try await call("POST", "v4/spreadsheets/\(id):batchUpdate", body: Update(requests: columns.map {
            .init(repeatCell: .init(range: .init(sheetId: $0.tab, startColumnIndex: $0.column, endColumnIndex: $0.column + 1)))
        }))
    }
}
