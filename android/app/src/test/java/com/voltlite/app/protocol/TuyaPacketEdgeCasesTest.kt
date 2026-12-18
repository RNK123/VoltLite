package com.voltlite.app.protocol

import com.voltlite.app.model.TuyaProtocolVersion
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TuyaPacketEdgeCasesTest {

    private val testKeyStr = "1234567890abcdef"
    private val testKey = testKeyStr.toByteArray(Charsets.UTF_8)
    private val wrongKey = "fedcba0987654321".toByteArray(Charsets.UTF_8)

    @Test
    fun decodeRejectsFramesShorterThanMinimumSize() {
        for (size in listOf(0, 4, 16, 23)) {
            val err = runCatching {
                TuyaPacket.decode(ByteArray(size), testKey, TuyaProtocolVersion.V3_3)
            }.exceptionOrNull()
            assertTrue("Expected IllegalArgumentException for size=$size", err is IllegalArgumentException)
        }
    }

    @Test
    fun decodeRejectsInvalidPrefix() {
        val frame = buildRawCrcFrame(seqNo = 1, cmd = TuyaPacket.CMD_STATUS, body = ByteArray(4))
        TuyaPacket.writeIntBE(frame, 0, 0x00001234)
        val err = runCatching {
            TuyaPacket.decode(frame, testKey, TuyaProtocolVersion.V3_3)
        }.exceptionOrNull()
        assertTrue(err is IllegalArgumentException)
        assertTrue(err!!.message.orEmpty().contains("Préfixe"))
    }

    @Test
    fun decodeRejectsLengthBelowCrcFooterOrNegative() {
        for (badLength in listOf(Int.MIN_VALUE, -16, -1, 0, 4, 7)) {
            val frame = ByteArray(32)
            TuyaPacket.writeIntBE(frame, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(frame, 12, badLength)
            val err = runCatching {
                TuyaPacket.decode(frame, testKey, TuyaProtocolVersion.V3_3)
            }.exceptionOrNull()
            assertTrue("Expected failure for length=$badLength", err is IllegalArgumentException)
            assertTrue(
                "Expected bounds error message for length=$badLength, got: ${err?.message}",
                err!!.message.orEmpty().contains("Longueur de trame invalide")
            )
        }
    }

    @Test
    fun decodeRejectsOversizedAndIntOverflowLength() {
        // Int.MAX_VALUE previously overflowed HEADER_SIZE + length to a negative value, bypassing the truncation check.
        for (badLength in listOf(65_537, 1_000_000, Int.MAX_VALUE - 15, Int.MAX_VALUE)) {
            val frame = ByteArray(32)
            TuyaPacket.writeIntBE(frame, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(frame, 12, badLength)
            val err = runCatching {
                TuyaPacket.decode(frame, testKey, TuyaProtocolVersion.V3_3)
            }.exceptionOrNull()
            assertTrue("Expected failure for length=$badLength", err is IllegalArgumentException)
            assertTrue(
                "Expected bounds error message for length=$badLength, got: ${err?.message}",
                err!!.message.orEmpty().contains("Longueur de trame invalide")
            )
        }
    }

    @Test
    fun decodeRejectsTruncatedFrameWithValidLengthField() {
        val valid = buildRawCrcFrame(seqNo = 2, cmd = TuyaPacket.CMD_STATUS, body = ByteArray(20))
        val truncated = valid.copyOfRange(0, valid.size - 1)
        val err = runCatching {
            TuyaPacket.decode(truncated, testKey, TuyaProtocolVersion.V3_3)
        }.exceptionOrNull()
        assertTrue(err is IllegalArgumentException)
        assertTrue(err!!.message.orEmpty().contains("Trame incomplète"))
    }

    @Test
    fun decodeRejectsInvalidSuffix() {
        val frame = buildRawCrcFrame(seqNo = 3, cmd = TuyaPacket.CMD_STATUS, body = ByteArray(4))
        TuyaPacket.writeIntBE(frame, frame.size - 4, 0x0000DEAD)
        val err = runCatching {
            TuyaPacket.decode(frame, testKey, TuyaProtocolVersion.V3_3)
        }.exceptionOrNull()
        assertTrue(err is IllegalArgumentException)
        assertTrue(err!!.message.orEmpty().contains("Suffixe"))
    }

    @Test
    fun decodeRejectsV34FrameTooSmallForHmacTrailer() {
        // length = 12 passes CRC_FOOTER_SIZE..MAX_FRAME_BODY_LEN, but is < 36 (32-byte HMAC + 4-byte suffix).
        val frame = buildRawCrcFrame(seqNo = 4, cmd = TuyaPacket.CMD_STATUS, body = ByteArray(4))
        val err = runCatching {
            TuyaPacket.decode(frame, testKey, TuyaProtocolVersion.V3_4)
        }.exceptionOrNull()
        assertTrue(err is IllegalArgumentException)
        assertTrue(err!!.message.orEmpty().contains("Longueur de données invalide"))
    }

    @Test
    fun decodeRejectsCorruptedCrc32ForV31AndV33() {
        val frame = buildRawCrcFrame(seqNo = 5, cmd = TuyaPacket.CMD_STATUS, body = ByteArray(4))
        frame[frame.size - 5] = (frame[frame.size - 5].toInt() xor 0xFF).toByte()
        for (version in listOf(TuyaProtocolVersion.V3_1, TuyaProtocolVersion.V3_3)) {
            val err = runCatching {
                TuyaPacket.decode(frame, testKey, version)
            }.exceptionOrNull()
            assertTrue("Expected CRC32 rejection for $version", err is IllegalArgumentException)
            assertTrue(err!!.message.orEmpty().contains("CRC32"))
        }
    }

    @Test
    fun decodeHandlesEmptyBodyAndReturnCodeOnlyFrames() {
        val noRcFrame = buildRawCrcFrame(seqNo = 10, cmd = TuyaPacket.CMD_HEART_BEAT, body = ByteArray(0))
        val noRcDecoded = TuyaPacket.decode(noRcFrame, testKey, TuyaProtocolVersion.V3_3)
        assertEquals(10, noRcDecoded.seqNo)
        assertEquals(TuyaPacket.CMD_HEART_BEAT, noRcDecoded.cmd)
        assertEquals(0, noRcDecoded.returnCode)
        assertEquals(0, noRcDecoded.rawPayload.size)
        assertNull(noRcDecoded.jsonText)

        val rcOnlyBody = ByteArray(4).also { TuyaPacket.writeIntBE(it, 0, 0) }
        val rcOnlyFrame = buildRawCrcFrame(seqNo = 11, cmd = TuyaPacket.CMD_CONTROL, body = rcOnlyBody)
        val rcOnlyDecoded = TuyaPacket.decode(rcOnlyFrame, testKey, TuyaProtocolVersion.V3_3)
        assertEquals(11, rcOnlyDecoded.seqNo)
        assertEquals(0, rcOnlyDecoded.returnCode)
        assertEquals(0, rcOnlyDecoded.rawPayload.size)
        assertNull(rcOnlyDecoded.jsonText)
    }

    @Test
    fun decodeNonZeroReturnCodeSuppressesJsonText() {
        val jsonBytes = """{"dps":{"1":true}}""".toByteArray(Charsets.UTF_8)
        val enc = TuyaCrypto.aesEcbEncrypt(jsonBytes, testKey)
        val body = ByteArray(4 + enc.size).also {
            TuyaPacket.writeIntBE(it, 0, 1) // non-zero returnCode
            System.arraycopy(enc, 0, it, 4, enc.size)
        }
        val frame = buildRawCrcFrame(seqNo = 12, cmd = TuyaPacket.CMD_DP_QUERY, body = body)
        val decoded = TuyaPacket.decode(frame, testKey, TuyaProtocolVersion.V3_3)
        assertEquals(1, decoded.returnCode)
        assertNull(decoded.jsonText)
        assertArrayEquals(jsonBytes, decoded.rawPayload)
    }

    @Test
    fun decodeSliceWithOffsetAndCachedKeySpecWorks() {
        val json = """{"dps":{"1":true}}"""
        val enc = TuyaCrypto.aesEcbEncrypt(json.toByteArray(Charsets.UTF_8), testKey)
        val body = ByteArray(4 + enc.size).also {
            TuyaPacket.writeIntBE(it, 0, 0)
            System.arraycopy(enc, 0, it, 4, enc.size)
        }
        val frame = buildRawCrcFrame(seqNo = 77, cmd = TuyaPacket.CMD_STATUS, body = body)
        val padded = byteArrayOf(0x11, 0x22, 0x33) + frame + byteArrayOf(0x44, 0x55)

        val decoded = TuyaPacket.decode(
            frame = padded,
            offset = 3,
            frameLength = frame.size,
            version = TuyaProtocolVersion.V3_3,
            aesKeySpec = TuyaCrypto.createAesKey(testKey)
        )
        assertEquals(77, decoded.seqNo)
        assertEquals(json, decoded.jsonText)
    }

    @Test
    fun decodeV33WithWrongKeyFallsBackToRawPayloadWithoutThrowing() {
        val enc = TuyaCrypto.aesEcbEncrypt("""{"dps":{"1":false}}""".toByteArray(Charsets.UTF_8), testKey)
        val body = ByteArray(4 + enc.size).also {
            TuyaPacket.writeIntBE(it, 0, 0)
            System.arraycopy(enc, 0, it, 4, enc.size)
        }
        val frame = buildRawCrcFrame(seqNo = 15, cmd = TuyaPacket.CMD_STATUS, body = body)
        val decoded = TuyaPacket.decode(frame, wrongKey, TuyaProtocolVersion.V3_3)
        assertEquals(0, decoded.returnCode)
        assertArrayEquals(enc, decoded.rawPayload)
        assertNull(decoded.jsonText)
    }

    @Test
    fun decodeV31PlaintextAndMalformedBase64Fallback() {
        val plainJson = """{"dps":{"1":"open"}}"""
        val plainBytes = plainJson.toByteArray(Charsets.UTF_8)
        val plainBody = ByteArray(4 + plainBytes.size).also {
            TuyaPacket.writeIntBE(it, 0, 0)
            System.arraycopy(plainBytes, 0, it, 4, plainBytes.size)
        }
        val plainFrame = buildRawCrcFrame(seqNo = 20, cmd = TuyaPacket.CMD_DP_QUERY, body = plainBody)
        val decodedPlain = TuyaPacket.decode(plainFrame, testKey, TuyaProtocolVersion.V3_1)
        assertEquals(plainJson, decodedPlain.jsonText)

        val badV31Tag = "3.10123456789abcdef!!!not-base64!!!".toByteArray(Charsets.US_ASCII)
        val badBody = ByteArray(4 + badV31Tag.size).also {
            TuyaPacket.writeIntBE(it, 0, 0)
            System.arraycopy(badV31Tag, 0, it, 4, badV31Tag.size)
        }
        val badFrame = buildRawCrcFrame(seqNo = 21, cmd = TuyaPacket.CMD_STATUS, body = badBody)
        val decodedFallback = TuyaPacket.decode(badFrame, testKey, TuyaProtocolVersion.V3_1)
        assertArrayEquals(badV31Tag, decodedFallback.rawPayload)
        assertNull(decodedFallback.jsonText)
    }

    @Test
    fun encodeEmptyPayloadsAndV31NonControlPlaintext() {
        assertEquals(24, TuyaPacket.encodeV31(1, TuyaPacket.CMD_HEART_BEAT, ByteArray(0), testKey).size)
        assertEquals(24, TuyaPacket.encodeV33(1, TuyaPacket.CMD_HEART_BEAT, ByteArray(0), testKey).size)
        assertEquals(52, TuyaPacket.encodeV34(1, TuyaPacket.CMD_HEART_BEAT, ByteArray(0), testKey).size)

        val queryPayload = """{"gwId":"d1","devId":"d1"}""".toByteArray(Charsets.UTF_8)
        val v31Query = TuyaPacket.encodeV31(2, TuyaPacket.CMD_DP_QUERY, queryPayload, testKey)
        assertArrayEquals(queryPayload, v31Query.copyOfRange(16, v31Query.size - 8))
    }

    @Test
    fun extractCompleteFrameHandlesShortBuffersGarbageAndConcatenatedFrames() {
        assertNull(TuyaPacket.extractCompleteFrame(ByteArray(0)))
        assertNull(TuyaPacket.extractCompleteFrame(ByteArray(15)))

        val f1 = TuyaPacket.encodeV33(1, TuyaPacket.CMD_HEART_BEAT, ByteArray(0), testKey)
        val f2 = TuyaPacket.encodeV33(2, TuyaPacket.CMD_DP_QUERY, """{"dps":{}}""".toByteArray(Charsets.UTF_8), testKey)

        // Leading noise + bogus 55AA with length < 8 + bogus 55AA with Int.MAX_VALUE length + f1 + f2
        val bogusShort = ByteArray(16).also {
            TuyaPacket.writeIntBE(it, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(it, 12, 4)
        }
        val bogusOverflow = ByteArray(16).also {
            TuyaPacket.writeIntBE(it, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(it, 12, Int.MAX_VALUE)
        }
        val stream = byteArrayOf(0x01, 0x02, 0x03) + bogusShort + bogusOverflow + f1 + f2

        val first = TuyaPacket.extractCompleteFrame(stream)
        assertNotNull(first)
        assertArrayEquals(f1, first!!.first)
        assertArrayEquals(f2, first.second)

        val second = TuyaPacket.extractCompleteFrame(first.second)
        assertNotNull(second)
        assertArrayEquals(f2, second!!.first)
        assertEquals(0, second.second.size)
    }

    @Test
    fun decodedPacketEqualityUsesPayloadContents() {
        val a = DecodedPacket(1, 8, 0, byteArrayOf(1, 2, 3), "{}")
        val b = DecodedPacket(1, 8, 0, byteArrayOf(1, 2, 3), "{}")
        val c = DecodedPacket(1, 8, 0, byteArrayOf(1, 2, 4), "{}")
        assertEquals(a, b)
        assertEquals(a.hashCode(), b.hashCode())
        assertNotEquals(a, c)
    }

    @Test
    fun tuyaJsonCodecHandlesTrimmingNestedDpsAndControlCharEscaping() {
        val padded = "\u0000  \n\t{\"dps\":{\"1\":true}} \r\n\u0000".toByteArray(Charsets.UTF_8)
        assertEquals("""{"dps":{"1":true}}""", TuyaJsonCodec.trimAsciiJson(padded, 0, padded.size))
        assertNull(TuyaJsonCodec.trimAsciiJson("   not-json".toByteArray(Charsets.UTF_8), 0, 11))
        assertNull(TuyaJsonCodec.trimAsciiJson(ByteArray(4), 2, 2))

        val nested = TuyaJsonCodec.parseResponse(
            """{"devId":"d9","data":{"dps":{"1":true,"bad":99,"2":{"nested":1},"3":42}}}"""
        )
        assertEquals("d9", nested.devId)
        assertEquals(2, nested.dps.size)
        assertEquals(true, nested.dps[1]?.boolean)
        assertEquals(42, nested.dps[3]?.int)

        val malformed = TuyaJsonCodec.parseResponse("not json at all")
        assertNull(malformed.devId)
        assertTrue(malformed.dps.isEmpty())

        val escapedId = "id\n\r\t\b\u000C\u0007\"\\"
        val v31Query = Json.parseToJsonElement(TuyaJsonCodec.buildV31QueryJson(escapedId)).jsonObject
        assertEquals(escapedId, v31Query["gwId"]?.jsonPrimitive?.content)
        assertEquals(escapedId, v31Query["devId"]?.jsonPrimitive?.content)

        val ctrlWithSpecialKey = TuyaJsonCodec.buildControlJson(
            deviceId = "d1",
            dps = mapOf("k\"1" to JsonPrimitive("v")),
            timestampSec = 100L,
            isV34 = false
        )
        val parsedCtrl = Json.parseToJsonElement(ctrlWithSpecialKey).jsonObject
        assertEquals("v", parsedCtrl["dps"]?.jsonObject?.get("k\"1")?.jsonPrimitive?.content)
    }

    private fun buildRawCrcFrame(seqNo: Int, cmd: Int, body: ByteArray): ByteArray {
        val dataEnd = 16 + body.size
        return ByteArray(dataEnd + 8).also { frame ->
            TuyaPacket.writeIntBE(frame, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(frame, 4, seqNo)
            TuyaPacket.writeIntBE(frame, 8, cmd)
            TuyaPacket.writeIntBE(frame, 12, body.size + 8)
            if (body.isNotEmpty()) System.arraycopy(body, 0, frame, 16, body.size)
            TuyaPacket.writeIntBE(frame, dataEnd, TuyaCrypto.crc32(frame, 0, dataEnd))
            TuyaPacket.writeIntBE(frame, dataEnd + 4, TuyaPacket.SUFFIX)
        }
    }
}
