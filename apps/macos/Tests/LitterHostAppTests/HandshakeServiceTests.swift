import CryptoKit
import XCTest
@testable import LitterHost

final class HandshakeServiceTests: XCTestCase {
    func testUnknownValidDeviceReturnsPendingApproval() async throws {
        let store = TrustStore(fileURL: temporaryFileURL())
        let approvals = HostApprovalManager(trustStore: store)
        let challengeStore = HostChallengeStore()
        let verifier = DeviceHandshakeVerifier(challengeStore: challengeStore)
        let service = HostHandshakeService(verifier: verifier, approvalManager: approvals)

        let privateKey = Curve25519.Signing.PrivateKey()
        let challenge = await service.issueChallenge(
            for: HostChallengeRequest(
                deviceName: "Phone",
                platform: "ios",
                appInstallID: "install-a",
                appVersion: "0.1.0"
            )
        )

        let request = try signedRequest(privateKey: privateKey, nonce: challenge.nonce)
        let response = await service.handleHandshake(request)

        XCTAssertEqual(response.status, HostHandshakeStatus.pendingApproval.rawValue)
        XCTAssertEqual(response.device?.deviceName, "Phone")
        XCTAssertNil(response.sessionToken)
    }

    func testAllowedDeviceReturnsAllowed() async throws {
        let store = TrustStore(fileURL: temporaryFileURL())
        let approvals = HostApprovalManager(trustStore: store)
        let challengeStore = HostChallengeStore()
        let verifier = DeviceHandshakeVerifier(challengeStore: challengeStore)
        let service = HostHandshakeService(verifier: verifier, approvalManager: approvals)

        let privateKey = Curve25519.Signing.PrivateKey()
        let firstChallenge = await service.issueChallenge(
            for: HostChallengeRequest(
                deviceName: "Phone",
                platform: "ios",
                appInstallID: "install-a",
                appVersion: "0.1.0"
            )
        )
        let firstRequest = try signedRequest(privateKey: privateKey, nonce: firstChallenge.nonce)
        let pendingResponse = await service.handleHandshake(firstRequest)
        XCTAssertEqual(pendingResponse.status, HostHandshakeStatus.pendingApproval.rawValue)

        guard let fingerprint = pendingResponse.device?.fingerprint else {
            return XCTFail("Missing device fingerprint")
        }
        try await approvals.approve(fingerprint)

        let secondChallenge = await service.issueChallenge(
            for: HostChallengeRequest(
                deviceName: "Phone",
                platform: "ios",
                appInstallID: "install-a",
                appVersion: "0.1.0"
            )
        )
        let secondRequest = try signedRequest(privateKey: privateKey, nonce: secondChallenge.nonce)
        let allowedResponse = await service.handleHandshake(secondRequest)

        XCTAssertEqual(allowedResponse.status, HostHandshakeStatus.allowed.rawValue)
        XCTAssertNotNil(allowedResponse.sessionToken)
    }

    func testInvalidSignatureReturnsInvalid() async throws {
        let store = TrustStore(fileURL: temporaryFileURL())
        let approvals = HostApprovalManager(trustStore: store)
        let challengeStore = HostChallengeStore()
        let verifier = DeviceHandshakeVerifier(challengeStore: challengeStore)
        let service = HostHandshakeService(verifier: verifier, approvalManager: approvals)

        let challenge = await service.issueChallenge(
            for: HostChallengeRequest(
                deviceName: "Phone",
                platform: "ios",
                appInstallID: "install-a",
                appVersion: "0.1.0"
            )
        )

        let invalidRequest = SignedHandshakeRequest(
            publicKey: Data(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation).base64EncodedString(),
            nonce: challenge.nonce,
            deviceName: "Phone",
            platform: "ios",
            appInstallID: "install-a",
            appVersion: "0.1.0",
            signature: Data("not-a-real-signature".utf8).base64EncodedString()
        )

        let response = await service.handleHandshake(invalidRequest)
        XCTAssertEqual(response.status, HostHandshakeStatus.invalid.rawValue)
    }

    private func signedRequest(
        privateKey: Curve25519.Signing.PrivateKey,
        nonce: String
    ) throws -> SignedHandshakeRequest {
        let publicKey = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let message = [
            "publicKey=\(publicKey)",
            "nonce=\(nonce)",
            "deviceName=Phone",
            "platform=ios",
            "appInstallID=install-a",
            "appVersion=0.1.0"
        ].joined(separator: "\n")
        let signature = try privateKey.signature(for: Data(message.utf8)).base64EncodedString()

        return SignedHandshakeRequest(
            publicKey: publicKey,
            nonce: nonce,
            deviceName: "Phone",
            platform: "ios",
            appInstallID: "install-a",
            appVersion: "0.1.0",
            signature: signature
        )
    }

    private func temporaryFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("trusted-devices.json")
    }
}
