package com.voltlite.app.protocol

import com.voltlite.app.model.TuyaProtocolVersion
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import java.util.Base64
import javax.crypto.spec.SecretKeySpec

data class DecodedPacket(
    val seqNo: Int,
    val cmd: Int,
    val returnCode: Int,
    val rawPayload: ByteArray,
    val jsonText: String?
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is DecodedPacket) return false
        return seqNo == other.seqNo &&
            cmd == other.cmd &&
            returnCode == other.returnCode &&
            rawPayload.contentEquals(other.rawPayload) &&
            jsonText == other.jsonText
    }

    override fun hashCode(): Int {
        var result = seqNo
        result = 31 * result + cmd
        result = 31 * result + returnCode
        result = 31 * result + rawPayload.contentHashCode()
        result = 31 * result + (jsonText?.hashCode() ?: 0)
        return result
    }
}

object TuyaPacket {
    const val PREFIX: Int = 0x000055AA
    const val SUFFIX: Int = 0x0000AA55

    const val CMD_UDP: Int = 0
    const val CMD_SESS_KEY_NEG_START: Int = 3
    const val CMD_SESS_KEY_NEG_RESP: Int = 4
    const val CMD_SESS_KEY_NEG_FINISH: Int = 5
    const val CMD_CONTROL: Int = 7
    const val CMD_STATUS: Int = 8
    const val CMD_HEART_BEAT: Int = 9
    const val CMD_DP_QUERY: Int = 10
    const val CMD_CONTROL_NEW: Int = 13
    const val CMD_DP_QUERY_NEW: Int = 16
    const val CMD_UDP_NEW: Int = 19

    internal const val HEADER_SIZE = 16
    internal const val LENGTH_FIELD_OFFSET = 12
    internal const val RETURN_CODE_SIZE = 4
    internal const val CRC_FOOTER_SIZE = 8 // crc(4) + suffix(4)
    private const val CRC_SIZE = 4
    private const val SUFFIX_SIZE = 4
    private const val HMAC_SIZE = 32
    private const val HMAC_FOOTER_SIZE = HMAC_SIZE + SUFFIX_SIZE
    private const val MIN_FRAME_SIZE = HEADER_SIZE + CRC_FOOTER_SIZE
    private const val MAX_FRAME_BODY_LEN = 65_536
    private const val VERSION_HEADER_SIZE = 15
    private const val V31_PREFIX_LEN = 3
    private const val V31_SIG_HEX_LEN = 16
    private const val V31_BODY_HEADER_LEN = V31_PREFIX_LEN + V31_SIG_HEX_LEN
    private const val BYTE_THREE = '3'.code.toByte()
    private const val BYTE_DOT = '.'.code.toByte()
    private const val BYTE_ONE = '1'.code.toByte()
    private const val BYTE_FOUR = '4'.code.toByte()

    private val EMPTY_BYTES = ByteArray(0)
    private val HEADER_33 = "3.3".toByteArray(Charsets.US_ASCII) + ByteArray(VERSION_HEADER_SIZE - 3)
    private val HEADER_34 = "3.4".toByteArray(Charsets.US_ASCII) + ByteArray(VERSION_HEADER_SIZE - 3)
    private val V31_DATA_PREFIX = "data=".toByteArray(Charsets.US_ASCII)
    private val V31_LPV_SEP = "||lpv=3.1||".toByteArray(Charsets.US_ASCII)
    private val BASE64_ENCODER = Base64.getEncoder()
    private val BASE64_DECODER = Base64.getDecoder()

    fun encodeV31(seqNo: Int, cmd: Int, payload: ByteArray, key: ByteArray): ByteArray =
        encodeV31Internal(seqNo, cmd, payload, key, aesKeySpec = null)

    internal fun encodeV31(
        seqNo: Int,
        cmd: Int,
        payload: ByteArray,
        key: ByteArray,
        aesKeySpec: SecretKeySpec
    ): ByteArray = encodeV31Internal(seqNo, cmd, payload, key, aesKeySpec)

    fun encodeV33(seqNo: Int, cmd: Int, payload: ByteArray, key: ByteArray): ByteArray =
        encodeV33Internal(seqNo, cmd, payload, key, aesKeySpec = null)

    internal fun encodeV33(seqNo: Int, cmd: Int, payload: ByteArray, aesKeySpec: SecretKeySpec): ByteArray =
        encodeV33Internal(seqNo, cmd, payload, EMPTY_BYTES, aesKeySpec)

    fun encodeV34(seqNo: Int, cmd: Int, payload: ByteArray, sessionKey: ByteArray): ByteArray =
        encodeV34Internal(seqNo, cmd, payload, sessionKey, aesKeySpec = null, hmacKeySpec = null)

    internal fun encodeV34(
        seqNo: Int,
        cmd: Int,
        payload: ByteArray,
        aesKeySpec: SecretKeySpec,
        hmacKeySpec: SecretKeySpec
    ): ByteArray = encodeV34Internal(seqNo, cmd, payload, EMPTY_BYTES, aesKeySpec, hmacKeySpec)

    fun decode(frame: ByteArray, key: ByteArray, version: TuyaProtocolVersion): DecodedPacket =
        decodeInternal(frame, 0, frame.size, key, version, aesKeySpec = null, hmacKeySpec = null)

    internal fun decode(
        frame: ByteArray,
        offset: Int,
        frameLength: Int,
        version: TuyaProtocolVersion,
        aesKeySpec: SecretKeySpec,
        hmacKeySpec: SecretKeySpec? = null
    ): DecodedPacket = decodeInternal(frame, offset, frameLength, EMPTY_BYTES, version, aesKeySpec, hmacKeySpec)

    /**
     * Iteratively locates the first complete Tuya frame inside [buffer][0 until size].
     * Returns packed `(startOffset shl 32) or totalLength`, or `-1L` when incomplete.
     */
    internal fun findCompleteFrameBounds(buffer: ByteArray, size: Int): Long {
        var pos = 0
        while (pos <= size - HEADER_SIZE) {
            if (readIntBE(buffer, pos) != PREFIX) {
                pos++
                continue
            }
            val length = readIntBE(buffer, pos + LENGTH_FIELD_OFFSET)
            if (length < CRC_FOOTER_SIZE || length > MAX_FRAME_BODY_LEN) {
                pos += 4
                continue
            }
            val totalLen = HEADER_SIZE + length
            if (pos + totalLen > size) return -1L
            return (pos.toLong() shl 32) or (totalLen.toLong() and 0xFFFFFFFFL)
        }
        return -1L
    }

    internal fun boundsStart(bounds: Long): Int = (bounds ushr 32).toInt()

    internal fun boundsLength(bounds: Long): Int = (bounds and 0xFFFFFFFFL).toInt()

    fun extractCompleteFrame(buffer: ByteArray): Pair<ByteArray, ByteArray>? {
        val bounds = findCompleteFrameBounds(buffer, buffer.size)
        if (bounds < 0L) return null
        val start = boundsStart(bounds)
        val end = start + boundsLength(bounds)
        val frame = buffer.copyOfRange(start, end)
        val remaining = if (end == buffer.size) EMPTY_BYTES else buffer.copyOfRange(end, buffer.size)
        return frame to remaining
    }

    fun extractDevIdFromJson(jsonText: String): String? = TuyaJsonCodec.extractDevId(jsonText)

    fun buildControlJson(
        deviceId: String,
        dps: Map<String, JsonElement>,
        timestampSec: Long,
        isV34: Boolean
    ): String = TuyaJsonCodec.buildControlJson(deviceId, dps, timestampSec, isV34)

    fun buildQueryJson(deviceId: String, timestampSec: Long): String =
        TuyaJsonCodec.buildQueryJson(deviceId, timestampSec)

    fun parseDpsFromJson(jsonText: String): Map<Int, JsonPrimitive> =
        TuyaJsonCodec.parseResponse(jsonText).dps

    internal fun readIntBE(buf: ByteArray, offset: Int): Int =
        ((buf[offset].toInt() and 0xFF) shl 24) or
            ((buf[offset + 1].toInt() and 0xFF) shl 16) or
            ((buf[offset + 2].toInt() and 0xFF) shl 8) or
            (buf[offset + 3].toInt() and 0xFF)

    internal fun writeIntBE(buf: ByteArray, offset: Int, value: Int) {
        buf[offset] = (value ushr 24).toByte()
        buf[offset + 1] = (value ushr 16).toByte()
        buf[offset + 2] = (value ushr 8).toByte()
        buf[offset + 3] = value.toByte()
    }

    private fun encodeV31Internal(
        seqNo: Int,
        cmd: Int,
        payload: ByteArray,
        key: ByteArray,
        aesKeySpec: SecretKeySpec?
    ): ByteArray {
        if (payload.isEmpty()) return buildCrcFrame(seqNo, cmd, bodyLen = 0) {}
        if (cmd != CMD_CONTROL) {
            return buildCrcFrame(seqNo, cmd, payload.size) { frame ->
                System.arraycopy(payload, 0, frame, HEADER_SIZE, payload.size)
            }
        }
        val b64Bytes = BASE64_ENCODER.encode(encryptBytes(payload, key, aesKeySpec))
        return buildCrcFrame(seqNo, cmd, V31_BODY_HEADER_LEN + b64Bytes.size) { frame ->
            frame[HEADER_SIZE] = BYTE_THREE
            frame[HEADER_SIZE + 1] = BYTE_DOT
            frame[HEADER_SIZE + 2] = BYTE_ONE
            TuyaCrypto.writeV31Md5SignatureHex(
                V31_DATA_PREFIX,
                b64Bytes,
                V31_LPV_SEP,
                key,
                frame,
                HEADER_SIZE + V31_PREFIX_LEN
            )
            System.arraycopy(b64Bytes, 0, frame, HEADER_SIZE + V31_BODY_HEADER_LEN, b64Bytes.size)
        }
    }

    private fun encodeV33Internal(
        seqNo: Int,
        cmd: Int,
        payload: ByteArray,
        key: ByteArray,
        aesKeySpec: SecretKeySpec?
    ): ByteArray {
        if (payload.isEmpty()) return buildCrcFrame(seqNo, cmd, bodyLen = 0) {}
        val encrypted = encryptBytes(payload, key, aesKeySpec)
        val headerLen = if (cmd == CMD_CONTROL) HEADER_33.size else 0
        return buildCrcFrame(seqNo, cmd, headerLen + encrypted.size) { frame ->
            if (headerLen > 0) System.arraycopy(HEADER_33, 0, frame, HEADER_SIZE, headerLen)
            System.arraycopy(encrypted, 0, frame, HEADER_SIZE + headerLen, encrypted.size)
        }
    }

    private fun encodeV34Internal(
        seqNo: Int,
        cmd: Int,
        payload: ByteArray,
        sessionKey: ByteArray,
        aesKeySpec: SecretKeySpec?,
        hmacKeySpec: SecretKeySpec?
    ): ByteArray {
        val encrypted = if (payload.isEmpty()) {
            EMPTY_BYTES
        } else {
            val plainBody = if (cmd == CMD_CONTROL_NEW) {
                ByteArray(HEADER_34.size + payload.size).also { out ->
                    System.arraycopy(HEADER_34, 0, out, 0, HEADER_34.size)
                    System.arraycopy(payload, 0, out, HEADER_34.size, payload.size)
                }
            } else {
                payload
            }
            encryptBytes(plainBody, sessionKey, aesKeySpec)
        }

        val frameWithoutFooterLen = HEADER_SIZE + encrypted.size
        val frame = ByteArray(frameWithoutFooterLen + HMAC_FOOTER_SIZE)
        writeHeader(frame, seqNo, cmd, encrypted.size + HMAC_FOOTER_SIZE)
        if (encrypted.isNotEmpty()) {
            System.arraycopy(encrypted, 0, frame, HEADER_SIZE, encrypted.size)
        }
        val hmac = if (hmacKeySpec != null) {
            TuyaCrypto.hmacSha256(frame, 0, frameWithoutFooterLen, hmacKeySpec)
        } else {
            TuyaCrypto.hmacSha256(frame, 0, frameWithoutFooterLen, sessionKey)
        }
        System.arraycopy(hmac, 0, frame, frameWithoutFooterLen, HMAC_SIZE)
        writeIntBE(frame, frameWithoutFooterLen + HMAC_SIZE, SUFFIX)
        return frame
    }

    private fun decodeInternal(
        frame: ByteArray,
        offset: Int,
        frameLength: Int,
        key: ByteArray,
        version: TuyaProtocolVersion,
        aesKeySpec: SecretKeySpec?,
        hmacKeySpec: SecretKeySpec?
    ): DecodedPacket {
        require(frameLength >= MIN_FRAME_SIZE) { "Trame Tuya trop courte ($frameLength octets)" }
        val prefix = readIntBE(frame, offset)
        require(prefix == PREFIX) { "Préfixe invalide: 0x${prefix.toString(16)}" }

        val seqNo = readIntBE(frame, offset + 4)
        val cmd = readIntBE(frame, offset + 8)
        val length = readIntBE(frame, offset + LENGTH_FIELD_OFFSET)
        require(length in CRC_FOOTER_SIZE..MAX_FRAME_BODY_LEN) {
            "Longueur de trame invalide: $length"
        }
        require(frameLength >= HEADER_SIZE + length) {
            "Trame incomplète: attendu ${HEADER_SIZE + length}, reçu $frameLength"
        }

        val suffixOffset = offset + HEADER_SIZE + length - SUFFIX_SIZE
        val suffix = readIntBE(frame, suffixOffset)
        require(suffix == SUFFIX) { "Suffixe invalide: 0x${suffix.toString(16)}" }

        val trailerSize = if (version == TuyaProtocolVersion.V3_4) HMAC_SIZE else CRC_SIZE
        val dataEnd = suffixOffset - trailerSize
        val bodyBase = offset + HEADER_SIZE
        require(dataEnd >= bodyBase) { "Longueur de données invalide" }

        verifyTrailer(frame, offset, dataEnd, version, key, hmacKeySpec)

        val hasReturnCode = dataEnd - bodyBase >= RETURN_CODE_SIZE
        val returnCode = if (hasReturnCode) readIntBE(frame, bodyBase) else 0
        val payloadStart = bodyBase + if (hasReturnCode) RETURN_CODE_SIZE else 0
        if (dataEnd <= payloadStart) {
            return DecodedPacket(seqNo, cmd, returnCode, EMPTY_BYTES, null)
        }

        val decrypted = decryptBody(frame, payloadStart, dataEnd, version, key, aesKeySpec)
        val jsonText = if (returnCode == 0) TuyaJsonCodec.trimAsciiJson(decrypted, 0, decrypted.size) else null
        return DecodedPacket(seqNo, cmd, returnCode, decrypted, jsonText)
    }

    private fun verifyTrailer(
        frame: ByteArray,
        offset: Int,
        dataEnd: Int,
        version: TuyaProtocolVersion,
        key: ByteArray,
        hmacKeySpec: SecretKeySpec?
    ) {
        val signedLen = dataEnd - offset
        if (version == TuyaProtocolVersion.V3_4) {
            val actualHmac = if (hmacKeySpec != null) {
                TuyaCrypto.hmacSha256(frame, offset, signedLen, hmacKeySpec)
            } else {
                TuyaCrypto.hmacSha256(frame, offset, signedLen, key)
            }
            require(TuyaCrypto.constantTimeEquals(frame, dataEnd, actualHmac, 0, HMAC_SIZE)) {
                "Signature HMAC-SHA256 invalide"
            }
        } else {
            val expectedCrc = readIntBE(frame, dataEnd)
            val actualCrc = TuyaCrypto.crc32(frame, offset, signedLen)
            require(expectedCrc == actualCrc) { "Somme de contrôle CRC32 invalide" }
        }
    }

    private fun decryptBody(
        frame: ByteArray,
        payloadStart: Int,
        dataEnd: Int,
        version: TuyaProtocolVersion,
        key: ByteArray,
        aesKeySpec: SecretKeySpec?
    ): ByteArray {
        val payloadLen = dataEnd - payloadStart
        return when (version) {
            TuyaProtocolVersion.V3_4 -> {
                val dec = runCatching {
                    decryptSlice(frame, payloadStart, payloadLen, key, aesKeySpec)
                }.getOrElse { frame.copyOfRange(payloadStart, dataEnd) }
                val shift = versionHeaderShift(dec, 0, dec.size)
                if (shift > 0) dec.copyOfRange(shift, dec.size) else dec
            }
            TuyaProtocolVersion.V3_3 -> {
                val shift = versionHeaderShift(frame, payloadStart, payloadLen)
                val encStart = payloadStart + shift
                runCatching {
                    decryptSlice(frame, encStart, payloadLen - shift, key, aesKeySpec)
                }.getOrElse { frame.copyOfRange(encStart, dataEnd) }
            }
            TuyaProtocolVersion.V3_1 -> {
                val hasV31Tag = payloadLen > V31_BODY_HEADER_LEN &&
                    frame[payloadStart] == BYTE_THREE &&
                    frame[payloadStart + 1] == BYTE_DOT &&
                    frame[payloadStart + 2] == BYTE_ONE
                if (!hasV31Tag) {
                    frame.copyOfRange(payloadStart, dataEnd)
                } else {
                    runCatching {
                        val cipherBytes = BASE64_DECODER.decode(
                            frame.copyOfRange(payloadStart + V31_BODY_HEADER_LEN, dataEnd)
                        )
                        decryptSlice(cipherBytes, 0, cipherBytes.size, key, aesKeySpec)
                    }.getOrElse { frame.copyOfRange(payloadStart, dataEnd) }
                }
            }
        }
    }

    private fun encryptBytes(data: ByteArray, key: ByteArray, aesKeySpec: SecretKeySpec?): ByteArray =
        if (aesKeySpec != null) {
            TuyaCrypto.aesEcbEncrypt(data, 0, data.size, aesKeySpec)
        } else {
            TuyaCrypto.aesEcbEncrypt(data, key)
        }

    private fun decryptSlice(
        buf: ByteArray,
        offset: Int,
        length: Int,
        key: ByteArray,
        aesKeySpec: SecretKeySpec?
    ): ByteArray = if (aesKeySpec != null) {
        TuyaCrypto.aesEcbDecrypt(buf, offset, length, aesKeySpec)
    } else {
        TuyaCrypto.aesEcbDecrypt(buf, offset, length, key)
    }

    private fun versionHeaderShift(bytes: ByteArray, offset: Int, length: Int): Int {
        if (length >= VERSION_HEADER_SIZE &&
            bytes[offset] == BYTE_THREE &&
            bytes[offset + 1] == BYTE_DOT
        ) {
            val minor = bytes[offset + 2]
            if (minor == BYTE_THREE || minor == BYTE_FOUR) return VERSION_HEADER_SIZE
        }
        return 0
    }

    private inline fun buildCrcFrame(
        seqNo: Int,
        cmd: Int,
        bodyLen: Int,
        writeBody: (ByteArray) -> Unit
    ): ByteArray {
        val frameWithoutFooterLen = HEADER_SIZE + bodyLen
        val frame = ByteArray(frameWithoutFooterLen + CRC_FOOTER_SIZE)
        writeHeader(frame, seqNo, cmd, bodyLen + CRC_FOOTER_SIZE)
        writeBody(frame)
        writeIntBE(frame, frameWithoutFooterLen, TuyaCrypto.crc32(frame, 0, frameWithoutFooterLen))
        writeIntBE(frame, frameWithoutFooterLen + CRC_SIZE, SUFFIX)
        return frame
    }

    private fun writeHeader(frame: ByteArray, seqNo: Int, cmd: Int, lengthField: Int) {
        writeIntBE(frame, 0, PREFIX)
        writeIntBE(frame, 4, seqNo)
        writeIntBE(frame, 8, cmd)
        writeIntBE(frame, LENGTH_FIELD_OFFSET, lengthField)
    }
}
