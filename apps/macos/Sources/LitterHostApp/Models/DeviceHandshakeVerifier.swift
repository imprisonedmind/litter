import CryptoKit
import Foundation

enum HandshakeVerificationError: LocalizedError, Equatable {
    case invalidPublicKeyEncoding
    case invalidSignatureEncoding
    case invalidPublicKey
    case invalidSignature
    case challengeMissing
    case challengeExpired

    var errorDescription: String? {
        switch self {
        case .invalidPublicKeyEncoding:
            return "Invalid public key encoding"
        case .invalidSignatureEncoding:
            return "Invalid signature encoding"
        case .invalidPublicKey:
            return "Invalid public key"
        case .invalidSignature:
            return "Invalid signature"
        case .challengeMissing:
            return "Challenge missing"
        case .challengeExpired:
            return "Challenge expired"
        }
    }
}

struct VerifiedHandshake: Sendable, Equatable {
    let identity: DeviceIdentity
}

actor HostChallengeStore {
    private struct ChallengeRecord: Sendable {
        let nonce: String
        let expiresAt: Date
    }

    private let ttl: TimeInterval
    private var challenges: [String: ChallengeRecord] = [:]

    init(ttl: TimeInterval = 60) {
        self.ttl = ttl
    }

    func issueChallenge(now: Date = Date()) -> HostChallengeResponse {
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let expiresAt = now.addingTimeInterval(ttl)
        challenges[nonce] = ChallengeRecord(nonce: nonce, expiresAt: expiresAt)
        return HostChallengeResponse(nonce: nonce, expiresAt: expiresAt)
    }

    func consume(_ nonce: String, now: Date = Date()) throws {
        guard let record = challenges.removeValue(forKey: nonce) else {
            throw HandshakeVerificationError.challengeMissing
        }
        guard now <= record.expiresAt else {
            throw HandshakeVerificationError.challengeExpired
        }
    }
}

struct DeviceHandshakeVerifier {
    private let challengeStore: HostChallengeStore

    init(challengeStore: HostChallengeStore) {
        self.challengeStore = challengeStore
    }

    func issueChallenge(now: Date = Date()) async -> HostChallengeResponse {
        await challengeStore.issueChallenge(now: now)
    }

    func verify(_ request: SignedHandshakeRequest, now: Date = Date()) async throws -> VerifiedHandshake {
        try await challengeStore.consume(request.nonce, now: now)

        guard let publicKeyData = Data(base64Encoded: request.publicKey) else {
            throw HandshakeVerificationError.invalidPublicKeyEncoding
        }
        guard let signatureData = Data(base64Encoded: request.signature) else {
            throw HandshakeVerificationError.invalidSignatureEncoding
        }

        let publicKey: Curve25519.Signing.PublicKey
        do {
            publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        } catch {
            throw HandshakeVerificationError.invalidPublicKey
        }

        let message = signedMessageBytes(
            publicKey: request.publicKey,
            nonce: request.nonce,
            deviceName: request.deviceName,
            platform: request.platform,
            appInstallID: request.appInstallID,
            appVersion: request.appVersion
        )

        guard publicKey.isValidSignature(signatureData, for: message) else {
            throw HandshakeVerificationError.invalidSignature
        }

        let fingerprint = Self.fingerprint(forPublicKeyData: publicKeyData)
        return VerifiedHandshake(
            identity: DeviceIdentity(
                publicKeyFingerprint: fingerprint,
                deviceName: request.deviceName,
                platform: request.platform,
                appInstallID: request.appInstallID,
                appVersion: request.appVersion
            )
        )
    }

    static func fingerprint(forPublicKeyData publicKeyData: Data) -> String {
        let digest = SHA256.hash(data: publicKeyData)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func signedMessageBytes(
        publicKey: String,
        nonce: String,
        deviceName: String,
        platform: String,
        appInstallID: String,
        appVersion: String
    ) -> Data {
        let message = [
            "publicKey=\(publicKey)",
            "nonce=\(nonce)",
            "deviceName=\(deviceName)",
            "platform=\(platform)",
            "appInstallID=\(appInstallID)",
            "appVersion=\(appVersion)"
        ].joined(separator: "\n")
        return Data(message.utf8)
    }
}
