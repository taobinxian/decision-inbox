import Foundation
import Network

public final class LocalHTTPServer {
    public var onItemUpserted: ((UpsertResult) -> Void)?
    public var onItemResolved: ((DecisionItem) -> Void)?
    public var onItemSnoozed: ((DecisionItem) -> Void)?
    public var onSyncDingTalkRequested: (() -> Void)?
    public var onError: ((Error) -> Void)?

    private let store: InboxStore
    private let port: UInt16
    private let queue = DispatchQueue(label: "DecisionInbox.http")
    private let lock = NSLock()
    private var listener: NWListener?
    private var boundPort: UInt16?
    public var actualPort: UInt16? { lock.withLock { boundPort } }

    public init(store: InboxStore, port: UInt16 = 47890) {
        self.store = store
        self.port = port
    }

    public func start() throws {
        try lock.withLock {
            guard listener == nil else { return }
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
            let server = try NWListener(using: parameters)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] state in
                guard let self, let server else { return }
                switch state {
                case .ready:
                    self.lock.withLock {
                        if self.listener === server { self.boundPort = server.port?.rawValue }
                    }
                case .failed(let error):
                    self.lock.withLock {
                        if self.listener === server {
                            self.boundPort = nil
                            self.listener = nil
                        }
                    }
                    server.cancel()
                    self.onError?(error)
                default: break
                }
            }
            server.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                connection.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 10) { [weak connection] in connection?.cancel() }
                self.receive(connection, Request())
            }
            server.start(queue: queue)
        }
    }

    public func stop() {
        lock.withLock {
            listener?.cancel()
            listener = nil
            boundPort = nil
        }
    }

    deinit { stop() }

    private enum Invalid: Error { case request }

    private final class Request {
        var bytes = Data()
        var method = ""
        var target = ""
        var length: Int?

        func append(_ data: Data) throws -> Data? {
            bytes.append(data)
            if length == nil {
                guard let separator = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                    if bytes.count > 16384 { throw Invalid.request }
                    return nil
                }
                guard separator.lowerBound <= 16384,
                      let headers = String(data: bytes[..<separator.lowerBound], encoding: .utf8) else { throw Invalid.request }
                let lines = headers.components(separatedBy: "\r\n")
                let parts = lines[0].split(separator: " ")
                guard parts.count == 3 else { throw Invalid.request }
                method = String(parts[0])
                target = String(parts[1])
                for line in lines.dropFirst() {
                    let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    guard pair.count == 2 else { throw Invalid.request }
                    switch pair[0].lowercased() {
                    case "content-length":
                        guard length == nil, let n = Int(pair[1].trimmingCharacters(in: .whitespaces)),
                              (0...4_194_304).contains(n) else { throw Invalid.request }
                        length = n
                    case "transfer-encoding": throw Invalid.request
                    default: break
                    }
                }
                if length == nil { length = 0 }
                bytes.removeSubrange(..<separator.upperBound)
            }
            guard let length, bytes.count >= length else { return nil }
            return Data(bytes.prefix(length))
        }
    }

    private func receive(_ connection: NWConnection, _ request: Request) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, error == nil else { connection.cancel(); return }
            do {
                if let body = try request.append(data ?? Data()) {
                    try self.route(connection, request, body)
                } else if done {
                    throw Invalid.request
                } else {
                    self.receive(connection, request)
                }
            } catch is DecodingError {
                self.reply(connection, 400, ["error": "Invalid JSON"])
            } catch is Invalid {
                self.reply(connection, 400, ["error": "Invalid request"])
            } catch {
                self.onError?(error)
                self.reply(connection, 500, ["error": "Internal error"])
            }
        }
    }

    private struct Resolve: Decodable {
        let id: String?
        let dedupeKey: String?
        let resolvedBy: String?
    }

    private struct Snooze: Decodable {
        let id: String
        let minutes: Int
    }

    private func route(_ connection: NWConnection, _ request: Request, _ body: Data) throws {
        guard let url = URLComponents(string: request.target) else { throw Invalid.request }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        func json<T: Encodable>(_ value: T) throws -> Any {
            try JSONSerialization.jsonObject(with: encoder.encode(value))
        }
        switch (request.method, url.path) {
        case ("GET", "/v1/health"):
            let counts = try store.counts()
            reply(connection, 200, ["version": "1.0.0", "pendingCount": counts.pending, "p0PendingCount": counts.p0Pending])
        case ("GET", "/v1/items"):
            func param(_ name: String) -> String? { url.queryItems?.first { $0.name == name }?.value }
            let status = param("status") ?? "pending"
            let source = param("source") ?? "all"
            let filter = InboxFilter(status: ItemStatus(rawValue: status), source: ItemSource(rawValue: source),
                                     limit: Int(param("limit") ?? "100"))
            guard status == "all" || filter.status != nil, source == "all" || filter.source != nil,
                  let limit = filter.limit, limit >= 0 else { throw Invalid.request }
            reply(connection, 200, ["items": try json(store.listItems(filter: filter))])
        case ("POST", "/v1/items"):
            let payload = try decoder.decode(UpsertItemPayload.self, from: body)
            guard payload.dedupeKey.nonBlank != nil, payload.title.nonBlank != nil else { throw Invalid.request }
            let result = try store.upsertItem(payload)
            if result.isNew || result.shouldNotify { onItemUpserted?(result) }
            reply(connection, 200, ["item": try json(result.item), "isNew": result.isNew, "shouldNotify": result.shouldNotify])
        case ("POST", "/v1/items/resolve"):
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let input = try decoder.decode(Resolve.self, from: body)
            guard input.id?.nonBlank != nil || input.dedupeKey?.nonBlank != nil else { throw Invalid.request }
            let item = try store.resolveItem(id: input.id, dedupeKey: input.dedupeKey, resolvedBy: input.resolvedBy ?? "manual")
            if let item { onItemResolved?(item) }
            reply(connection, 200, ["resolved": item != nil, "item": try item.map(json) ?? NSNull()])
        case ("POST", "/v1/items/snooze"):
            let input = try decoder.decode(Snooze.self, from: body)
            guard input.minutes > 0 else { throw Invalid.request }
            let until = Date().addingTimeInterval(Double(input.minutes) * 60)
            let item = try store.snoozeItem(id: input.id, until: until)
            if let item { onItemSnoozed?(item) }
            reply(connection, 200, ["item": try item.map(json) ?? NSNull()])
        case ("POST", "/v1/sync/dingtalk"):
            if !body.isEmpty {
                guard let object = try? JSONSerialization.jsonObject(with: body), object is [String: Any] else {
                    throw Invalid.request
                }
            }
            onSyncDingTalkRequested?()
            reply(connection, 200, ["scheduled": true])
        default:
            reply(connection, 404, ["error": "Not found"])
        }
    }

    private func reply(_ connection: NWConnection, _ code: Int, _ fields: [String: Any]) {
        var object = fields
        object["ok"] = code == 200
        guard let body = try? JSONSerialization.data(withJSONObject: object) else { connection.cancel(); return }
        let reason = [200: "OK", 400: "Bad Request", 404: "Not Found"][code] ?? "Internal Server Error"
        let headers = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(headers.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
