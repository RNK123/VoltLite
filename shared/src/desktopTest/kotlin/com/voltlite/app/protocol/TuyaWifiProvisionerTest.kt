package com.voltlite.app.protocol

import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

class TuyaWifiProvisionerTest {

    @Test
    fun buildApConfigPacketFramesHeaderPayloadCrc32AndSuffix() {
        val ssid = "Livebox-2G"
        val password = "SecretPass!42"
        val token = "EUabcdef123456"
        val seqNo = 7

        val packet = TuyaWifiProvisioner.buildApConfigPacket(ssid, password, token, seqNo)
        val expectedJson = """{"ssid":"Livebox-2G","passwd":"SecretPass!42","token":"EUabcdef123456"}"""
        val expectedPayload = expectedJson.toByteArray(Charsets.UTF_8)

        assertEquals(16 + expectedPayload.size + 8, packet.size)

        val buf = ByteBuffer.wrap(packet).order(ByteOrder.BIG_ENDIAN)
        assertEquals(0x000055AA, buf.getInt(0))
        assertEquals(seqNo, buf.getInt(4))
        assertEquals(TuyaWifiProvisioner.AP_CMD_CONFIG, buf.getInt(8))
        assertEquals(expectedPayload.size + 8, buf.getInt(12))

        val actualPayload = packet.copyOfRange(16, 16 + expectedPayload.size)
        assertArrayEquals(expectedPayload, actualPayload)

        val crc = CRC32().apply { update(packet, 0, 16 + expectedPayload.size) }
        val crcOffset = 16 + expectedPayload.size
        assertEquals(crc.value.toInt(), buf.getInt(crcOffset))
        assertEquals(0x0000AA55, buf.getInt(crcOffset + 4))
    }

    @Test
    fun escapeJsonStringAndBuildApConfigJsonHandleSpecialCharsAndUtf8() {
        val rawSsid = "Café \"Salon\" \\ 2.4GHz"
        val rawPass = "p@ss\n\t\r\"\\éèàç\u0007"
        val rawToken = "EU1234"

        val json = TuyaWifiProvisioner.buildApConfigJson(rawSsid, rawPass, rawToken)
        val parsed = Json.parseToJsonElement(json).jsonObject

        assertEquals(rawSsid, parsed["ssid"]?.jsonPrimitive?.content)
        assertEquals(rawPass, parsed["passwd"]?.jsonPrimitive?.content)
        assertEquals(rawToken, parsed["token"]?.jsonPrimitive?.content)
        assertTrue(json.contains("\\u0007"))
        assertTrue(json.contains("\\n"))
        assertTrue(json.contains("\\t"))
        assertTrue(json.contains("\\r"))
    }

    @Test
    fun isApAckPacketValidatesFramingStrictly() {
        val validPacket = TuyaWifiProvisioner.buildApConfigPacket("Net", "Pass", "EU1", seqNo = 2)
        assertTrue(TuyaWifiProvisioner.isApAckPacket(validPacket))

        // Truncated packet
        assertFalse(TuyaWifiProvisioner.isApAckPacket(validPacket.copyOf(12)))

        // Wrong prefix
        val wrongPrefix = validPacket.copyOf().apply { this[3] = 0x00 }
        assertFalse(TuyaWifiProvisioner.isApAckPacket(wrongPrefix))

        // Wrong suffix
        val wrongSuffix = validPacket.copyOf().apply { this[lastIndex] = 0x00 }
        assertFalse(TuyaWifiProvisioner.isApAckPacket(wrongSuffix))

        // Invalid length exceeding buffer
        val badLength = validPacket.copyOf().apply {
            this[12] = 0x00
            this[13] = 0x01
            this[14] = 0x00
            this[15] = 0x00
        }
        assertFalse(TuyaWifiProvisioner.isApAckPacket(badLength))
    }

    @Test
    fun buildEzPacketLengthsEncodesPreambleHeaderAndFourByteBlocks() {
        val ssid = "Home24"
        val password = "pw12"
        val token = "EU99"

        val payload = TuyaWifiProvisioner.buildEzPayloadBytes(ssid, password, token)
        // [len(pw)=4] + "pw12" + [len(token)=4] + "EU99" + "Home24" = 1 + 4 + 1 + 4 + 6 = 16 bytes
        assertEquals(16, payload.size)
        assertEquals(4, payload[0].toInt() and 0xFF)
        assertEquals(4, payload[5].toInt() and 0xFF)

        val lengths = TuyaWifiProvisioner.buildEzPacketLengths(ssid, password, token)
        // 4 preamble + 4 length header + (16/4 = 4 blocks) * 6 = 32 packets
        assertEquals(32, lengths.size)

        // Preamble [1, 3, 6, 10]
        assertArrayEquals(intArrayOf(1, 3, 6, 10), lengths.copyOfRange(0, 4))

        // Length header nibbles + CRC8
        val totalLen = payload.size
        val lenCrc = TuyaWifiProvisioner.crc8(byteArrayOf(totalLen.toByte()))
        assertEquals(0x10 or ((totalLen ushr 4) and 0x0F), lengths[4])
        assertEquals(0x20 or (totalLen and 0x0F), lengths[5])
        assertEquals(0x30 or ((lenCrc ushr 4) and 0x0F), lengths[6])
        assertEquals(0x40 or (lenCrc and 0x0F), lengths[7])

        // First block (seq 0)
        val block0Crc = TuyaWifiProvisioner.crc8(
            byteArrayOf(0, payload[0], payload[1], payload[2], payload[3])
        )
        assertEquals(0x80 or (block0Crc and 0x7F), lengths[8])
        assertEquals(0x80 or 0, lengths[9])
        assertEquals(0x100 or (payload[0].toInt() and 0xFF), lengths[10])
        assertEquals(0x100 or (payload[1].toInt() and 0xFF), lengths[11])
        assertEquals(0x100 or (payload[2].toInt() and 0xFF), lengths[12])
        assertEquals(0x100 or (payload[3].toInt() and 0xFF), lengths[13])
    }

    @Test
    fun crc8IsDeterministicAndDistinguishesInputs() {
        val c1 = TuyaWifiProvisioner.crc8("VoltLite".toByteArray(Charsets.UTF_8))
        val c2 = TuyaWifiProvisioner.crc8("VoltLite".toByteArray(Charsets.UTF_8))
        val c3 = TuyaWifiProvisioner.crc8("VoltLitf".toByteArray(Charsets.UTF_8))

        assertEquals(c1, c2)
        assertTrue(c1 in 0..255)
        assertTrue(c1 != c3)
    }

    @Test
    fun detectDeviceApGatewayMatchesTuyaSubnetsOnly() {
        assertEquals(
            "192.168.175.1",
            TuyaWifiProvisioner.detectDeviceApGateway(listOf("10.0.0.5", "192.168.175.100"))
        )
        assertEquals(
            "192.168.176.1",
            TuyaWifiProvisioner.detectDeviceApGateway(listOf("192.168.176.2"))
        )
        assertNull(TuyaWifiProvisioner.detectDeviceApGateway(listOf("192.168.1.42", "10.0.1.8")))
        assertNull(TuyaWifiProvisioner.detectDeviceApGateway(emptyList()))
    }

    @Test
    fun pairingPhaseTransitionsCoverLifecycleAndErrors() {
        var phase = PairingPhase.IDLE
        phase = TuyaWifiProvisioner.nextPhase(phase, PairingEvent.START_TOKEN)
        assertEquals(PairingPhase.PREPARING_TOKEN, phase)

        phase = TuyaWifiProvisioner.nextPhase(phase, PairingEvent.TOKEN_READY_AP_WAIT)
        assertEquals(PairingPhase.WAITING_FOR_HOTSPOT, phase)

        phase = TuyaWifiProvisioner.nextPhase(phase, PairingEvent.HOTSPOT_DETECTED)
        assertEquals(PairingPhase.SENDING_WIFI, phase)

        phase = TuyaWifiProvisioner.nextPhase(phase, PairingEvent.WIFI_SENT_OR_ACKED)
        assertEquals(PairingPhase.WAITING_FOR_ACTIVATION, phase)

        phase = TuyaWifiProvisioner.nextPhase(phase, PairingEvent.DEVICE_FOUND)
        assertEquals(PairingPhase.SUCCESS, phase)

        assertEquals(
            PairingPhase.ERROR,
            TuyaWifiProvisioner.nextPhase(PairingPhase.SENDING_WIFI, PairingEvent.FAILED)
        )
        assertEquals(
            PairingPhase.IDLE,
            TuyaWifiProvisioner.nextPhase(PairingPhase.ERROR, PairingEvent.RESET)
        )
    }

    @Test
    fun smartLifePairingTokenCompositeAndRegionInferenceWork() {
        val token = SmartLifePairingToken(
            region = "EU",
            token = "tok12345",
            secret = "sec678",
            homeId = 42L
        )
        assertEquals("EUtok12345sec678", token.compositeToken)

        assertEquals("EU", SmartLifeImporter.inferRegionFromEndpoint("https://apigw.iotbing.com"))
        assertEquals("EU", SmartLifeImporter.inferRegionFromEndpoint("https://openapi.tuyaeu.com"))
        assertEquals("AZ", SmartLifeImporter.inferRegionFromEndpoint("https://openapi.tuyaus.com"))
        assertEquals("IN", SmartLifeImporter.inferRegionFromEndpoint("https://openapi.tuyain.com"))
        assertEquals("AY", SmartLifeImporter.inferRegionFromEndpoint("https://openapi.tuyacn.com"))

        val parsedJson = Json.parseToJsonElement(
            """{"region":"EU","token":"abcd1234","secret":"wxyz"}"""
        ).jsonObject
        val parsed = SmartLifeImporter.parsePairingTokenResult(parsedJson, homeId = 99L, fallbackRegion = "AZ")
        assertEquals(SmartLifePairingToken("EU", "abcd1234", "wxyz", 99L), parsed)
    }

    @Test
    fun buildEzPacketLengthsRejectsTotalPayloadOver255Bytes() {
        val longSsid = "S".repeat(120)
        val longPass = "P".repeat(120)
        val longToken = "T".repeat(30)
        var threw = false
        try {
            TuyaWifiProvisioner.buildEzPacketLengths(longSsid, longPass, longToken)
        } catch (_: IllegalArgumentException) {
            threw = true
        }
        assertTrue("Expected IllegalArgumentException for >255B EZ payload", threw)
    }

    @Test
    fun provisionEmitsErrorPhaseInsteadOfThrowingOnInvalidEzPayload() = runBlocking {
        val states = TuyaWifiProvisioner.provision(
            ProvisioningRequest(
                mode = PairingMode.EZ,
                ssid = "S".repeat(130),
                password = "P".repeat(130),
                manualToken = "EU123456"
            )
        ).toList()

        val last = states.last()
        assertEquals(PairingPhase.ERROR, last.phase)
        assertTrue(!last.errorMessage.isNullOrBlank())
    }
}
