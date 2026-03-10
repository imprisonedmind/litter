import Foundation

struct DeviceIdentity: Codable, Hashable, Identifiable, Sendable {
    let publicKeyFingerprint: String
    let deviceName: String
    let platform: String
    let appInstallID: String
    let appVersion: String

    var id: String { publicKeyFingerprint }
}

enum DeviceTrustState: String, Codable, CaseIterable, Sendable {
    case allowed
    case blocked
}

struct TrustedDeviceRecord: Codable, Hashable, Identifiable, Sendable {
    let identity: DeviceIdentity
    var trustState: DeviceTrustState
    let firstSeenAt: Date
    var lastSeenAt: Date

    var id: String { identity.id }
}

struct PendingDeviceApproval: Equatable, Identifiable, Sendable {
    let identity: DeviceIdentity
    let requestedAt: Date

    var id: String { identity.id }
}
