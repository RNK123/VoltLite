package com.voltlite.app.protocol

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

internal val SharedProtocolJson = Json { ignoreUnknownKeys = true }

internal data class ParsedTuyaResponse(
    val devId: String?,
    val dps: Map<Int, JsonPrimitive>
)

/**
 * Compact, allocation-light JSON builders and single-pass parsers for Tuya LAN & cloud payloads.
 */
internal object TuyaJsonCodec {

    private const val ASCII_SPACE = 0x20
    private const val OPEN_BRACE = '{'.code.toByte()

    fun trimAsciiJson(buf: ByteArray, start: Int, end: Int): String? {
        var s = start
        var e = end
        while (s < e && (buf[s].toInt() and 0xFF) <= ASCII_SPACE) s++
        while (e > s && (buf[e - 1].toInt() and 0xFF) <= ASCII_SPACE) e--
        if (s >= e || buf[s] != OPEN_BRACE) return null
        return String(buf, s, e - s, Charsets.UTF_8)
    }

    fun extractDevId(jsonText: String): String? = runCatching {
        SharedProtocolJson.parseToJsonElement(jsonText).jsonObject["devId"]?.jsonPrimitive?.content
    }.getOrNull()

    fun parseResponse(jsonText: String): ParsedTuyaResponse = runCatching {
        val root = SharedProtocolJson.parseToJsonElement(jsonText).jsonObject
        val devId = root["devId"]?.jsonPrimitive?.content
        val dpsObj = root["dps"]?.jsonObject
            ?: root["data"]?.jsonObject?.get("dps")?.jsonObject
        val dps = if (dpsObj.isNullOrEmpty()) {
            emptyMap()
        } else {
            LinkedHashMap<Int, JsonPrimitive>(dpsObj.size * 2).apply {
                for ((k, v) in dpsObj) {
                    val dpId = k.toIntOrNull() ?: continue
                    if (v is JsonPrimitive) put(dpId, v)
                }
            }
        }
        ParsedTuyaResponse(devId, dps)
    }.getOrElse {
        ParsedTuyaResponse(null, emptyMap())
    }

    fun requireApiSuccess(rawBody: String, defaultError: String): JsonObject {
        val root = SharedProtocolJson.parseToJsonElement(rawBody).jsonObject
        if (root["success"]?.jsonPrimitive?.booleanOrNull != true) {
            error(root["msg"]?.jsonPrimitive?.content ?: defaultError)
        }
        return root
    }

    fun buildControlJson(
        deviceId: String,
        dps: Map<String, JsonElement>,
        timestampSec: Long,
        isV34: Boolean
    ): String = buildControlJsonBody(deviceId, timestampSec, isV34, dps.size) {
        var first = true
        for ((k, v) in dps) {
            if (!first) append(',') else first = false
            appendJsonString(k)
            append(':').append(v.toString())
        }
    }

    fun buildControlJsonIntKeys(
        deviceId: String,
        dps: Map<Int, JsonPrimitive>,
        timestampSec: Long,
        isV34: Boolean
    ): String = buildControlJsonBody(deviceId, timestampSec, isV34, dps.size) {
        var first = true
        for ((k, v) in dps) {
            if (!first) append(',') else first = false
            append('"').append(k).append("""":""").append(v.toString())
        }
    }

    fun buildQueryJson(deviceId: String, timestampSec: Long): String =
        buildString(48 + deviceId.length * 3) {
            append("""{"gwId":""")
            appendJsonString(deviceId)
            append(""","devId":""")
            appendJsonString(deviceId)
            append(""","uid":""")
            appendJsonString(deviceId)
            append(""","t":"""").append(timestampSec).append(""""}""")
        }

    fun buildV31QueryJson(deviceId: String): String =
        buildString(24 + deviceId.length * 2) {
            append("""{"gwId":""")
            appendJsonString(deviceId)
            append(""","devId":""")
            appendJsonString(deviceId)
            append('}')
        }

    private inline fun buildControlJsonBody(
        deviceId: String,
        timestampSec: Long,
        isV34: Boolean,
        entryCount: Int,
        writeEntries: StringBuilder.() -> Unit
    ): String = buildString(64 + deviceId.length * 2 + entryCount * 16) {
        if (isV34) {
            append("""{"protocol":5,"t":""").append(timestampSec).append(""","data":{"dps":{""")
        } else {
            append("""{"devId":""")
            appendJsonString(deviceId)
            append(""","uid":""")
            appendJsonString(deviceId)
            append(""","t":"""").append(timestampSec).append("""","dps":{""")
        }
        writeEntries()
        append(if (isV34) "}}}" else "}}")
    }

    private fun StringBuilder.appendJsonString(value: String) {
        append('"')
        for (i in value.indices) {
            when (val ch = value[i]) {
                '"' -> append("\\\"")
                '\\' -> append("\\\\")
                '\b' -> append("\\b")
                '\u000C' -> append("\\f")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                else -> if (ch < ' ') {
                    val code = ch.code
                    append("\\u")
                    append(TuyaCrypto.HEX_CHARS[(code ushr 12) and 0xF])
                    append(TuyaCrypto.HEX_CHARS[(code ushr 8) and 0xF])
                    append(TuyaCrypto.HEX_CHARS[(code ushr 4) and 0xF])
                    append(TuyaCrypto.HEX_CHARS[code and 0xF])
                } else {
                    append(ch)
                }
            }
        }
        append('"')
    }
}
