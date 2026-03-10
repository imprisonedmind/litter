import Foundation

struct ThreadKey: Hashable, Sendable {
    let serverId: String
    let threadId: String
}

@MainActor
final class ThreadState: ObservableObject, Identifiable {
    nonisolated let id: ThreadKey
    nonisolated var key: ThreadKey { id }
    let serverId: String
    let threadId: String
    var serverName: String
    var serverSource: ServerSource

    @Published var messages: [ChatMessage] = []
    @Published var status: ConversationStatus = .ready
    @Published var preview: String = ""
    @Published var cwd: String = ""
    @Published var modelProvider: String = ""
    @Published var parentThreadId: String?
    @Published var rootThreadId: String?
    @Published var agentNickname: String?
    @Published var agentRole: String?
    @Published var updatedAt: Date = Date()

    var hasTurnActive: Bool {
        if case .thinking = status { return true }
        return false
    }

    var isFork: Bool {
        parentThreadId?.isEmpty == false
    }

    var agentDisplayLabel: String? {
        let nickname = agentNickname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let role = agentRole?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !nickname.isEmpty && !role.isEmpty {
            return "\(nickname) [\(role)]"
        }
        if !nickname.isEmpty {
            return nickname
        }
        if !role.isEmpty {
            return "[\(role)]"
        }
        return nil
    }

    init(serverId: String, threadId: String, serverName: String, serverSource: ServerSource) {
        self.id = ThreadKey(serverId: serverId, threadId: threadId)
        self.serverId = serverId
        self.threadId = threadId
        self.serverName = serverName
        self.serverSource = serverSource
    }
}

struct SavedServer: Codable, Identifiable {
    let id: String
    let name: String
    let hostname: String
    let port: UInt16?
    let source: String
    let hasCodexServer: Bool
    let wakeMAC: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case hostname
        case port
        case source
        case hasCodexServer
        case wakeMAC
        case legacySSHPortForwardingEnabled = "sshPortForwardingEnabled"
    }

    init(
        id: String,
        name: String,
        hostname: String,
        port: UInt16?,
        source: String,
        hasCodexServer: Bool,
        wakeMAC: String?
    ) {
        self.id = id
        self.name = name
        self.hostname = hostname
        self.port = port
        self.source = source
        self.hasCodexServer = hasCodexServer
        self.wakeMAC = wakeMAC
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        hostname = try container.decode(String.self, forKey: .hostname)
        port = try container.decodeIfPresent(UInt16.self, forKey: .port)
        source = try container.decode(String.self, forKey: .source)
        hasCodexServer = try container.decode(Bool.self, forKey: .hasCodexServer)
        wakeMAC = try container.decodeIfPresent(String.self, forKey: .wakeMAC)
        _ = try container.decodeIfPresent(Bool.self, forKey: .legacySSHPortForwardingEnabled)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(hostname, forKey: .hostname)
        try container.encodeIfPresent(port, forKey: .port)
        try container.encode(source, forKey: .source)
        try container.encode(hasCodexServer, forKey: .hasCodexServer)
        try container.encodeIfPresent(wakeMAC, forKey: .wakeMAC)
    }

    func toDiscoveredServer() -> DiscoveredServer {
        DiscoveredServer(
            id: id,
            name: name,
            hostname: hostname,
            port: port,
            source: ServerSource.from(source),
            hasCodexServer: hasCodexServer,
            wakeMAC: wakeMAC
        )
    }

    static func from(_ server: DiscoveredServer) -> SavedServer {
        SavedServer(
            id: server.id,
            name: server.name,
            hostname: server.hostname,
            port: server.port,
            source: server.source.rawString,
            hasCodexServer: server.hasCodexServer,
            wakeMAC: server.wakeMAC
        )
    }
}
