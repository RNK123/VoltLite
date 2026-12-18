package com.voltlite.app.protocol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class TuyaLanDiscoveryTest {

    @Test
    fun rejectsShortPacketsAndUnknownPrefix() {
        assertNull(TuyaLanDiscovery.parseUdpFrame(ByteArray(0), encrypted = false, fallbackIp = "192.168.1.10"))
        assertNull(TuyaLanDiscovery.parseUdpFrame(ByteArray(23), encrypted = true, fallbackIp = "192.168.1.10"))

        val badPrefix = ByteArray(48).also { TuyaPacket.writeIntBE(it, 0, 0x11223344) }
        assertNull(TuyaLanDiscovery.parseUdpFrame(badPrefix, encrypted = false, fallbackIp = "192.168.1.10"))
    }

    @Test
    fun rejectsIntOverflowLengthWithoutCrashing() {
        // Regression test for: length > dataLength - HEADER_SIZE (previously HEADER_SIZE + length overflowed Int).
        for (badLength in listOf(Int.MAX_VALUE, Int.MAX_VALUE - 15, 0x7FFF_FFF0, Int.MIN_VALUE, -1, 0, 7)) {
            val packet = ByteArray(64).also {
                TuyaPacket.writeIntBE(it, 0, TuyaPacket.PREFIX)
                TuyaPacket.writeIntBE(it, TuyaPacket.LENGTH_FIELD_OFFSET, badLength)
            }
            assertNull(
                "Expected null for badLength=$badLength (encrypted=false)",
                TuyaLanDiscovery.parseUdpFrame(packet, encrypted = false, fallbackIp = "192.168.1.10")
            )
            assertNull(
                "Expected null for badLength=$badLength (encrypted=true)",
                TuyaLanDiscovery.parseUdpFrame(packet, encrypted = true, fallbackIp = "192.168.1.10")
            )
        }
    }

    @Test
    fun rejectsTruncatedAndEmptyPayloadFrames() {
        val json = """{"ip":"192.168.1.50","gwId":"dev50"}"""
        val full = buildUdpFrame(json.toByteArray(Charsets.UTF_8), withReturnCode = true)
        assertNull(
            TuyaLanDiscovery.parseUdpFrame(
                data = full,
                dataLength = full.size - 1,
                encrypted = false,
                fallbackIp = "192.168.1.50"
            )
        )

        // length == 8 (CRC footer only, zero payload)
        val emptyPayload = ByteArray(24).also {
            TuyaPacket.writeIntBE(it, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(it, TuyaPacket.LENGTH_FIELD_OFFSET, 8)
            TuyaPacket.writeIntBE(it, 20, TuyaPacket.SUFFIX)
        }
        assertNull(TuyaLanDiscovery.parseUdpFrame(emptyPayload, encrypted = false, fallbackIp = "192.168.1.50"))
    }

    @Test
    fun parsesPlainUdpFrameWithAndWithoutReturnCode() {
        val json = """{"ip":"192.168.1.21","gwId":"plainDev1","productKey":"pkA","version":"3.1"}"""
        val withRc = buildUdpFrame(json.toByteArray(Charsets.UTF_8), withReturnCode = true)
        val parsedWithRc = TuyaLanDiscovery.parseUdpFrame(withRc, encrypted = false, fallbackIp = null)
        assertNotNull(parsedWithRc)
        assertEquals("192.168.1.21", parsedWithRc!!.ip)
        assertEquals("plainDev1", parsedWithRc.gwId)
        assertEquals("pkA", parsedWithRc.productKey)
        assertEquals("3.1", parsedWithRc.version)

        val noRc = buildUdpFrame(json.toByteArray(Charsets.UTF_8), withReturnCode = false)
        val parsedNoRc = TuyaLanDiscovery.parseUdpFrame(noRc, encrypted = false, fallbackIp = null)
        assertNotNull(parsedNoRc)
        assertEquals("192.168.1.21", parsedNoRc!!.ip)
        assertEquals("plainDev1", parsedNoRc.gwId)
    }

    @Test
    fun parsesEncryptedUdpFrameWithReturnCodeHeader() {
        val json = """{"ip":"192.168.1.77","gwId":"encRcDev","productKey":"pk77","version":"3.3"}"""
        val cipher = TuyaCrypto.aesEcbEncrypt(json.toByteArray(Charsets.UTF_8), TuyaCrypto.UDP_BROADCAST_KEY)
        val frame = buildUdpFrame(cipher, withReturnCode = true)

        val parsed = TuyaLanDiscovery.parseUdpFrame(frame, encrypted = true, fallbackIp = null)
        assertNotNull(parsed)
        assertEquals("192.168.1.77", parsed!!.ip)
        assertEquals("encRcDev", parsed.gwId)
        assertEquals("pk77", parsed.productKey)
        assertEquals("3.3", parsed.version)
    }

    @Test
    fun respectsDataLengthInsideLargerReusedDatagramBuffer() {
        val json = """{"ip":"192.168.1.33","gwId":"bufDev"}"""
        val frame = buildUdpFrame(json.toByteArray(Charsets.UTF_8), withReturnCode = true)
        val reusedBuffer = ByteArray(2048) { 0x7F }
        System.arraycopy(frame, 0, reusedBuffer, 0, frame.size)

        val parsed = TuyaLanDiscovery.parseUdpFrame(
            data = reusedBuffer,
            dataLength = frame.size,
            encrypted = false,
            fallbackIp = null
        )
        assertNotNull(parsed)
        assertEquals("192.168.1.33", parsed!!.ip)
        assertEquals("bufDev", parsed.gwId)
        assertEquals("3.3", parsed.version) // default version when omitted
        assertEquals("", parsed.productKey) // default empty when omitted
    }

    @Test
    fun usesFallbackIpAndRejectsMissingRequiredFields() {
        val noIpJson = """{"gwId":"fallbackDev"}"""
        val frameNoIp = buildUdpFrame(noIpJson.toByteArray(Charsets.UTF_8), withReturnCode = true)
        val withFallback = TuyaLanDiscovery.parseUdpFrame(frameNoIp, encrypted = false, fallbackIp = "10.0.0.42")
        assertNotNull(withFallback)
        assertEquals("10.0.0.42", withFallback!!.ip)
        assertEquals("fallbackDev", withFallback.gwId)

        assertNull(TuyaLanDiscovery.parseUdpFrame(frameNoIp, encrypted = false, fallbackIp = null))

        val noGwId = buildUdpFrame("""{"ip":"192.168.1.2"}""".toByteArray(Charsets.UTF_8), withReturnCode = true)
        assertNull(TuyaLanDiscovery.parseUdpFrame(noGwId, encrypted = false, fallbackIp = "192.168.1.2"))

        val malformedJson = buildUdpFrame("{not valid json".toByteArray(Charsets.UTF_8), withReturnCode = true)
        assertNull(TuyaLanDiscovery.parseUdpFrame(malformedJson, encrypted = false, fallbackIp = "192.168.1.2"))
    }

    @Test
    fun rejectsCorruptedEncryptedV33Payload() {
        val json = """{"ip":"192.168.1.88","gwId":"dev88"}"""
        val cipher = TuyaCrypto.aesEcbEncrypt(json.toByteArray(Charsets.UTF_8), TuyaCrypto.UDP_BROADCAST_KEY)
        cipher[0] = (cipher[0].toInt() xor 0xFF).toByte()
        val frame = buildUdpFrame(cipher, withReturnCode = false)
        assertNull(TuyaLanDiscovery.parseUdpFrame(frame, encrypted = true, fallbackIp = "192.168.1.88"))
    }

    @Test
    fun v35UdpFrameHandlesShortTamperedAndNoReturnCodePayloads() {
        val shortV35 = ByteArray(39).also {
            it[0] = 0x00; it[1] = 0x00; it[2] = 0x66; it[3] = 0x99.toByte()
        }
        assertNull(TuyaLanDiscovery.parseUdpFrame(shortV35, encrypted = true, fallbackIp = "192.168.1.9"))

        val json = """{"gwId":"v35NoRc"}"""
        val frame = buildV35UdpFrame(json.toByteArray(Charsets.UTF_8)) // no 4-byte zero RC prefix
        val parsed = TuyaLanDiscovery.parseUdpFrame(frame, encrypted = true, fallbackIp = "192.168.1.90")
        assertNotNull(parsed)
        assertEquals("192.168.1.90", parsed!!.ip)
        assertEquals("v35NoRc", parsed.gwId)
        assertEquals("3.5", parsed.version)

        // Tamper GCM tag -> decryption fails -> returns null
        val badTag = frame.copyOf().apply { this[size - 6] = (this[size - 6].toInt() xor 0x01).toByte() }
        assertNull(TuyaLanDiscovery.parseUdpFrame(badTag, encrypted = true, fallbackIp = "192.168.1.90"))

        // Tamper AAD -> GCM authentication fails -> returns null
        val badAad = frame.copyOf().apply { this[5] = (this[5].toInt() xor 0x01).toByte() }
        assertNull(TuyaLanDiscovery.parseUdpFrame(badAad, encrypted = true, fallbackIp = "192.168.1.90"))
    }

    @Test
    fun buildVersionProbeOrder_prioritizesPreferredVersionWithoutDuplicates() {
        assertEquals(
            listOf(
                com.voltlite.app.model.TuyaProtocolVersion.V3_3,
                com.voltlite.app.model.TuyaProtocolVersion.V3_4,
                com.voltlite.app.model.TuyaProtocolVersion.V3_1
            ),
            TuyaLanDiscovery.buildVersionProbeOrder(null)
        )
        assertEquals(
            listOf(
                com.voltlite.app.model.TuyaProtocolVersion.V3_4,
                com.voltlite.app.model.TuyaProtocolVersion.V3_3,
                com.voltlite.app.model.TuyaProtocolVersion.V3_1
            ),
            TuyaLanDiscovery.buildVersionProbeOrder(com.voltlite.app.model.TuyaProtocolVersion.V3_4)
        )
        assertEquals(
            listOf(
                com.voltlite.app.model.TuyaProtocolVersion.V3_1,
                com.voltlite.app.model.TuyaProtocolVersion.V3_3,
                com.voltlite.app.model.TuyaProtocolVersion.V3_4
            ),
            TuyaLanDiscovery.buildVersionProbeOrder(com.voltlite.app.model.TuyaProtocolVersion.V3_1)
        )
    }

    private fun buildUdpFrame(payload: ByteArray, withReturnCode: Boolean): ByteArray {
        val rcSize = if (withReturnCode) 4 else 0
        val bodyLen = rcSize + payload.size
        val dataEnd = 16 + bodyLen
        return ByteArray(dataEnd + 8).also { frame ->
            TuyaPacket.writeIntBE(frame, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(frame, 4, 1)
            TuyaPacket.writeIntBE(frame, 8, if (withReturnCode) TuyaPacket.CMD_UDP else TuyaPacket.CMD_UDP_NEW)
            TuyaPacket.writeIntBE(frame, 12, bodyLen + 8)
            System.arraycopy(payload, 0, frame, 16 + rcSize, payload.size)
            TuyaPacket.writeIntBE(frame, dataEnd, TuyaCrypto.crc32(frame, 0, dataEnd))
            TuyaPacket.writeIntBE(frame, dataEnd + 4, TuyaPacket.SUFFIX)
        }
    }

    private fun buildV35UdpFrame(plainPayload: ByteArray): ByteArray {
        val prefix = byteArrayOf(0x00, 0x00, 0x66, 0x99.toByte())
        val aad = ByteArray(14) { (it + 3).toByte() }
        val iv = ByteArray(12) { (it + 20).toByte() }
        val cipherAndTag = TuyaCrypto.aesGcmEncrypt(plainPayload, TuyaCrypto.UDP_BROADCAST_KEY, iv, aad)
        return prefix + aad + iv + cipherAndTag + byteArrayOf(0x00, 0x00, 0x99.toByte(), 0x66)
    }
}
