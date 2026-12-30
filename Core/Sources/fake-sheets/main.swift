import FakeSheets
import Foundation
import Network
import OpenTrainingCore

// A local Sheets API for running the app in the simulator without Google.
// Test controls: /__admin/offline?on=1, /__admin/lose?match=append, /__admin/reset,
// GET /__admin/rows?tab=Sets, POST /__admin/coach?tab=Plan with a JSON list of rows.

nonisolated(unsafe) var sheets = FakeSheets()
let port = NWEndpoint.Port(rawValue: UInt16(CommandLine.arguments.dropFirst().first ?? "8099")!)!
let queue = DispatchQueue(label: "http")

func admin(_ path: String, _ query: [String: String], _ body: Data) -> (Int, Data) {
    switch path {
    case "/__admin/offline": sheets.isOffline = query["on"] == "1"
    case "/__admin/expired": sheets.isExpired = query["on"] == "1"
    case "/__admin/lose": sheets.failNext(query["match"] ?? "append", .lostAnswer)
    case "/__admin/reset": sheets = FakeSheets()
    case "/__admin/rows":
        return (200, try! JSONSerialization.data(withJSONObject: sheets.rows(query["tab"] ?? "")))
    case "/__admin/coach":
        guard let rows = try? JSONDecoder().decode([[String: Cell]].self, from: body) else { return (400, Data()) }
        sheets.edit(query["tab"] ?? "") { cells in
            let header = cells[0]
            for row in rows { cells.append(header.map { if case .string(let n) = $0 { row[n] ?? .null } else { .null } }) }
        }
    default: return (404, Data())
    }
    return (200, Data("{}".utf8))
}

func answer(_ head: String, _ body: Data) -> (Int, Data)? {
    let lines = head.components(separatedBy: "\r\n")
    let parts = lines[0].split(separator: " ")
    guard parts.count >= 2, let url = URL(string: "http://localhost\(parts[1])") else { return (400, Data()) }
    if url.path.hasPrefix("/__admin/") {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return admin(url.path, Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a }), body)
    }
    var request = URLRequest(url: url)
    request.httpMethod = String(parts[0])
    request.httpBody = body
    for line in lines.dropFirst() {
        guard let colon = line.firstIndex(of: ":") else { continue }
        request.setValue(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces), forHTTPHeaderField: String(line[..<colon]))
    }
    // nil closes the connection without an answer, which is what a dead network looks like.
    guard let (data, response) = try? sheets.handle(request) else { return nil }
    return (response.statusCode, data)
}

func receive(_ connection: NWConnection, _ buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
        var buffer = buffer
        if let data { buffer.append(data) }
        if let split = buffer.range(of: Data("\r\n\r\n".utf8)) {
            let head = String(decoding: buffer[..<split.lowerBound], as: UTF8.self)
            let length = head.lowercased().components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
            let body = Data(buffer[split.upperBound...])
            if body.count >= length {
                guard let (code, json) = answer(head, body) else { connection.cancel(); return }
                let reply = Data("HTTP/1.1 \(code) X\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\nConnection: close\r\n\r\n".utf8) + json
                connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
                return
            }
        }
        if done || error != nil { connection.cancel() } else { receive(connection, buffer) }
    }
}

let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
let listener = try NWListener(using: parameters)
listener.newConnectionHandler = { $0.start(queue: queue); receive($0, Data()) }
listener.stateUpdateHandler = { if case .failed(let error) = $0 { print(error); exit(1) } }
listener.start(queue: queue)
print("Fake Sheets API on http://localhost:\(port)")
dispatchMain()
