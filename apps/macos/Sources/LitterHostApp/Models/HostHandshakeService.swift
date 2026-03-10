import Foundation

actor HostHandshakeService {
    private let verifier: DeviceHandshakeVerifier
    private let approvalManager: HostApprovalManager
    private let sessionStore: HostSessionStore

    init(
        verifier: DeviceHandshakeVerifier,
        approvalManager: HostApprovalManager,
        sessionStore: HostSessionStore = HostSessionStore()
    ) {
        self.verifier = verifier
        self.approvalManager = approvalManager
        self.sessionStore = sessionStore
    }

    func issueChallenge(for request: HostChallengeRequest) async -> HostChallengeResponse {
        _ = request
        return await verifier.issueChallenge()
    }

    func handleHandshake(_ request: SignedHandshakeRequest) async -> HostHandshakeResponse {
        do {
            let verified = try await verifier.verify(request)
            let identity = verified.identity
            let admission = await approvalManager.admissionState(for: identity)
            let descriptor = HandshakeDeviceDescriptor(
                fingerprint: identity.publicKeyFingerprint,
                deviceName: identity.deviceName,
                platform: identity.platform
            )
            switch admission {
            case .allowed:
                let token = await sessionStore.issueSession(for: descriptor)
                return HostHandshakeResponse(
                    status: HostHandshakeStatus.allowed.rawValue,
                    device: descriptor,
                    sessionToken: token,
                    message: "Device allowed"
                )
            case .blocked:
                return HostHandshakeResponse(
                    status: HostHandshakeStatus.blocked.rawValue,
                    device: descriptor,
                    sessionToken: nil,
                    message: "Device blocked"
                )
            case .prompt(let pending):
                return HostHandshakeResponse(
                    status: HostHandshakeStatus.pendingApproval.rawValue,
                    device: HandshakeDeviceDescriptor(
                        fingerprint: pending.identity.publicKeyFingerprint,
                        deviceName: pending.identity.deviceName,
                        platform: pending.identity.platform
                    ),
                    sessionToken: nil,
                    message: "Approval required"
                )
            }
        } catch {
            return HostHandshakeResponse(
                status: HostHandshakeStatus.invalid.rawValue,
                device: nil,
                sessionToken: nil,
                message: error.localizedDescription
            )
        }
    }

    func authorizeSession(token: String) async -> HandshakeDeviceDescriptor? {
        await sessionStore.validate(token)
    }
}
