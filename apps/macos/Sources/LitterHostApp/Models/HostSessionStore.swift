import Foundation

actor HostSessionStore {
    private struct SessionRecord: Sendable {
        let token: String
        let device: HandshakeDeviceDescriptor
        let expiresAt: Date
    }

    private let ttl: TimeInterval
    private var sessions: [String: SessionRecord] = [:]

    init(ttl: TimeInterval = 300) {
        self.ttl = ttl
    }

    func issueSession(for device: HandshakeDeviceDescriptor, now: Date = Date()) -> String {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        sessions[token] = SessionRecord(
            token: token,
            device: device,
            expiresAt: now.addingTimeInterval(ttl)
        )
        return token
    }

    func validate(_ token: String, now: Date = Date()) -> HandshakeDeviceDescriptor? {
        guard let session = sessions[token] else { return nil }
        guard now <= session.expiresAt else {
            sessions.removeValue(forKey: token)
            return nil
        }
        return session.device
    }
}
