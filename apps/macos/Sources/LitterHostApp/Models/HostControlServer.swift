import Foundation
import Network
import CryptoKit

actor HostControlServer {
    private let handshakeService: HostHandshakeService
    private var listener: NWListener?
    private var actualPort: UInt16?
    private let upstreamHost: String
    private let upstreamPort: UInt16

    init(
        handshakeService: HostHandshakeService,
        upstreamHost: String = "127.0.0.1",
        upstreamPort: UInt16 = 4223
    ) {
        self.handshakeService = handshakeService
        self.upstreamHost = upstreamHost
        self.upstreamPort = upstreamPort
    }

    func start(port: UInt16 = 4222) throws -> UInt16 {
        if let actualPort {
            return actualPort
        }

        let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                NSLog("HostControlServer failed: %@", error.localizedDescription)
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: .global(qos: .utility))
            Task {
                await self.handle(connection: connection)
            }
        }
        listener.start(queue: .global(qos: .utility))
        self.listener = listener
        self.actualPort = port
        return port
    }

    func stop() {
        listener?.cancel()
        listener = nil
        actualPort = nil
    }

    func port() -> UInt16? {
        actualPort
    }

    private func handle(connection: NWConnection) async {
        do {
            let requestData = try await receiveRequestData(connection: connection)
            let request = try parseRequest(requestData)
            if request.method == "GET", request.path == "/ws" {
                try await handleWebSocketProxy(connection: connection, request: request)
            } else {
                let responseData = await route(request)
                try await sendResponse(responseData, connection: connection)
                connection.cancel()
            }
        } catch {
            let response = httpResponse(
                statusCode: 400,
                body: "{\"status\":\"invalid\",\"message\":\"\(escapeJSON(error.localizedDescription))\"}"
            )
            try? await sendResponse(response, connection: connection)
            connection.cancel()
        }
    }

    private struct ParsedRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private func route(_ request: ParsedRequest) async -> Data {
        switch (request.method, request.path) {
        case ("GET", "/health"):
            return httpResponse(statusCode: 200, body: "{\"status\":\"ok\"}")
        case ("POST", "/v1/challenge"):
            let decoder = JSONDecoder()
            guard let challengeRequest = try? decoder.decode(HostChallengeRequest.self, from: request.body) else {
                return httpResponse(statusCode: 400, body: "{\"status\":\"invalid\",\"message\":\"Invalid challenge request\"}")
            }
            let challenge = await handshakeService.issueChallenge(for: challengeRequest)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = (try? encoder.encode(challenge)) ?? Data("{}".utf8)
            return httpResponse(statusCode: 200, bodyData: data)
        case ("POST", "/v1/handshake"):
            let decoder = JSONDecoder()
            guard let handshakeRequest = try? decoder.decode(SignedHandshakeRequest.self, from: request.body) else {
                return httpResponse(statusCode: 400, body: "{\"status\":\"invalid\",\"message\":\"Invalid handshake request\"}")
            }
            let response = await handshakeService.handleHandshake(handshakeRequest)
            let encoder = JSONEncoder()
            let data = (try? encoder.encode(response)) ?? Data("{}".utf8)
            return httpResponse(statusCode: 200, bodyData: data)
        default:
            return httpResponse(statusCode: 404, body: "{\"status\":\"invalid\",\"message\":\"Unknown route\"}")
        }
    }

    private func handleWebSocketProxy(connection: NWConnection, request: ParsedRequest) async throws {
        guard let authHeader = request.headers["authorization"],
              authHeader.lowercased().hasPrefix("bearer ") else {
            try await sendResponse(
                httpResponse(statusCode: 401, body: "{\"status\":\"invalid\",\"message\":\"Missing bearer token\"}"),
                connection: connection
            )
            connection.cancel()
            return
        }

        let token = String(authHeader.dropFirst("Bearer ".count))
        guard await handshakeService.authorizeSession(token: token) != nil else {
            try await sendResponse(
                httpResponse(statusCode: 403, body: "{\"status\":\"invalid\",\"message\":\"Invalid session token\"}"),
                connection: connection
            )
            connection.cancel()
            return
        }

        guard let webSocketKey = request.headers["sec-websocket-key"] else {
            try await sendResponse(
                httpResponse(statusCode: 400, body: "{\"status\":\"invalid\",\"message\":\"Missing websocket key\"}"),
                connection: connection
            )
            connection.cancel()
            return
        }

        let upstream = try await connectUpstreamWebSocket(path: "/")
        try await sendResponse(webSocketUpgradeResponse(for: webSocketKey), connection: connection)

        async let clientToUpstream: Void = relay(from: connection, to: upstream)
        async let upstreamToClient: Void = relay(from: upstream, to: connection)
        _ = try await (clientToUpstream, upstreamToClient)
        connection.cancel()
        upstream.cancel()
    }

    private func connectUpstreamWebSocket(path: String) async throws -> NWConnection {
        let endpointPort = NWEndpoint.Port(rawValue: upstreamPort) ?? .init(integerLiteral: 4223)
        let connection = NWConnection(host: NWEndpoint.Host(upstreamHost), port: endpointPort, using: .tcp)
        connection.start(queue: .global(qos: .utility))
        try await waitUntilReady(connection)

        let key = randomWebSocketKey()
        let request = [
            "GET \(path) HTTP/1.1",
            "Host: \(upstreamHost):\(upstreamPort)",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13",
            "",
            ""
        ].joined(separator: "\r\n")

        try await sendRaw(Data(request.utf8), connection: connection)
        let responseData = try await receiveHTTPHeaders(connection: connection)
        try validateUpstreamHandshake(responseData: responseData, key: key)
        return connection
    }

    private func relay(from source: NWConnection, to destination: NWConnection) async throws {
        while true {
            let data = try await receiveChunk(connection: source)
            guard let data, !data.isEmpty else { break }
            try await sendRaw(data, connection: destination)
        }
    }

    private func parseRequest(_ requestData: Data) throws -> ParsedRequest {
        guard let request = String(data: requestData, encoding: .utf8) else {
            throw URLError(.cannotDecodeRawData)
        }
        let parts = request.components(separatedBy: "\r\n\r\n")
        let headerPart = parts.first ?? ""
        let bodyPart = parts.dropFirst().joined(separator: "\r\n\r\n")
        let lines = headerPart.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            throw URLError(.badServerResponse)
        }
        let requestLineParts = requestLine.split(separator: " ")
        guard requestLineParts.count >= 2 else {
            throw URLError(.badServerResponse)
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            headers[key] = value
        }

        return ParsedRequest(
            method: String(requestLineParts[0]),
            path: String(requestLineParts[1]),
            headers: headers,
            body: Data(bodyPart.utf8)
        )
    }

    private func receiveRequestData(connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: data ?? Data())
            }
        }
    }

    private func receiveChunk(connection: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if isComplete, data?.isEmpty != false {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }

    private func sendResponse(_ responseData: Data, connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: responseData, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    private func sendRaw(_ data: Data, connection: NWConnection) async throws {
        try await sendResponse(data, connection: connection)
    }

    private func waitUntilReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    continuation.resume(returning: ())
                case .failed(let error):
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: URLError(.networkConnectionLost))
                default:
                    break
                }
            }
        }
    }

    private func receiveHTTPHeaders(connection: NWConnection) async throws -> Data {
        var buffer = Data()
        while true {
            guard let chunk = try await receiveChunk(connection: connection) else {
                throw URLError(.networkConnectionLost)
            }
            buffer.append(chunk)
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                return buffer
            }
            if buffer.count > 65_536 {
                throw URLError(.cannotParseResponse)
            }
        }
    }

    private func validateUpstreamHandshake(responseData: Data, key: String) throws {
        guard let text = String(data: responseData, encoding: .utf8) else {
            throw URLError(.cannotDecodeRawData)
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let status = lines.first, status.contains(" 101 ") else {
            throw URLError(.badServerResponse)
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            headers[name] = value
        }
        let expected = websocketAccept(for: key)
        guard headers["sec-websocket-accept"] == expected else {
            throw URLError(.badServerResponse)
        }
    }

    private func webSocketUpgradeResponse(for key: String) -> Data {
        let headers = [
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Accept: \(websocketAccept(for: key))"
        ].joined(separator: "\r\n")
        return Data("\(headers)\r\n\r\n".utf8)
    }

    private func websocketAccept(for key: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data("\(key)258EAFA5-E914-47DA-95CA-C5AB0DC85B11".utf8))
        return Data(digest).base64EncodedString()
    }

    private func randomWebSocketKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }

    private func httpResponse(statusCode: Int, body: String) -> Data {
        httpResponse(statusCode: statusCode, bodyData: Data(body.utf8))
    }

    private func httpResponse(statusCode: Int, bodyData: Data) -> Data {
        let headers = [
            "HTTP/1.1 \(statusCode) \(reasonPhrase(for: statusCode))",
            "Content-Type: application/json",
            "Content-Length: \(bodyData.count)",
            "Connection: close"
        ].joined(separator: "\r\n")
        var data = Data(headers.utf8)
        data.append(Data("\r\n\r\n".utf8))
        data.append(bodyData)
        return data
    }

    private func reasonPhrase(for statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 404: return "Not Found"
        default: return "Error"
        }
    }

    private func escapeJSON(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\\\"")
    }
}
