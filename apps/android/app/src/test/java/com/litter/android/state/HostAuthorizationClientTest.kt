package com.litter.android.state

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.KeyPairGenerator
import java.security.Signature
import java.util.Base64

class HostAuthorizationClientTest {
    @Test
    fun hostBridgeEndpointsRewriteRemoteWebsocketToBridgePaths() {
        val endpoints = HostBridgeEndpoints.fromWebSocketUrl("ws://example.local:4222")

        assertEquals("http://example.local:4222/v1/challenge", endpoints.challengeUrl.toString())
        assertEquals("http://example.local:4222/v1/handshake", endpoints.handshakeUrl.toString())
        assertEquals("ws://example.local:4222/ws", endpoints.websocketUrl)
    }

    @Test
    fun bridgeTransportHandshakeIncludesAuthorizationHeader() {
        val request =
            BridgeRpcTransport.buildHandshakeRequest(
                path = "/ws",
                hostHeader = "example.local:4222",
                key = "abc123",
                headers = mapOf("Authorization" to "Bearer token-123"),
            )

        assertTrue(request.contains("GET /ws HTTP/1.1\r\n"))
        assertTrue(request.contains("Authorization: Bearer token-123\r\n"))
        assertTrue(request.endsWith("\r\n\r\n"))
    }

    @Test
    fun signedMessageMatchesEd25519Signature() {
        val generator = KeyPairGenerator.getInstance("Ed25519")
        val pair = generator.generateKeyPair()
        val publicKey = HostDeviceIdentityStore.rawEd25519PublicKey(pair.public.encoded)
        val identity =
            HostDeviceIdentity(
                installId = "install-123",
                deviceName = "Android Test",
                platform = "android",
                appVersion = "1.0.0",
                publicKey = publicKey,
                privateKeyPkcs8 = Base64.getEncoder().encodeToString(pair.private.encoded),
            )

        val signature = HostDeviceIdentityStore.sign(identity = identity, nonce = "nonce-123")
        val verifier = Signature.getInstance("Ed25519")
        verifier.initVerify(pair.public)
        verifier.update(
            HostDeviceIdentityStore
                .signedMessage(
                    publicKey = identity.publicKey,
                    nonce = "nonce-123",
                    deviceName = identity.deviceName,
                    platform = identity.platform,
                    appInstallID = identity.installId,
                    appVersion = identity.appVersion,
                ).toByteArray(),
        )

        assertTrue(verifier.verify(Base64.getDecoder().decode(signature)))
    }
}
