package com.voltlite.app.protocol

import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceType
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Base64

class ImportersTest {

    @Test
    fun cloudParseDeviceInfoResponseParsesCompletePayload() {
        val raw = """
            {
              "success": true,
              "result": {
                "name": "Multiprise Salon",
                "local_key": "0123456789abcdef",
                "category": "pc",
                "status": [
                  {"code": "switch_3", "value": false},
                  {"code": "switch_1", "value": true},
                  {"code": "cur_power", "value": 120},
                  {"code": "switch_2", "value": false}
                ]
              }
            }
        """.trimIndent()

        val info = TuyaCloudImporter.parseDeviceInfoResponse("dev-001", raw)
        assertEquals("dev-001", info.deviceId)
        assertEquals("Multiprise Salon", info.name)
        assertEquals("0123456789abcdef", info.localKey)
        assertEquals("pc", info.category)
        assertEquals(
            listOf(
                ChannelConfig(1, "Principal", "switch_1"),
                ChannelConfig(2, "Canal 2", "switch_2"),
                ChannelConfig(3, "Canal 3", "switch_3")
            ),
            info.channels
        )
    }

    @Test
    fun cloudParseDeviceInfoResponseAppliesDefaultsForOptionalFields() {
        val raw = """{"success":true,"result":{"local_key":"abcdef0123456789"}}"""
        val info = TuyaCloudImporter.parseDeviceInfoResponse("dev-minimal", raw)
        assertEquals("dev-minimal", info.deviceId)
        assertEquals("Appareil Tuya", info.name)
        assertEquals("abcdef0123456789", info.localKey)
        assertEquals("", info.category)
        assertEquals(listOf(ChannelConfig(1, "Principal", "switch_1")), info.channels)
    }

    @Test
    fun cloudParseDeviceInfoResponseThrowsOnApiErrorsAndMissingFields() {
        val apiMsgErr = runCatching {
            TuyaCloudImporter.parseDeviceInfoResponse("d1", """{"success":false,"msg":"permission deny"}""")
        }.exceptionOrNull()
        assertEquals("permission deny", apiMsgErr?.message)

        val apiDefaultErr = runCatching {
            TuyaCloudImporter.parseDeviceInfoResponse("d1", """{"success":false}""")
        }.exceptionOrNull()
        assertEquals("Appareil introuvable", apiDefaultErr?.message)

        val missingResultErr = runCatching {
            TuyaCloudImporter.parseDeviceInfoResponse("d1", """{"success":true}""")
        }.exceptionOrNull()
        assertEquals("Réponse Tuya vide", missingResultErr?.message)

        val missingKeyErr = runCatching {
            TuyaCloudImporter.parseDeviceInfoResponse("d1", """{"success":true,"result":{"name":"Prise"}}""")
        }.exceptionOrNull()
        assertEquals("local_key absente", missingKeyErr?.message)

        assertTrue(
            runCatching {
                TuyaCloudImporter.parseDeviceInfoResponse("d1", "<<<invalid json>>>")
            }.isFailure
        )
    }

    @Test
    fun cloudBuildSignStringAndComputeSignatureMatchExpectedFormat() {
        val emptySign = TuyaCloudImporter.buildSignString("GET", "/v1.0/token?grant_type=1")
        assertEquals(
            "GET\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n\n/v1.0/token?grant_type=1",
            emptySign
        )

        val bodyBytes = """{"commands":[]}""".toByteArray(Charsets.UTF_8)
        val nonEmptySign = TuyaCloudImporter.buildSignString("POST", "/v1.0/devices/d1/commands", bodyBytes)
        assertTrue(nonEmptySign.startsWith("POST\n${TuyaCrypto.sha256Hex(bodyBytes)}\n\n/v1.0/devices/d1/commands"))

        val sigNull = TuyaCloudImporter.computeSignature("cid", "sec", "1700000000000", null, "GET", "/v1.0/x")
        val sigEmpty = TuyaCloudImporter.computeSignature("cid", "sec", "1700000000000", "", "GET", "/v1.0/x")
        val sigWithTok = TuyaCloudImporter.computeSignature("cid", "sec", "1700000000000", "tok123", "GET", "/v1.0/x")

        assertEquals(sigNull, sigEmpty)
        assertNotEquals(sigNull, sigWithTok)
        assertEquals(64, sigWithTok.length)
        assertEquals(sigWithTok.uppercase(), sigWithTok)

        assertEquals("https://openapi.tuyaeu.com", TuyaCloudRegion.EU.baseUrl)
        assertEquals("https://openapi.tuyaus.com", TuyaCloudRegion.US.baseUrl)
        assertEquals("https://openapi.tuyacn.com", TuyaCloudRegion.CN.baseUrl)
        assertEquals("https://openapi.tuyain.com", TuyaCloudRegion.IN.baseUrl)
    }

    @Test
    fun smartLifeParseChannelsFromStatusHandlesDeduplicationSortingAndFallbacks() {
        val defaultChannel = listOf(ChannelConfig(1, "Principal", "switch_1"))
        assertEquals(defaultChannel, SmartLifeImporter.parseChannelsFromStatus(null))
        assertEquals(defaultChannel, SmartLifeImporter.parseChannelsFromStatus(Json.parseToJsonElement("[]").jsonArray))

        val onlyNonSwitch = Json.parseToJsonElement(
            """[{"code":"cur_power"},{"code":"countdown_1"},{"code":"switch_all"},{"code":"switch_backlight"}]"""
        ).jsonArray
        assertEquals(defaultChannel, SmartLifeImporter.parseChannelsFromStatus(onlyNonSwitch))

        val mixed = Json.parseToJsonElement(
            """[
                {"code":"switch_led"},
                {"code":"switch_1"},
                {"code":"switch"},
                {"code":"switch_4"},
                {"code":"switch_2"},
                {"code":"switch_2"},
                {"code":"switch_usb1"},
                {"code":"percent_control"}
            ]"""
        ).jsonArray
        assertEquals(
            listOf(
                ChannelConfig(1, "Principal", "switch_led"),
                ChannelConfig(2, "Canal 2", "switch_2"),
                ChannelConfig(4, "Canal 4", "switch_4")
            ),
            SmartLifeImporter.parseChannelsFromStatus(mixed)
        )
    }

    @Test
    fun smartLifeMapCategoryToDeviceTypeCoversAllBranchesAndCaseInsensitivity() {
        assertEquals(DeviceType.ROLLER_SHUTTER, SmartLifeImporter.mapCategoryToDeviceType("cl", emptyList()))
        assertEquals(DeviceType.ROLLER_SHUTTER, SmartLifeImporter.mapCategoryToDeviceType("CLKG", listOf(1, 2, 3, 4)))
        assertEquals(DeviceType.ROLLER_SHUTTER, SmartLifeImporter.mapCategoryToDeviceType("Mc", listOf(1)))

        assertEquals(DeviceType.POWER_STRIP, SmartLifeImporter.mapCategoryToDeviceType("PC", emptyList()))
        assertEquals(DeviceType.POWER_STRIP, SmartLifeImporter.mapCategoryToDeviceType("pc", listOf(1)))

        assertEquals(DeviceType.WALL_SWITCH, SmartLifeImporter.mapCategoryToDeviceType("kg", listOf(1)))
        assertEquals(DeviceType.WALL_SWITCH, SmartLifeImporter.mapCategoryToDeviceType("TDQ", listOf(1, 2)))
        assertEquals(DeviceType.POWER_STRIP, SmartLifeImporter.mapCategoryToDeviceType("kg", listOf(1, 2, 3)))
        assertEquals(DeviceType.POWER_STRIP, SmartLifeImporter.mapCategoryToDeviceType("tdq", listOf(1, 2, 3, 4)))

        assertEquals(DeviceType.SMART_PLUG, SmartLifeImporter.mapCategoryToDeviceType("cz", listOf(1, 2)))
        assertEquals(DeviceType.POWER_STRIP, SmartLifeImporter.mapCategoryToDeviceType("cz", listOf(1, 2, 3)))
        assertEquals(DeviceType.SMART_PLUG, SmartLifeImporter.mapCategoryToDeviceType("unknown", emptyList()))
    }

    @Test
    fun smartLifeCryptoAndSigningHelpersEdgeCases() {
        val hashKey = "0123456789abcdef0123456789abcdef"
        val secretA = SmartLifeImporter.generateSecret("rid-a", hashKey)
        val secretB = SmartLifeImporter.generateSecret("rid-b", hashKey)
        assertEquals(16, secretA.length)
        assertEquals(secretA, SmartLifeImporter.generateSecret("rid-a", hashKey))
        assertNotEquals(secretA, secretB)

        val unicodeJson = """{"name":"Volet Séjour — Étage 2"}"""
        val enc1 = SmartLifeImporter.aesGcmEncrypt(unicodeJson, secretA)
        val enc2 = SmartLifeImporter.aesGcmEncrypt(unicodeJson, secretA)
        assertNotEquals(enc1, enc2) // fresh random nonce
        assertEquals(unicodeJson, SmartLifeImporter.aesGcmDecrypt(enc1, secretA))
        assertEquals(unicodeJson, SmartLifeImporter.aesGcmDecrypt(enc2, secretA))

        // Wrong secret fails GCM auth
        assertTrue(runCatching { SmartLifeImporter.aesGcmDecrypt(enc1, secretB) }.isFailure)

        // Payload <= 12 bytes fails length guard
        val tooShort = Base64.getEncoder().encodeToString(ByteArray(12))
        assertTrue(runCatching { SmartLifeImporter.aesGcmDecrypt(tooShort, secretA) }.isFailure)

        // restfulSign is order-independent for headers and ignores empty/unknown headers
        val sign1 = SmartLifeImporter.restfulSign(
            hashKey = hashKey,
            queryEncdata = "q1",
            bodyEncdata = "b1",
            headers = linkedMapOf(
                "X-token" to "tok",
                "X-appKey" to "app",
                "X-sid" to "",
                "X-ignored" to "nope",
                "X-time" to "123",
                "X-requestId" to "rid"
            )
        )
        val sign2 = SmartLifeImporter.restfulSign(
            hashKey = hashKey,
            queryEncdata = "q1",
            bodyEncdata = "b1",
            headers = linkedMapOf(
                "X-appKey" to "app",
                "X-requestId" to "rid",
                "X-time" to "123",
                "X-token" to "tok"
            )
        )
        assertEquals(sign1, sign2)

        val signDiffBody = SmartLifeImporter.restfulSign(
            hashKey = hashKey,
            queryEncdata = "q1",
            bodyEncdata = "b2",
            headers = mapOf("X-appKey" to "app", "X-requestId" to "rid", "X-time" to "123", "X-token" to "tok")
        )
        assertNotEquals(sign1, signDiffBody)
    }
}
