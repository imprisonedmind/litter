import CryptoKit
import Foundation
import XCTest
@testable import Litter

final class HostAuthorizationTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testDeviceIdentityPersistsPublicKeyAndInstallID() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let first = try store.identity(deviceName: "Test Phone", appVersion: "1.2.3")
        let second = try store.identity(deviceName: "Different Name", appVersion: "9.9.9")

        XCTAssertEqual(first.installID, second.installID)
        XCTAssertEqual(first.publicKey, second.publicKey)
        XCTAssertEqual(first.platform, "ios")
        XCTAssertEqual(second.deviceName, "Different Name")
    }

    func testSignedHandshakeMatchesExpectedMessage() throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let request = try store.signedHandshakeRequest(
            nonce: "nonce-123",
            deviceName: "Test Phone",
            appVersion: "1.2.3"
        )

        let publicKeyData = try XCTUnwrap(Data(base64Encoded: request.publicKey))
        let signatureData = try XCTUnwrap(Data(base64Encoded: request.signature))
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
        let message = Data([
            "publicKey=\(request.publicKey)",
            "nonce=\(request.nonce)",
            "deviceName=\(request.deviceName)",
            "platform=\(request.platform)",
            "appInstallID=\(request.appInstallID)",
            "appVersion=\(request.appVersion)"
        ].joined(separator: "\n").utf8)

        XCTAssertTrue(publicKey.isValidSignature(signatureData, for: message))
    }

    func testAuthorizeReturnsBearerTokenAndWSPath() async throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = HostAuthorizationClient(session: session, deviceIdentityStore: store)

        MockURLProtocol.requestHandler = { request in
            switch request.url?.path {
            case "/v1/challenge":
                XCTAssertEqual(request.httpMethod, "POST")
                let response = HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                let body = """
                {"nonce":"nonce-123","expiresAt":"2026-03-10T10:00:00Z"}
                """
                return (response, Data(body.utf8))
            case "/v1/handshake":
                let payload = try JSONDecoder().decode(SignedHandshakeRequest.self, from: try XCTUnwrap(request.httpBody))
                XCTAssertEqual(payload.nonce, "nonce-123")
                XCTAssertEqual(payload.platform, "ios")
                XCTAssertFalse(payload.signature.isEmpty)
                let response = HTTPURLResponse(
                    url: try XCTUnwrap(request.url),
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                let body = """
                {"status":"allowed","device":{"fingerprint":"fp","deviceName":"Phone","platform":"ios"},"sessionToken":"token-abc","message":"Device allowed"}
                """
                return (response, Data(body.utf8))
            default:
                XCTFail("Unexpected request path: \(request.url?.path ?? "nil")")
                throw URLError(.unsupportedURL)
            }
        }

        let result = try await client.authorize(serverURL: try XCTUnwrap(URL(string: "ws://example.local:4222")))

        XCTAssertEqual(result.websocketURL, URL(string: "ws://example.local:4222/ws"))
        XCTAssertEqual(result.headers["Authorization"], "Bearer token-abc")
        XCTAssertEqual(result.device?.fingerprint, "fp")
    }

    func testAuthorizeFailsWhenHostNeedsApproval() async throws {
        let store = makeStore()
        defer { try? store.deleteAll() }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        let client = HostAuthorizationClient(session: session, deviceIdentityStore: store)

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            if request.url?.path == "/v1/challenge" {
                let body = """
                {"nonce":"nonce-123","expiresAt":"2026-03-10T10:00:00Z"}
                """
                return (response, Data(body.utf8))
            }
            let body = """
            {"status":"pending_approval","device":{"fingerprint":"fp","deviceName":"Phone","platform":"ios"},"sessionToken":null,"message":"Approval required"}
            """
            return (response, Data(body.utf8))
        }

        do {
            _ = try await client.authorize(serverURL: try XCTUnwrap(URL(string: "ws://example.local:4222")))
            XCTFail("Expected pending approval error")
        } catch let error as HostAuthorizationError {
            XCTAssertEqual(error, .pendingApproval("Approval required"))
        }
    }

    private func makeStore() -> HostDeviceIdentityStore {
        let suffix = UUID().uuidString
        return HostDeviceIdentityStore(
            keyService: "com.litter.tests.host.identity.\(suffix)",
            installIDService: "com.litter.tests.host.install.\(suffix)"
        )
    }
}

private final class MockURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
