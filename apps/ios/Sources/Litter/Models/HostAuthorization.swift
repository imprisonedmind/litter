import CryptoKit
import Foundation
import Security
#if canImport(UIKit)
import UIKit
#endif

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

struct HandshakeDeviceDescriptor: Codable, Sendable, Equatable {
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

enum HostAuthorizationError: LocalizedError, Equatable {
    case invalidServerURL
    case invalidResponse
    case blocked(String?)
    case pendingApproval(String?)
    case invalidHandshake(String?)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "Invalid host server URL"
        case .invalidResponse:
            return "Invalid response from host"
        case .blocked(let message):
            return message ?? "This device is blocked on the host"
        case .pendingApproval(let message):
            return message ?? "Waiting for approval on the host"
        case .invalidHandshake(let message):
            return message ?? "Host handshake failed"
        }
    }
}

struct HostAuthorizationResult: Sendable, Equatable {
    let websocketURL: URL
    let headers: [String: String]
    let device: HandshakeDeviceDescriptor?
}

struct HostDeviceIdentity: Sendable, Equatable {
    let installID: String
    let deviceName: String
    let platform: String
    let appVersion: String
    let publicKey: String
}

final class HostDeviceIdentityStore {
    static let shared = HostDeviceIdentityStore()

    private let keyService: String
    private let keyAccount: String
    private let installIDService: String
    private let installIDAccount: String

    init(
        keyService: String = "com.litter.host.identity",
        keyAccount: String = "device-private-key-ed25519",
        installIDService: String = "com.litter.host.install-id",
        installIDAccount: String = "install-id"
    ) {
        self.keyService = keyService
        self.keyAccount = keyAccount
        self.installIDService = installIDService
        self.installIDAccount = installIDAccount
    }

    func identity(
        deviceName: String = HostDeviceIdentityStore.defaultDeviceName(),
        appVersion: String = HostDeviceIdentityStore.defaultAppVersion()
    ) throws -> HostDeviceIdentity {
        let privateKey = try loadOrCreatePrivateKey()
        let installID = try loadOrCreateInstallID()
        return HostDeviceIdentity(
            installID: installID,
            deviceName: deviceName,
            platform: "ios",
            appVersion: appVersion,
            publicKey: privateKey.publicKey.rawRepresentation.base64EncodedString()
        )
    }

    func signedHandshakeRequest(
        nonce: String,
        deviceName: String = HostDeviceIdentityStore.defaultDeviceName(),
        appVersion: String = HostDeviceIdentityStore.defaultAppVersion()
    ) throws -> SignedHandshakeRequest {
        let privateKey = try loadOrCreatePrivateKey()
        let identity = try identity(deviceName: deviceName, appVersion: appVersion)
        let message = signedMessageBytes(
            publicKey: identity.publicKey,
            nonce: nonce,
            deviceName: identity.deviceName,
            platform: identity.platform,
            appInstallID: identity.installID,
            appVersion: identity.appVersion
        )
        let signature = try privateKey.signature(for: message).base64EncodedString()
        return SignedHandshakeRequest(
            publicKey: identity.publicKey,
            nonce: nonce,
            deviceName: identity.deviceName,
            platform: identity.platform,
            appInstallID: identity.installID,
            appVersion: identity.appVersion,
            signature: signature
        )
    }

    private func loadOrCreatePrivateKey() throws -> Curve25519.Signing.PrivateKey {
        if let data = try loadKeychainData(service: keyService, account: keyAccount) {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
        }
        let privateKey = Curve25519.Signing.PrivateKey()
        try saveKeychainData(
            privateKey.rawRepresentation,
            service: keyService,
            account: keyAccount
        )
        return privateKey
    }

    private func loadOrCreateInstallID() throws -> String {
        if let data = try loadKeychainData(service: installIDService, account: installIDAccount),
           let installID = String(data: data, encoding: .utf8),
           !installID.isEmpty {
            return installID
        }
        let installID = UUID().uuidString.lowercased()
        try saveKeychainData(
            Data(installID.utf8),
            service: installIDService,
            account: installIDAccount
        )
        return installID
    }

    private func loadKeychainData(service: String, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else {
                throw HostAuthorizationError.invalidResponse
            }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private func saveKeychainData(_ data: Data, service: String, account: String) throws {
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]

        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            let updates: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let updateStatus = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(updateStatus))
            }
            return
        }

        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    func deleteAll() throws {
        try deleteKeychainData(service: keyService, account: keyAccount)
        try deleteKeychainData(service: installIDService, account: installIDAccount)
    }

    private func deleteKeychainData(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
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

    private static func defaultDeviceName() -> String {
        #if canImport(UIKit)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "iPhone"
        #endif
    }

    private static func defaultAppVersion() -> String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: kCFBundleVersionKey as String) as? String
        let components = [short, build]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if components.count >= 2 {
            return "\(components[0]) (\(components[1]))"
        }
        return components.first ?? "unknown"
    }
}

actor HostAuthorizationClient {
    private let session: URLSession
    private let deviceIdentityStore: HostDeviceIdentityStore
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        session: URLSession = .shared,
        deviceIdentityStore: HostDeviceIdentityStore = .shared
    ) {
        self.session = session
        self.deviceIdentityStore = deviceIdentityStore
        decoder.dateDecodingStrategy = .iso8601
        encoder.dateEncodingStrategy = .iso8601
    }

    func authorize(serverURL: URL) async throws -> HostAuthorizationResult {
        guard let challengeURL = endpointURL(path: "/v1/challenge", from: serverURL),
              let handshakeURL = endpointURL(path: "/v1/handshake", from: serverURL),
              let websocketURL = websocketEndpointURL(from: serverURL) else {
            throw HostAuthorizationError.invalidServerURL
        }

        let identity = try deviceIdentityStore.identity()
        let challengeRequest = HostChallengeRequest(
            deviceName: identity.deviceName,
            platform: identity.platform,
            appInstallID: identity.installID,
            appVersion: identity.appVersion
        )
        let challenge: HostChallengeResponse = try await postJSON(
            challengeRequest,
            to: challengeURL,
            responseType: HostChallengeResponse.self
        )
        let handshakeRequest = try deviceIdentityStore.signedHandshakeRequest(
            nonce: challenge.nonce,
            deviceName: identity.deviceName,
            appVersion: identity.appVersion
        )
        let response: HostHandshakeResponse = try await postJSON(
            handshakeRequest,
            to: handshakeURL,
            responseType: HostHandshakeResponse.self
        )

        guard let status = HostHandshakeStatus(rawValue: response.status) else {
            throw HostAuthorizationError.invalidResponse
        }

        switch status {
        case .allowed:
            guard let sessionToken = response.sessionToken, !sessionToken.isEmpty else {
                throw HostAuthorizationError.invalidResponse
            }
            return HostAuthorizationResult(
                websocketURL: websocketURL,
                headers: ["Authorization": "Bearer \(sessionToken)"],
                device: response.device
            )
        case .blocked:
            throw HostAuthorizationError.blocked(response.message)
        case .pendingApproval:
            throw HostAuthorizationError.pendingApproval(response.message)
        case .invalid:
            throw HostAuthorizationError.invalidHandshake(response.message)
        }
    }

    private func postJSON<Request: Encodable, Response: Decodable>(
        _ body: Request,
        to url: URL,
        responseType: Response.Type
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try encoder.encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw HostAuthorizationError.invalidResponse
        }
        return try decoder.decode(responseType, from: data)
    }

    private func endpointURL(path: String, from serverURL: URL) -> URL? {
        guard var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = components.scheme == "wss" ? "https" : "http"
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private func websocketEndpointURL(from serverURL: URL) -> URL? {
        guard var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.path = "/ws"
        components.query = nil
        components.fragment = nil
        return components.url
    }
}
