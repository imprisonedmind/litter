import XCTest
@testable import LitterHost

final class TrustStoreTests: XCTestCase {
    func testAllowPersistsRecord() async throws {
        let url = temporaryFileURL()
        let store = TrustStore(fileURL: url)
        let identity = sampleIdentity(fingerprint: "abc123")

        try await store.mark(identity: identity, trustState: .allowed, seenAt: Date(timeIntervalSince1970: 100))

        let persisted = TrustStore(fileURL: url)
        let record = await persisted.record(for: "abc123")

        XCTAssertEqual(record?.trustState, .allowed)
        XCTAssertEqual(record?.identity.deviceName, "Luke's iPhone")
    }

    func testBlockPersistsRecord() async throws {
        let url = temporaryFileURL()
        let store = TrustStore(fileURL: url)

        try await store.mark(identity: sampleIdentity(fingerprint: "blocked"), trustState: .blocked)

        let persisted = TrustStore(fileURL: url)
        let record = await persisted.record(for: "blocked")

        XCTAssertEqual(record?.trustState, .blocked)
    }

    func testApprovalManagerMovesPromptToAllowlist() async throws {
        let store = TrustStore(fileURL: temporaryFileURL())
        let approvals = HostApprovalManager(trustStore: store)
        let identity = sampleIdentity(fingerprint: "trust-me")

        let admission = await approvals.admissionState(for: identity)
        guard case .prompt = admission else {
            return XCTFail("Expected prompt for unknown device")
        }

        try await approvals.approve("trust-me")

        let allowed = await approvals.allowedDevices()
        XCTAssertEqual(allowed.map(\.identity.publicKeyFingerprint), ["trust-me"])
    }

    func testApprovalManagerMovesPromptToBlocklist() async throws {
        let store = TrustStore(fileURL: temporaryFileURL())
        let approvals = HostApprovalManager(trustStore: store)
        let identity = sampleIdentity(fingerprint: "deny-me")

        _ = await approvals.admissionState(for: identity)
        try await approvals.block("deny-me")

        let blocked = await approvals.blockedDevices()
        XCTAssertEqual(blocked.map(\.identity.publicKeyFingerprint), ["deny-me"])

        let secondAdmission = await approvals.admissionState(for: identity)
        XCTAssertEqual(secondAdmission, .blocked)
    }

    private func sampleIdentity(fingerprint: String) -> DeviceIdentity {
        DeviceIdentity(
            publicKeyFingerprint: fingerprint,
            deviceName: "Luke's iPhone",
            platform: "ios",
            appInstallID: "install-1",
            appVersion: "0.1.0"
        )
    }

    private func temporaryFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("trusted-devices.json")
    }
}
