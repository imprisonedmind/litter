import Foundation

struct HostChallengeRequest: Codable, Sendable {
    let deviceName: String
    let platform: String
    let appInstallID: String
    let appVersion: String
}

struct HostChallengeResponse: Codable, Sendable {
    let nonce: String
    let expiresAt: Date
}

struct SignedHandshakeRequest: Codable, Sendable {
    let publicKey: String
    let nonce: String
    let deviceName: String
    let platform: String
    let appInstallID: String
    let appVersion: String
    let signature: String
}

struct HandshakeDeviceDescriptor: Codable, Sendable {
    let fingerprint: String
    let deviceName: String
    let platform: String
}

struct HostHandshakeResponse: Codable, Sendable {
    let status: String
    let device: HandshakeDeviceDescriptor?
    let sessionToken: String?
    let message: String?
}

enum HostHandshakeStatus: String, Sendable {
    case allowed
    case blocked
    case pendingApproval = "pending_approval"
    case invalid
}
