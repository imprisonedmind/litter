package com.litter.android.state

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.util.Base64
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.sigkitten.litter.android.BuildConfig
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.nio.charset.StandardCharsets
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec
import java.util.UUID

internal data class HostAuthorizationResult(
    val websocketUrl: String,
    val headers: Map<String, String>,
    val fingerprint: String?,
)

internal class HostApprovalRequiredException(
    message: String,
) : IOException(message)

internal class HostBlockedException(
    message: String,
) : IOException(message)

internal class HostAuthorizationClient(
    context: Context,
) {
    private val deviceIdentityStore = HostDeviceIdentityStore(context.applicationContext)

    fun authorize(serverUrl: String): HostAuthorizationResult {
        val endpoints = HostBridgeEndpoints.fromWebSocketUrl(serverUrl)
        val identity = deviceIdentityStore.identity()
        val challengePayload =
            JSONObject()
                .put("deviceName", identity.deviceName)
                .put("platform", identity.platform)
                .put("appInstallID", identity.installId)
                .put("appVersion", identity.appVersion)
        val challengeResponse = postJson(endpoints.challengeUrl, challengePayload)
        val nonce = challengeResponse.optString("nonce").trim()
        if (nonce.isEmpty()) {
            throw IOException("Invalid response from host")
        }

        val handshakeRequest = deviceIdentityStore.signedHandshakeRequest(nonce = nonce)
        val handshakeResponse = postJson(endpoints.handshakeUrl, handshakeRequest)
        return when (val status = handshakeResponse.optString("status").trim()) {
            "allowed" -> {
                val sessionToken = handshakeResponse.optString("sessionToken").trim()
                if (sessionToken.isEmpty()) {
                    throw IOException("Invalid response from host")
                }
                HostAuthorizationResult(
                    websocketUrl = endpoints.websocketUrl,
                    headers = mapOf("Authorization" to "Bearer $sessionToken"),
                    fingerprint = handshakeResponse.optJSONObject("device")?.optString("fingerprint")?.trim()?.ifEmpty { null },
                )
            }

            "blocked" -> throw HostBlockedException(handshakeResponse.optString("message").ifBlank { "This device is blocked on the host" })
            "pending_approval" -> throw HostApprovalRequiredException(handshakeResponse.optString("message").ifBlank { "Waiting for approval on the host" })
            "invalid" -> throw IOException(handshakeResponse.optString("message").ifBlank { "Host handshake failed" })
            else -> throw IOException("Unexpected host handshake status: $status")
        }
    }

    private fun postJson(
        url: URL,
        body: JSONObject,
    ): JSONObject {
        val connection = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doInput = true
            doOutput = true
            connectTimeout = 10_000
            readTimeout = 10_000
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "application/json")
        }
        return try {
            connection.outputStream.use { stream ->
                stream.write(body.toString().toByteArray(StandardCharsets.UTF_8))
            }
            val statusCode = connection.responseCode
            val input =
                if (statusCode in 200..299) {
                    connection.inputStream
                } else {
                    connection.errorStream
                }
            val responseText = input?.bufferedReader(StandardCharsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (statusCode !in 200..299) {
                throw IOException(responseText.ifBlank { "Host request failed with HTTP $statusCode" })
            }
            JSONObject(responseText)
        } finally {
            connection.disconnect()
        }
    }
}

internal class HostDeviceIdentityStore(
    context: Context,
) {
    internal companion object {
        fun signedMessage(
            publicKey: String,
            nonce: String,
            deviceName: String,
            platform: String,
            appInstallID: String,
            appVersion: String,
        ): String =
            listOf(
                "publicKey=$publicKey",
                "nonce=$nonce",
                "deviceName=$deviceName",
                "platform=$platform",
                "appInstallID=$appInstallID",
                "appVersion=$appVersion",
            ).joinToString(separator = "\n")

        fun rawEd25519PublicKey(encoded: ByteArray): String {
            require(encoded.size >= 32) { "Invalid Ed25519 public key encoding" }
            val raw = encoded.copyOfRange(encoded.size - 32, encoded.size)
            return Base64.encodeToString(raw, Base64.NO_WRAP)
        }

        fun sign(
            identity: HostDeviceIdentity,
            nonce: String,
        ): String {
            val keyFactory = KeyFactory.getInstance("Ed25519")
            val privateKey =
                keyFactory.generatePrivate(
                    PKCS8EncodedKeySpec(Base64.decode(identity.privateKeyPkcs8, Base64.DEFAULT)),
                )
            return sign(privateKey = privateKey, identity = identity, nonce = nonce)
        }

        private fun sign(
            privateKey: PrivateKey,
            identity: HostDeviceIdentity,
            nonce: String,
        ): String {
            val signature = Signature.getInstance("Ed25519")
            signature.initSign(privateKey)
            signature.update(
                signedMessage(
                    publicKey = identity.publicKey,
                    nonce = nonce,
                    deviceName = identity.deviceName,
                    platform = identity.platform,
                    appInstallID = identity.installId,
                    appVersion = identity.appVersion,
                ).toByteArray(StandardCharsets.UTF_8),
            )
            return Base64.encodeToString(signature.sign(), Base64.NO_WRAP)
        }

        private const val KEY_PRIVATE_KEY = "host_identity_private_key_pkcs8"
        private const val KEY_PUBLIC_KEY = "host_identity_public_key_raw"
        private const val KEY_INSTALL_ID = "host_identity_install_id"
    }

    private val prefs: SharedPreferences =
        runCatching {
            val masterKey =
                MasterKey.Builder(context)
                    .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                    .build()
            EncryptedSharedPreferences.create(
                context,
                "litter_host_identity_secure",
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
            )
        }.getOrElse {
            context.getSharedPreferences("litter_host_identity", Context.MODE_PRIVATE)
        }

    fun identity(): HostDeviceIdentity {
        val privateKeyPkcs8 = prefs.getString(KEY_PRIVATE_KEY, null)?.trim().orEmpty()
        val publicKeyRaw = prefs.getString(KEY_PUBLIC_KEY, null)?.trim().orEmpty()
        val installId = prefs.getString(KEY_INSTALL_ID, null)?.trim().orEmpty()
        if (privateKeyPkcs8.isNotEmpty() && publicKeyRaw.isNotEmpty() && installId.isNotEmpty()) {
            return HostDeviceIdentity(
                installId = installId,
                deviceName = deviceName(),
                platform = "android",
                appVersion = appVersion(),
                publicKey = publicKeyRaw,
                privateKeyPkcs8 = privateKeyPkcs8,
            )
        }

        val generator = KeyPairGenerator.getInstance("Ed25519")
        val pair = generator.generateKeyPair()
        val generatedInstallId = UUID.randomUUID().toString().lowercase()
        val rawPublic = rawEd25519PublicKey(pair.public.encoded)
        val privatePkcs8 = Base64.encodeToString(pair.private.encoded, Base64.NO_WRAP)
        prefs.edit()
            .putString(KEY_PRIVATE_KEY, privatePkcs8)
            .putString(KEY_PUBLIC_KEY, rawPublic)
            .putString(KEY_INSTALL_ID, generatedInstallId)
            .apply()
        return HostDeviceIdentity(
            installId = generatedInstallId,
            deviceName = deviceName(),
            platform = "android",
            appVersion = appVersion(),
            publicKey = rawPublic,
            privateKeyPkcs8 = privatePkcs8,
        )
    }

    fun signedHandshakeRequest(nonce: String): JSONObject {
        val identity = identity()
        val signature = sign(identity = identity, nonce = nonce)
        return JSONObject()
            .put("publicKey", identity.publicKey)
            .put("nonce", nonce)
            .put("deviceName", identity.deviceName)
            .put("platform", identity.platform)
            .put("appInstallID", identity.installId)
            .put("appVersion", identity.appVersion)
            .put("signature", signature)
    }

    internal fun sign(
        identity: HostDeviceIdentity,
        nonce: String,
    ): String = Companion.sign(identity = identity, nonce = nonce)

    private fun deviceName(): String = listOfNotNull(Build.MANUFACTURER, Build.MODEL).joinToString(separator = " ").trim().ifEmpty { "Android Device" }

    private fun appVersion(): String = BuildConfig.VERSION_NAME.ifBlank { "unknown" }
}

internal data class HostDeviceIdentity(
    val installId: String,
    val deviceName: String,
    val platform: String,
    val appVersion: String,
    val publicKey: String,
    val privateKeyPkcs8: String,
)

internal data class HostBridgeEndpoints(
    val challengeUrl: URL,
    val handshakeUrl: URL,
    val websocketUrl: String,
) {
    companion object {
        fun fromWebSocketUrl(serverUrl: String): HostBridgeEndpoints {
            val uri = URI(serverUrl)
            val scheme =
                when (uri.scheme?.lowercase()) {
                    "wss" -> "https"
                    else -> "http"
                }
            val websocketPath = "/ws"
            val portPart = if (uri.port > 0) ":${uri.port}" else ""
            val host = uri.host ?: throw IllegalArgumentException("Invalid host server URL")
            val bracketedHost = if (host.contains(':') && !host.startsWith("[")) "[$host]" else host
            return HostBridgeEndpoints(
                challengeUrl = URL("$scheme://$bracketedHost$portPart/v1/challenge"),
                handshakeUrl = URL("$scheme://$bracketedHost$portPart/v1/handshake"),
                websocketUrl = "${uri.scheme ?: "ws"}://$bracketedHost$portPart$websocketPath",
            )
        }
    }
}
