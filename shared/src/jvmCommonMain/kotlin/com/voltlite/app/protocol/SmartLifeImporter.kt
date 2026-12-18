package com.voltlite.app.protocol

import androidx.compose.runtime.Immutable
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.protocol.TuyaCrypto.toHexString
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import java.net.URLEncoder
import java.util.Base64
import java.util.UUID

@Serializable
data class SmartLifeTokenInfo(
    val endpoint: String,
    val uid: String,
    val accessToken: String,
    val refreshToken: String,
    val expireTimeMs: Long
)

@Immutable
data class SmartLifeImportedDevice(
    val id: String,
    val name: String,
    val localKey: String,
    val category: String,
    val roomName: String,
    val channels: List<ChannelConfig>,
    val lanIp: String = ""
)

@Immutable
data class SmartLifeHome(
    val homeId: Long,
    val name: String
)

@Immutable
data class SmartLifePairingToken(
    val region: String,
    val token: String,
    val secret: String,
    val homeId: Long
) {
    val compositeToken: String
        get() = "$region$token$secret"
}

@Immutable
data class DeviceLocalStrategy(
    val shutterControlDp: Int = 1,
    val shutterOpenValue: String = "open",
    val shutterCloseValue: String = "close",
    val shutterStopValue: String = "stop",
    val shutterSupportsPosition: Boolean = true
)

object SmartLifeImporter {

    const val LOGIN_HOST = "https://apigw.iotbing.com"
    const val CLIENT_ID = "HA_3y9q4ak7g4ephrvke"
    const val SCHEMA = "haauthorize"

    private const val HTTP_TIMEOUT_MS = 8_000
    private const val TOKEN_REFRESH_MARGIN_MS = 60_000L
    private const val DEFAULT_TOKEN_TTL_SEC = 3_600L
    private const val MILLIS_PER_SECOND = 1_000L
    private const val GCM_NONCE_LEN = 12
    private const val SECRET_HEX_LEN = 16
    private const val POWER_STRIP_MIN_CHANNELS = 3

    private val NONCE_BYTES = "ABCDEFGHJKMNPQRSTWXYZabcdefhijkmnprstwxyz2345678".toByteArray(Charsets.US_ASCII)
    private val ORDERED_SIGN_KEYS = arrayOf("X-appKey", "X-requestId", "X-sid", "X-time", "X-token")
    private val BASE64_ENCODER = Base64.getEncoder()
    private val BASE64_DECODER = Base64.getDecoder()

    suspend fun requestQrToken(userCode: String): Result<String> = withContext(Dispatchers.IO) {
        runCatching {
            val encodedUser = encodeQueryParam(userCode.trim())
            val url = "$LOGIN_HOST/v1.0/m/life/home-assistant/qrcode/tokens?clientid=$CLIENT_ID&usercode=$encodedUser&schema=$SCHEMA"
            val body = TuyaTransport.executeHttpRequest("POST", url, emptyMap(), body = "", timeoutMs = HTTP_TIMEOUT_MS)
            val root = TuyaJsonCodec.requireApiSuccess(body, "Impossible de générer le QR Code")
            root["result"]?.jsonObject?.get("qrcode")?.jsonPrimitive?.content
                ?: error("Token QR manquant dans la réponse")
        }
    }

    suspend fun pollLoginResult(qrcode: String, userCode: String): Result<SmartLifeTokenInfo?> =
        withContext(Dispatchers.IO) {
            runCatching {
                val encodedUser = encodeQueryParam(userCode.trim())
                val url = "$LOGIN_HOST/v1.0/m/life/home-assistant/qrcode/tokens/$qrcode?clientid=$CLIENT_ID&usercode=$encodedUser"
                val body = TuyaTransport.executeHttpRequest("GET", url, emptyMap(), timeoutMs = HTTP_TIMEOUT_MS)
                val root = SharedProtocolJson.parseToJsonElement(body).jsonObject
                if (root["success"]?.jsonPrimitive?.booleanOrNull != true) return@runCatching null
                val res = root["result"]?.jsonObject ?: error("Résultat vide")
                val nowMs = root["t"]?.jsonPrimitive?.longOrNull ?: System.currentTimeMillis()
                val expireSec = res["expire_time"]?.jsonPrimitive?.longOrNull ?: DEFAULT_TOKEN_TTL_SEC
                SmartLifeTokenInfo(
                    endpoint = res["endpoint"]?.jsonPrimitive?.content ?: LOGIN_HOST,
                    uid = res["uid"]?.jsonPrimitive?.content.orEmpty(),
                    accessToken = res["access_token"]?.jsonPrimitive?.content ?: error("access_token manquant"),
                    refreshToken = res["refresh_token"]?.jsonPrimitive?.content ?: error("refresh_token manquant"),
                    expireTimeMs = nowMs + expireSec * MILLIS_PER_SECOND
                )
            }
        }

    suspend fun refreshTokenIfNeeded(
        tokenInfo: SmartLifeTokenInfo,
        onTokenUpdated: (SmartLifeTokenInfo) -> Unit
    ): SmartLifeTokenInfo {
        if (tokenInfo.expireTimeMs - TOKEN_REFRESH_MARGIN_MS > System.currentTimeMillis()) {
            return tokenInfo
        }
        return withContext(Dispatchers.IO) {
            runCatching {
                val resp = customerRequest(tokenInfo, "GET", "/v1.0/m/token/${tokenInfo.refreshToken}")
                val res = resp["result"]?.jsonObject ?: return@withContext tokenInfo
                val expireSec = res["expireTime"]?.jsonPrimitive?.longOrNull ?: DEFAULT_TOKEN_TTL_SEC
                val updated = SmartLifeTokenInfo(
                    endpoint = tokenInfo.endpoint,
                    uid = res["uid"]?.jsonPrimitive?.content ?: tokenInfo.uid,
                    accessToken = res["accessToken"]?.jsonPrimitive?.content ?: tokenInfo.accessToken,
                    refreshToken = res["refreshToken"]?.jsonPrimitive?.content ?: tokenInfo.refreshToken,
                    expireTimeMs = System.currentTimeMillis() + expireSec * MILLIS_PER_SECOND
                )
                onTokenUpdated(updated)
                updated
            }.getOrDefault(tokenInfo)
        }
    }

    suspend fun fetchHomes(tokenInfo: SmartLifeTokenInfo): List<SmartLifeHome> =
        withContext(Dispatchers.IO) {
            val homesResp = customerRequest(tokenInfo, "GET", "/v1.0/m/life/users/homes")
            val homesArray = homesResp["result"]?.jsonArray ?: return@withContext emptyList()
            buildList(homesArray.size) {
                for (homeElem in homesArray) {
                    val homeObj = homeElem.jsonObject
                    val homeId = homeObj["ownerId"]?.jsonPrimitive?.longOrNull
                        ?: homeObj["ownerId"]?.jsonPrimitive?.content?.toLongOrNull()
                        ?: homeObj["groupId"]?.jsonPrimitive?.longOrNull
                        ?: homeObj["homeId"]?.jsonPrimitive?.longOrNull
                        ?: continue
                    val homeName = homeObj["name"]?.jsonPrimitive?.content
                        ?.takeIf { it.isNotBlank() }
                        ?: "Maison"
                    add(SmartLifeHome(homeId = homeId, name = homeName))
                }
            }
        }

    suspend fun createPairingToken(
        tokenInfo: SmartLifeTokenInfo,
        homeId: Long
    ): SmartLifePairingToken = withContext(Dispatchers.IO) {
        val fallbackRegion = inferRegionFromEndpoint(tokenInfo.endpoint)
        val homeIdBody = buildJsonObject {
            put("homeId", JsonPrimitive(homeId))
            put("gid", JsonPrimitive(homeId))
        }.toString()
        val homeIdParams = buildJsonObject {
            put("homeId", JsonPrimitive(homeId.toString()))
        }.toString()

        val attempts: List<() -> JsonObject> = listOf(
            {
                customerRequest(
                    tokenInfo = tokenInfo,
                    method = "POST",
                    path = "/v1.0/m/life/devices/pairing/token",
                    bodyJson = homeIdBody
                )
            },
            {
                customerRequest(
                    tokenInfo = tokenInfo,
                    method = "POST",
                    path = "/v1.0/m/life/ha/home/pairing/token",
                    bodyJson = homeIdBody
                )
            },
            {
                customerRequest(
                    tokenInfo = tokenInfo,
                    method = "GET",
                    path = "/v1.0/m/life/devices/pairing/token",
                    paramsJson = homeIdParams
                )
            }
        )

        var lastError: Throwable? = null
        for (attempt in attempts) {
            val resp = runCatching { attempt() }
            if (resp.isSuccess) {
                val resultObj = resp.getOrNull()?.get("result") as? JsonObject
                if (resultObj != null) {
                    parsePairingTokenResult(resultObj, homeId, fallbackRegion)?.let { return@withContext it }
                }
            } else {
                lastError = resp.exceptionOrNull()
            }
        }

        val detail = lastError?.message?.takeIf { it.isNotBlank() }
        val message = if (detail != null) {
            "Impossible de générer un jeton d'appairage Smart Life ($detail). Utilisez le mode « Jeton manuel / Mode local » ou vérifiez votre connexion Smart Life."
        } else {
            "Impossible de générer un jeton d'appairage Smart Life. Utilisez le mode « Jeton manuel / Mode local » ou reconnectez votre compte."
        }
        throw IllegalStateException(message, lastError)
    }

    suspend fun pollActivatedDevices(
        tokenInfo: SmartLifeTokenInfo,
        token: String,
        existingDeviceIds: Set<String>,
        homeId: Long
    ): List<SmartLifeImportedDevice> = withContext(Dispatchers.IO) {
        val cleanToken = token.trim()
        val tokenEndpointDevices = if (cleanToken.isNotEmpty()) {
            runCatching {
                val resp = customerRequest(
                    tokenInfo = tokenInfo,
                    method = "GET",
                    path = "/v1.0/m/life/devices/pairing/tokens/$cleanToken",
                    paramsJson = buildJsonObject {
                        put("homeId", JsonPrimitive(homeId.toString()))
                    }.toString()
                )
                val result = resp["result"]
                val devArray = when (result) {
                    is JsonArray -> result
                    is JsonObject -> result["successDevices"]?.jsonArray
                        ?: result["devices"]?.jsonArray
                    else -> null
                }
                devArray?.mapNotNull { elem ->
                    (elem as? JsonObject)?.let { parseImportedDevice(it, homeName = "Maison") }
                }.orEmpty()
            }.getOrDefault(emptyList())
        } else {
            emptyList()
        }

        val freshFromToken = tokenEndpointDevices.filter {
            it.id !in existingDeviceIds && it.localKey.isNotBlank()
        }
        if (freshFromToken.isNotEmpty()) {
            return@withContext freshFromToken
        }

        val allDevices = fetchAllDevices(tokenInfo).getOrDefault(emptyList())
        val diffDevices = allDevices.filter { it.id !in existingDeviceIds }
        if (diffDevices.isNotEmpty()) {
            return@withContext diffDevices
        }

        tokenEndpointDevices.filter { it.id !in existingDeviceIds }
    }

    suspend fun fetchAllDevices(tokenInfo: SmartLifeTokenInfo): Result<List<SmartLifeImportedDevice>> =
        withContext(Dispatchers.IO) {
            runCatching {
                val homesResp = customerRequest(tokenInfo, "GET", "/v1.0/m/life/users/homes")
                val homesArray = homesResp["result"]?.jsonArray ?: error("Aucun foyer trouvé")
                val allDevices = mutableListOf<SmartLifeImportedDevice>()
                for (homeElem in homesArray) {
                    val homeObj = homeElem.jsonObject
                    val ownerId = homeObj["ownerId"]?.jsonPrimitive?.content ?: continue
                    val homeName = homeObj["name"]?.jsonPrimitive?.content ?: "Maison"
                    val devResp = customerRequest(
                        tokenInfo = tokenInfo,
                        method = "GET",
                        path = "/v1.0/m/life/ha/home/devices",
                        paramsJson = buildJsonObject { put("homeId", JsonPrimitive(ownerId)) }.toString()
                    )
                    val devArray = devResp["result"]?.jsonArray ?: continue
                    for (devElem in devArray) {
                        parseImportedDevice(devElem.jsonObject, homeName)?.let { allDevices += it }
                    }
                }
                allDevices
            }
        }

    private fun parseImportedDevice(d: JsonObject, homeName: String): SmartLifeImportedDevice? {
        val id = d["id"]?.jsonPrimitive?.content
            ?: d["devId"]?.jsonPrimitive?.content
            ?: return null
        val rawIp = d["ip"]?.jsonPrimitive?.content.orEmpty()
        return SmartLifeImportedDevice(
            id = id,
            name = d["name"]?.jsonPrimitive?.content ?: "Appareil Tuya",
            localKey = d["local_key"]?.jsonPrimitive?.content
                ?: d["localKey"]?.jsonPrimitive?.content
                ?: "",
            category = d["category"]?.jsonPrimitive?.content ?: "cz",
            roomName = homeName,
            channels = parseChannelsFromStatus(d["status"]?.jsonArray),
            lanIp = if (TuyaTransport.isPrivateLanIp(rawIp)) rawIp else ""
        )
    }

    internal fun parsePairingTokenResult(
        result: JsonObject,
        homeId: Long,
        fallbackRegion: String
    ): SmartLifePairingToken? {
        val token = result["token"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() } ?: return null
        val secret = result["secret"]?.jsonPrimitive?.content.orEmpty()
        val region = result["region"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() }
            ?: fallbackRegion
        return SmartLifePairingToken(
            region = region,
            token = token,
            secret = secret,
            homeId = homeId
        )
    }

    internal fun inferRegionFromEndpoint(endpoint: String): String {
        val lower = endpoint.lowercase()
        return when {
            "tuyaeu" in lower || "-eu" in lower || "-we" in lower || "eu." in lower -> "EU"
            "tuyaus" in lower || "-us" in lower || "-az" in lower || "us." in lower -> "AZ"
            "tuyain" in lower || "-in" in lower || "in." in lower -> "IN"
            "tuyacn" in lower || "-cn" in lower || "-ay" in lower || "cn." in lower -> "AY"
            else -> "EU"
        }
    }

    suspend fun fetchDeviceStatus(
        tokenInfo: SmartLifeTokenInfo,
        deviceId: String
    ): Result<Map<String, JsonPrimitive>> = withContext(Dispatchers.IO) {
        runCatching {
            val resp = customerRequest(
                tokenInfo = tokenInfo,
                method = "GET",
                path = "/v1.0/m/life/ha/devices/detail",
                paramsJson = buildJsonObject { put("devIds", JsonPrimitive(deviceId)) }.toString()
            )
            val dev = resp["result"]?.jsonArray?.firstOrNull()?.jsonObject ?: error("Appareil introuvable")
            val statusArr = dev["status"]?.jsonArray ?: return@runCatching emptyMap()
            buildMap(statusArr.size) {
                for (elem in statusArr) {
                    val obj = elem.jsonObject
                    val code = obj["code"]?.jsonPrimitive?.content ?: continue
                    val value = obj["value"] as? JsonPrimitive ?: continue
                    put(code, value)
                }
            }
        }
    }

    suspend fun sendDeviceCommands(
        tokenInfo: SmartLifeTokenInfo,
        deviceId: String,
        commands: List<Pair<String, JsonPrimitive>>
    ): Result<Unit> = withContext(Dispatchers.IO) {
        runCatching {
            val cmdsJson = JsonArray(
                commands.map { (code, value) ->
                    buildJsonObject {
                        put("code", JsonPrimitive(code))
                        put("value", value)
                    }
                }
            )
            customerRequest(
                tokenInfo = tokenInfo,
                method = "POST",
                path = "/v1.1/m/thing/$deviceId/commands",
                bodyJson = buildJsonObject { put("commands", cmdsJson) }.toString()
            )
            Unit
        }
    }

    suspend fun fetchLocalStrategy(
        tokenInfo: SmartLifeTokenInfo,
        deviceId: String
    ): Result<DeviceLocalStrategy> = withContext(Dispatchers.IO) {
        runCatching {
            val resp = customerRequest(tokenInfo, "GET", "/v1.0/m/life/devices/$deviceId/status")
            val result = resp["result"]?.jsonObject ?: error("Stratégie vide")
            val dtos = result["dpStatusRelationDTOS"]?.jsonArray ?: return@runCatching DeviceLocalStrategy()

            var controlDp = 1
            var openVal = "open"
            var closeVal = "close"
            var stopVal = "stop"
            var supportsPosition = false

            for (elem in dtos) {
                val obj = elem.jsonObject
                val statusCode = obj["statusCode"]?.jsonPrimitive?.content.orEmpty()
                val dpId = obj["dpId"]?.jsonPrimitive?.content?.toIntOrNull()
                if (statusCode == "percent_control" || statusCode == "percent_state") {
                    supportsPosition = true
                }
                if (statusCode == "control" && dpId != null) {
                    controlDp = dpId
                    obj["enumMappingMap"]?.jsonObject?.forEach { (rawDpVal, mappingElem) ->
                        when (mappingElem.jsonObject["value"]?.jsonPrimitive?.content?.lowercase()) {
                            "open" -> openVal = rawDpVal
                            "close" -> closeVal = rawDpVal
                            "stop" -> stopVal = rawDpVal
                        }
                    }
                }
            }

            DeviceLocalStrategy(
                shutterControlDp = controlDp,
                shutterOpenValue = openVal,
                shutterCloseValue = closeVal,
                shutterStopValue = stopVal,
                shutterSupportsPosition = supportsPosition
            )
        }
    }

    internal fun parseChannelsFromStatus(statusArray: JsonArray?): List<ChannelConfig> {
        val list = mutableListOf<ChannelConfig>()
        statusArray?.forEach { stElem ->
            val code = stElem.jsonObject["code"]?.jsonPrimitive?.content ?: return@forEach
            when {
                code == "switch" || code == "switch_1" || code == "switch_led" -> {
                    if (list.none { it.dpId == 1 }) {
                        list += ChannelConfig(dpId = 1, name = "Principal", commandCode = code)
                    }
                }
                code.startsWith("switch_") -> {
                    val idx = code.removePrefix("switch_").toIntOrNull()
                    if (idx != null && list.none { it.dpId == idx }) {
                        list += ChannelConfig(dpId = idx, name = "Canal $idx", commandCode = code)
                    }
                }
            }
        }
        return list.sortedBy { it.dpId }.ifEmpty {
            listOf(ChannelConfig(dpId = 1, name = "Principal", commandCode = "switch_1"))
        }
    }

    private fun customerRequest(
        tokenInfo: SmartLifeTokenInfo,
        method: String,
        path: String,
        paramsJson: String? = null,
        bodyJson: String? = null
    ): JsonObject {
        val rid = UUID.randomUUID().toString()
        val hashKey = TuyaCrypto.md5((rid + tokenInfo.refreshToken).toByteArray(Charsets.UTF_8)).toHexString()
        val secret = generateSecret(rid, hashKey)

        val queryEncdata = if (!paramsJson.isNullOrEmpty()) aesGcmEncrypt(paramsJson, secret) else ""
        val url = if (queryEncdata.isNotEmpty()) {
            "${tokenInfo.endpoint}$path?encdata=${encodeQueryParam(queryEncdata)}"
        } else {
            "${tokenInfo.endpoint}$path"
        }

        val bodyEncdata = if (!bodyJson.isNullOrEmpty()) aesGcmEncrypt(bodyJson, secret) else ""
        val httpBody = if (bodyEncdata.isNotEmpty()) """{"encdata":"$bodyEncdata"}""" else null

        val headers = linkedMapOf(
            "X-appKey" to CLIENT_ID,
            "X-requestId" to rid,
            "X-sid" to "",
            "X-time" to System.currentTimeMillis().toString(),
            "X-token" to tokenInfo.accessToken
        )
        headers["X-sign"] = restfulSign(hashKey, queryEncdata, bodyEncdata, headers)

        val rawBody = TuyaTransport.executeHttpRequest(method, url, headers, httpBody, HTTP_TIMEOUT_MS)
        val root = TuyaJsonCodec.requireApiSuccess(rawBody, "Erreur API Tuya / Smart Life")
        val rawResult = root["result"] ?: return buildJsonObject { put("success", JsonPrimitive(true)) }
        val encPrim = (rawResult as? JsonPrimitive)?.takeIf { it.isString }?.content
        val resolvedResult = if (encPrim.isNullOrEmpty()) {
            rawResult
        } else {
            SharedProtocolJson.parseToJsonElement(aesGcmDecrypt(encPrim, secret))
        }
        return buildJsonObject {
            put("success", JsonPrimitive(true))
            put("result", resolvedResult)
        }
    }

    internal fun generateSecret(rid: String, hashKey: String): String =
        TuyaCrypto.hmacSha256(
            hashKey.toByteArray(Charsets.UTF_8),
            rid.toByteArray(Charsets.UTF_8)
        ).toHexString().substring(0, SECRET_HEX_LEN)

    internal fun aesGcmEncrypt(rawJson: String, secret: String): String {
        val rng = TuyaCrypto.secureRandom
        val nonceBytes = ByteArray(GCM_NONCE_LEN) { NONCE_BYTES[rng.nextInt(NONCE_BYTES.size)] }
        val encrypted = TuyaCrypto.aesGcmEncrypt(
            plain = rawJson.toByteArray(Charsets.UTF_8),
            key = secret.toByteArray(Charsets.UTF_8),
            iv = nonceBytes
        )
        return BASE64_ENCODER.encodeToString(nonceBytes) + BASE64_ENCODER.encodeToString(encrypted)
    }

    internal fun aesGcmDecrypt(cipherBase64: String, secret: String): String {
        val decoded = BASE64_DECODER.decode(cipherBase64)
        require(decoded.size > GCM_NONCE_LEN) { "Charge AES-GCM invalide" }
        val plain = TuyaCrypto.aesGcmDecrypt(
            cipherAndTag = decoded,
            offset = GCM_NONCE_LEN,
            length = decoded.size - GCM_NONCE_LEN,
            keySpec = TuyaCrypto.createAesKey(secret.toByteArray(Charsets.UTF_8)),
            iv = decoded,
            ivOffset = 0,
            ivLength = GCM_NONCE_LEN
        )
        return String(plain, Charsets.UTF_8)
    }

    internal fun restfulSign(
        hashKey: String,
        queryEncdata: String,
        bodyEncdata: String,
        headers: Map<String, String>
    ): String {
        val signStr = buildString(128 + queryEncdata.length + bodyEncdata.length) {
            var hasHeader = false
            for (key in ORDERED_SIGN_KEYS) {
                val value = headers[key]
                if (!value.isNullOrEmpty()) {
                    if (hasHeader) append("||") else hasHeader = true
                    append(key).append('=').append(value)
                }
            }
            append(queryEncdata)
            append(bodyEncdata)
        }
        return TuyaCrypto.hmacSha256(
            signStr.toByteArray(Charsets.UTF_8),
            hashKey.toByteArray(Charsets.UTF_8)
        ).toHexString()
    }

    fun mapCategoryToDeviceType(category: String, switchChannels: List<Int>): DeviceType =
        when (category.lowercase()) {
            "cl", "clkg", "mc" -> DeviceType.ROLLER_SHUTTER
            "pc" -> DeviceType.POWER_STRIP
            "kg", "tdq" -> if (switchChannels.size >= POWER_STRIP_MIN_CHANNELS) {
                DeviceType.POWER_STRIP
            } else {
                DeviceType.WALL_SWITCH
            }
            else -> if (switchChannels.size >= POWER_STRIP_MIN_CHANNELS) {
                DeviceType.POWER_STRIP
            } else {
                DeviceType.SMART_PLUG
            }
        }

    // Keep String charset overload for minSdk 28 compatibility (Charset overload is API 33+).
    private fun encodeQueryParam(raw: String): String = URLEncoder.encode(raw, "UTF-8")
}
