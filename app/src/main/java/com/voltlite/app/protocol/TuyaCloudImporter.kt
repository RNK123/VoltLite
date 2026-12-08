package com.voltlite.app.protocol

import androidx.compose.runtime.Immutable
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.protocol.TuyaCrypto.toHexString
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

enum class TuyaCloudRegion(val label: String, val baseUrl: String) {
    EU("Europe (EU)", "https://openapi.tuyaeu.com"),
    US("Amériques (US)", "https://openapi.tuyaus.com"),
    CN("Chine (CN)", "https://openapi.tuyacn.com"),
    IN("Inde (IN)", "https://openapi.tuyain.com")
}

@Immutable
data class ImportedTuyaDeviceInfo(
    val deviceId: String,
    val name: String,
    val localKey: String,
    val category: String,
    val channels: List<ChannelConfig> = emptyList()
)

object TuyaCloudImporter {

    private const val HTTP_TIMEOUT_MS = 5_000
    private const val SIGN_METHOD = "HMAC-SHA256"
    private const val TOKEN_PATH = "/v1.0/token?grant_type=1"
    private const val EMPTY_BODY_SHA256 =
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    private val EMPTY_BYTES = ByteArray(0)

    fun buildSignString(
        method: String,
        pathWithQuery: String,
        body: ByteArray = EMPTY_BYTES
    ): String {
        val contentSha256 = if (body.isEmpty()) EMPTY_BODY_SHA256 else TuyaCrypto.sha256Hex(body)
        return "$method\n$contentSha256\n\n$pathWithQuery"
    }

    fun computeSignature(
        accessId: String,
        accessSecret: String,
        timestampMs: String,
        accessToken: String?,
        method: String,
        pathWithQuery: String
    ): String {
        val signStr = buildSignString(method, pathWithQuery)
        val payload = if (accessToken.isNullOrEmpty()) {
            accessId + timestampMs + signStr
        } else {
            accessId + accessToken + timestampMs + signStr
        }
        return TuyaCrypto.hmacSha256(
            payload.toByteArray(Charsets.UTF_8),
            accessSecret.toByteArray(Charsets.UTF_8)
        ).toHexString().uppercase()
    }

    suspend fun fetchDeviceInfo(
        region: TuyaCloudRegion,
        accessId: String,
        accessSecret: String,
        deviceId: String
    ): Result<ImportedTuyaDeviceInfo> = withContext(Dispatchers.IO) {
        runCatching {
            val tokenBody = TuyaTransport.executeHttpRequest(
                method = "GET",
                urlStr = "${region.baseUrl}$TOKEN_PATH",
                headers = signedGetHeaders(accessId, accessSecret, TOKEN_PATH, accessToken = null),
                timeoutMs = HTTP_TIMEOUT_MS
            )
            val tokenJson = TuyaJsonCodec.requireApiSuccess(tokenBody, "Erreur d'authentification Tuya")
            val accessToken = tokenJson["result"]?.jsonObject?.get("access_token")?.jsonPrimitive?.content
                ?: error("Token Tuya manquant")

            val devPath = "/v1.0/devices/$deviceId"
            val devBody = TuyaTransport.executeHttpRequest(
                method = "GET",
                urlStr = "${region.baseUrl}$devPath",
                headers = signedGetHeaders(accessId, accessSecret, devPath, accessToken = accessToken),
                timeoutMs = HTTP_TIMEOUT_MS
            )
            parseDeviceInfoResponse(deviceId, devBody)
        }
    }

    internal fun parseDeviceInfoResponse(deviceId: String, rawBody: String): ImportedTuyaDeviceInfo {
        val devJson = TuyaJsonCodec.requireApiSuccess(rawBody, "Appareil introuvable")
        val result = devJson["result"]?.jsonObject ?: error("Réponse Tuya vide")
        return ImportedTuyaDeviceInfo(
            deviceId = deviceId,
            name = result["name"]?.jsonPrimitive?.content ?: "Appareil Tuya",
            localKey = result["local_key"]?.jsonPrimitive?.content ?: error("local_key absente"),
            category = result["category"]?.jsonPrimitive?.content.orEmpty(),
            channels = SmartLifeImporter.parseChannelsFromStatus(result["status"]?.jsonArray)
        )
    }

    private fun signedGetHeaders(
        accessId: String,
        accessSecret: String,
        pathWithQuery: String,
        accessToken: String?
    ): Map<String, String> {
        val ts = System.currentTimeMillis().toString()
        val sign = computeSignature(accessId, accessSecret, ts, accessToken, "GET", pathWithQuery)
        return buildMap(5) {
            put("client_id", accessId)
            if (!accessToken.isNullOrEmpty()) put("access_token", accessToken)
            put("sign", sign)
            put("t", ts)
            put("sign_method", SIGN_METHOD)
        }
    }
}
