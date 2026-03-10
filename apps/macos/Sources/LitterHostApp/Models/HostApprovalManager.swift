import Foundation

enum ConnectionAdmission: Equatable, Sendable {
    case allowed
    case blocked
    case prompt(PendingDeviceApproval)
}

actor HostApprovalManager {
    private let trustStore: TrustStore
    private var pending: [String: PendingDeviceApproval] = [:]

    init(trustStore: TrustStore) {
        self.trustStore = trustStore
    }

    func admissionState(for identity: DeviceIdentity, now: Date = Date()) async -> ConnectionAdmission {
        if let record = await trustStore.record(for: identity.publicKeyFingerprint) {
            return record.trustState == .allowed ? .allowed : .blocked
        }

        if let existing = pending[identity.publicKeyFingerprint] {
            return .prompt(existing)
        }

        let request = PendingDeviceApproval(identity: identity, requestedAt: now)
        pending[identity.publicKeyFingerprint] = request
        return .prompt(request)
    }

    func approve(_ fingerprint: String, now: Date = Date()) async throws {
        guard let pendingRequest = pending.removeValue(forKey: fingerprint) else { return }
        try await trustStore.mark(identity: pendingRequest.identity, trustState: .allowed, seenAt: now)
    }

    func block(_ fingerprint: String, now: Date = Date()) async throws {
        guard let pendingRequest = pending.removeValue(forKey: fingerprint) else { return }
        try await trustStore.mark(identity: pendingRequest.identity, trustState: .blocked, seenAt: now)
    }

    func pendingRequests() -> [PendingDeviceApproval] {
        pending.values.sorted { $0.requestedAt < $1.requestedAt }
    }

    func allowedDevices() async -> [TrustedDeviceRecord] {
        await trustStore.allowedDevices()
    }

    func blockedDevices() async -> [TrustedDeviceRecord] {
        await trustStore.blockedDevices()
    }

    func removeStoredDecision(for fingerprint: String) async throws {
        try await trustStore.remove(fingerprint: fingerprint)
    }
}
