package com.voltlite.app.protocol

import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.ShutterDirection
import com.voltlite.app.model.TuyaProtocolVersion
import com.voltlite.app.protocol.TuyaCrypto.toHexString
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.InputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class TuyaProtocolTest {

    private val testKeyStr = "1234567890abcdef"
    private val testKey = testKeyStr.toByteArray(Charsets.UTF_8)
    private val altKey = "fedcba0987654321".toByteArray(Charsets.UTF_8)
    private val testDevId = "58063204bcddc281aabc"

    private class LoopbackTuyaServer(
        private val onClient: (acceptIndex: Int, sock: Socket) -> Unit
    ) : AutoCloseable {
        val server = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        val acceptCount = AtomicInteger(0)
        val closedCount = AtomicInteger(0)
        val running = AtomicBoolean(true)
        val port: Int get() = server.localPort

        private val thread = Thread {
            while (running.get() && !server.isClosed) {
                val sock = try {
                    server.accept()
                } catch (_: Exception) {
                    break
                }
                val idx = acceptCount.incrementAndGet()
                try {
                    onClient(idx, sock)
                } catch (_: Exception) {
                } finally {
                    runCatching { sock.close() }
                    closedCount.incrementAndGet()
                }
            }
        }.apply {
            isDaemon = true
            start()
        }

        override fun close() {
            running.set(false)
            runCatching { server.close() }
            thread.join(1_000L)
        }
    }

    @Test
    fun aesEcbRoundTrip() {
        val plain = """{"dps":{"1":true}}""".toByteArray(Charsets.UTF_8)
        assertArrayEquals(plain, TuyaCrypto.aesEcbDecrypt(TuyaCrypto.aesEcbEncrypt(plain, testKey), testKey))
    }

    @Test
    fun cryptoThreadLocalKeySwitchingAndRecovery() {
        val specA = TuyaCrypto.createAesKey(testKey)
        val specB = TuyaCrypto.createAesKey(altKey)
        val plainA = """{"dps":{"1":"open"}}""".toByteArray(Charsets.UTF_8)
        val plainB = """{"dps":{"1":"close","2":50}}""".toByteArray(Charsets.UTF_8)

        val encA1 = TuyaCrypto.aesEcbEncrypt(plainA, testKey)
        val encA2 = TuyaCrypto.aesEcbEncrypt(plainA, specA)
        val encB1 = TuyaCrypto.aesEcbEncrypt(plainB, altKey)
        val encB2 = TuyaCrypto.aesEcbEncrypt(plainB, specB)
        assertArrayEquals(encA1, encA2)
        assertArrayEquals(encB1, encB2)
        assertArrayEquals(plainA, TuyaCrypto.aesEcbDecrypt(encA1, specA))
        assertArrayEquals(plainB, TuyaCrypto.aesEcbDecrypt(encB1, specB))
        assertArrayEquals(plainA, TuyaCrypto.aesEcbDecrypt(encA2, testKey))

        // Corrupt block triggers BadPaddingException; ThreadLocal cache must recover cleanly.
        assertTrue(runCatching { TuyaCrypto.aesEcbDecrypt(ByteArray(16) { 0x5A }, specA) }.isFailure)
        assertArrayEquals(plainA, TuyaCrypto.aesEcbDecrypt(encA1, specA))
        assertArrayEquals(plainB, TuyaCrypto.aesEcbDecrypt(encB1, altKey))

        val hmacSpecA = TuyaCrypto.createHmacKey(testKey)
        val hmacSpecB = TuyaCrypto.createHmacKey(altKey)
        val padded = byteArrayOf(9, 9) + plainA + byteArrayOf(8, 8)
        assertArrayEquals(
            TuyaCrypto.hmacSha256(plainA, testKey),
            TuyaCrypto.hmacSha256(padded, 2, plainA.size, hmacSpecA)
        )
        assertArrayEquals(
            TuyaCrypto.hmacSha256(plainB, altKey),
            TuyaCrypto.hmacSha256(plainB, 0, plainB.size, hmacSpecB)
        )
        assertArrayEquals(
            TuyaCrypto.hmacSha256(plainA, testKey),
            TuyaCrypto.hmacSha256(plainA, 0, plainA.size, testKey)
        )
    }

    @Test
    fun cryptoThreadLocalConcurrentSafety() {
        val threads = 6
        val pool = Executors.newFixedThreadPool(threads)
        val failure = AtomicReference<Throwable?>(null)
        val latch = CountDownLatch(threads)
        try {
            repeat(threads) { tid ->
                pool.execute {
                    try {
                        val key = if (tid % 2 == 0) testKey else altKey
                        val spec = TuyaCrypto.createAesKey(key)
                        val hmacSpec = TuyaCrypto.createHmacKey(key)
                        repeat(100) { i ->
                            val msg = """{"t":$tid,"i":$i,"dps":{"1":${i % 2 == 0}}}""".toByteArray(Charsets.UTF_8)
                            assertArrayEquals(msg, TuyaCrypto.aesEcbDecrypt(TuyaCrypto.aesEcbEncrypt(msg, spec), spec))
                            assertArrayEquals(
                                TuyaCrypto.hmacSha256(msg, key),
                                TuyaCrypto.hmacSha256(msg, 0, msg.size, hmacSpec)
                            )
                            assertEquals(
                                TuyaCrypto.crc32(msg),
                                TuyaCrypto.crc32(byteArrayOf(0) + msg + byteArrayOf(0), 1, msg.size)
                            )
                        }
                    } catch (t: Throwable) {
                        failure.compareAndSet(null, t)
                    } finally {
                        latch.countDown()
                    }
                }
            }
            assertTrue(latch.await(10, TimeUnit.SECONDS))
            failure.get()?.let { throw AssertionError("Concurrent crypto failure", it) }
        } finally {
            pool.shutdownNow()
        }
    }

    @Test
    fun constantTimeEqualsChecksExactSlices() {
        val a = byteArrayOf(1, 2, 3, 4, 5)
        val b = byteArrayOf(9, 2, 3, 4, 0)
        assertTrue(TuyaCrypto.constantTimeEquals(a, 1, b, 1, 3))
        assertFalse(TuyaCrypto.constantTimeEquals(a, 1, b, 1, 4))
    }

    @Test
    fun udpBroadcastKeyIs16Bytes() {
        assertEquals(16, TuyaCrypto.UDP_BROADCAST_KEY.size)
    }

    @Test
    fun v33EncodeDecodeRoundTrip() {
        val json = """{"devId":"dev123","dps":{"1":true,"9":600}}"""
        val payload = json.toByteArray(Charsets.UTF_8)
        val frame = TuyaPacket.encodeV33(42, TuyaPacket.CMD_CONTROL, payload, testKey)
        val frameFast = TuyaPacket.encodeV33(42, TuyaPacket.CMD_CONTROL, payload, TuyaCrypto.createAesKey(testKey))
        assertArrayEquals(frame, frameFast)
        assertEquals(TuyaPacket.PREFIX, TuyaPacket.readIntBE(frame, 0))

        val extracted = TuyaPacket.extractCompleteFrame(frame)
        assertNotNull(extracted)
        assertEquals(frame.size, extracted!!.first.size)
        assertEquals(0, extracted.second.size)

        val respFrame = buildCrcResponseFrame(42, TuyaPacket.CMD_STATUS, 0, frame.copyOfRange(16, frame.size - 8))
        val decoded = TuyaPacket.decode(respFrame, testKey, TuyaProtocolVersion.V3_3)
        assertEquals(42, decoded.seqNo)
        assertEquals(0, decoded.returnCode)
        assertEquals(json, decoded.jsonText)
    }

    @Test
    fun v34EncodeDecodeAndTamperedHmacRejection() {
        val json = """{"protocol":5,"t":1700000000,"data":{"dps":{"1":false}}}"""
        val payload = json.toByteArray(Charsets.UTF_8)
        val frame = TuyaPacket.encodeV34(7, TuyaPacket.CMD_CONTROL_NEW, payload, testKey)
        val frameFast = TuyaPacket.encodeV34(
            7,
            TuyaPacket.CMD_CONTROL_NEW,
            payload,
            TuyaCrypto.createAesKey(testKey),
            TuyaCrypto.createHmacKey(testKey)
        )
        assertArrayEquals(frame, frameFast)

        val extracted = TuyaPacket.extractCompleteFrame(frame + byteArrayOf(1, 2, 3))
        assertNotNull(extracted)
        assertEquals(frame.size, extracted!!.first.size)
        assertEquals(3, extracted.second.size)

        val header34 = "3.4".toByteArray(Charsets.US_ASCII) + ByteArray(12)
        val respEnc = TuyaCrypto.aesEcbEncrypt(header34 + payload, testKey)
        val respFrame = buildV34ResponseFrame(7, TuyaPacket.CMD_STATUS, 0, respEnc, testKey)
        val decoded = TuyaPacket.decode(respFrame, testKey, TuyaProtocolVersion.V3_4)
        assertEquals(7, decoded.seqNo)
        assertEquals(0, decoded.returnCode)
        assertEquals(json, decoded.jsonText)
        assertEquals(false, TuyaPacket.parseDpsFromJson(decoded.jsonText!!)[1]?.boolean)

        val tampered = respFrame.copyOf().apply {
            this[size - 10] = (this[size - 10].toInt() xor 0x01).toByte()
        }
        assertTrue(runCatching { TuyaPacket.decode(tampered, testKey, TuyaProtocolVersion.V3_4) }.isFailure)
    }

    @Test
    fun extractCompleteFrameReturnsNullOnPartial() {
        val frame = TuyaPacket.encodeV33(1, TuyaPacket.CMD_HEART_BEAT, ByteArray(0), testKey)
        assertNull(TuyaPacket.extractCompleteFrame(frame.copyOfRange(0, frame.size - 2)))
    }

    @Test
    fun parseDpsFromJsonExtractsTypes() {
        val dps = TuyaPacket.parseDpsFromJson("""{"dps":{"1":true,"2":75,"19":1184}}""")
        assertEquals(true, dps[1]?.boolean)
        assertEquals(75, dps[2]?.int)
        assertEquals(1184, dps[19]?.int)
    }

    @Test
    fun fastJsonBuildersEscapeAndMatchSchema() {
        val weirdId = """dev"1\2"""
        val qObj = Json.parseToJsonElement(TuyaPacket.buildQueryJson(weirdId, 1700000123L)).jsonObject
        assertEquals(weirdId, qObj["gwId"]?.jsonPrimitive?.content)
        assertEquals(weirdId, qObj["devId"]?.jsonPrimitive?.content)
        assertEquals(weirdId, qObj["uid"]?.jsonPrimitive?.content)
        assertEquals("1700000123", qObj["t"]?.jsonPrimitive?.content)

        val ctrlStr = TuyaPacket.buildControlJson(
            deviceId = weirdId,
            dps = mapOf("1" to JsonPrimitive("open"), "2" to JsonPrimitive(42), "3" to JsonPrimitive(true)),
            timestampSec = 1700000456L,
            isV34 = false
        )
        val ctrlInt = TuyaJsonCodec.buildControlJsonIntKeys(
            deviceId = weirdId,
            dps = linkedMapOf(1 to JsonPrimitive("open"), 2 to JsonPrimitive(42), 3 to JsonPrimitive(true)),
            timestampSec = 1700000456L,
            isV34 = false
        )
        assertEquals(ctrlStr, ctrlInt)
        val parsed = TuyaJsonCodec.parseResponse(ctrlInt)
        assertEquals(weirdId, parsed.devId)
        assertEquals("open", parsed.dps[1]?.content)
        assertEquals(42, parsed.dps[2]?.int)
        assertEquals(true, parsed.dps[3]?.boolean)

        val ctrlV34 = TuyaJsonCodec.buildControlJsonIntKeys(
            deviceId = testDevId,
            dps = mapOf(1 to JsonPrimitive(false)),
            timestampSec = 1700000789L,
            isV34 = true
        )
        assertEquals(5, Json.parseToJsonElement(ctrlV34).jsonObject["protocol"]?.jsonPrimitive?.int)
        assertEquals(false, TuyaJsonCodec.parseResponse(ctrlV34).dps[1]?.boolean)
    }

    @Test
    fun requireApiSuccessValidatesAndThrowsServerMessage() {
        val ok = TuyaJsonCodec.requireApiSuccess("""{"success":true,"result":{"k":"v"}}""", "fallback")
        assertEquals("v", ok["result"]?.jsonObject?.get("k")?.jsonPrimitive?.content)

        val serverErr = runCatching {
            TuyaJsonCodec.requireApiSuccess("""{"success":false,"msg":"token expiré"}""", "fallback")
        }.exceptionOrNull()
        assertEquals("token expiré", serverErr?.message)

        val fallbackErr = runCatching {
            TuyaJsonCodec.requireApiSuccess("""{"success":false}""", "fallback")
        }.exceptionOrNull()
        assertEquals("fallback", fallbackErr?.message)
    }

    @Test
    fun cloudSignatureIs64HexChars() {
        val sig = TuyaCloudImporter.computeSignature(
            accessId = "client123",
            accessSecret = "secret456",
            timestampMs = "1700000000000",
            accessToken = null,
            method = "GET",
            pathWithQuery = "/v1.0/token?grant_type=1"
        )
        assertEquals(64, sig.length)
        assertEquals(sig.uppercase(), sig)
    }

    @Test
    fun smartLifeAesGcmRoundTrip() {
        val secret = SmartLifeImporter.generateSecret("rid-1234", "0123456789abcdef0123456789abcdef")
        assertEquals(16, secret.length)
        val json = """{"homeId":"998877"}"""
        assertEquals(json, SmartLifeImporter.aesGcmDecrypt(SmartLifeImporter.aesGcmEncrypt(json, secret), secret))
    }

    @Test
    fun smartLifeRestfulSignIs64LowercaseHex() {
        val sign = SmartLifeImporter.restfulSign(
            hashKey = "0123456789abcdef0123456789abcdef",
            queryEncdata = "abc",
            bodyEncdata = "",
            headers = mapOf(
                "X-appKey" to SmartLifeImporter.CLIENT_ID,
                "X-requestId" to "rid-1",
                "X-time" to "1700000000000",
                "X-token" to "tok-1"
            )
        )
        assertEquals(64, sign.length)
        assertEquals(sign.lowercase(), sign)
    }

    @Test
    fun smartLifeCategoryMapping() {
        assertEquals(DeviceType.SMART_PLUG, SmartLifeImporter.mapCategoryToDeviceType("cz", listOf(1)))
        assertEquals(DeviceType.POWER_STRIP, SmartLifeImporter.mapCategoryToDeviceType("pc", listOf(1, 2, 3, 4)))
        assertEquals(DeviceType.WALL_SWITCH, SmartLifeImporter.mapCategoryToDeviceType("kg", listOf(1, 2)))
        assertEquals(DeviceType.ROLLER_SHUTTER, SmartLifeImporter.mapCategoryToDeviceType("cl", emptyList()))
    }

    @Test
    fun privateLanIpDetection() {
        assertTrue(HybridDeviceController.isPrivateLanIp("192.168.1.42"))
        assertTrue(HybridDeviceController.isPrivateLanIp("10.0.0.15"))
        assertTrue(HybridDeviceController.isPrivateLanIp("172.16.0.5"))
        assertTrue(HybridDeviceController.isPrivateLanIp("172.31.255.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("172.15.0.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("172.32.0.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("82.64.120.11"))
        assertFalse(HybridDeviceController.isPrivateLanIp(""))
    }

    @Test
    fun parseIpv4SocketAddressHandlesValidAndInvalid() {
        val addr = TuyaTransport.parseIpv4SocketAddress("192.168.1.12", 6668)
        assertNotNull(addr)
        assertEquals("192.168.1.12", addr!!.address.hostAddress)
        assertEquals(6668, addr.port)
        assertNull(TuyaTransport.parseIpv4SocketAddress("256.0.0.1", 6668))
        assertNull(TuyaTransport.parseIpv4SocketAddress("192.168.1", 6668))
        assertNull(TuyaTransport.parseIpv4SocketAddress("device.local", 6668))
    }

    @Test
    fun udpFrameParsesWithoutReturnCode16ByteHeader() {
        val json = """{"ip":"192.168.1.88","gwId":"58063204bcddc281aabc","productKey":"pk1","version":"3.3"}"""
        val frame = TuyaPacket.encodeV33(1, TuyaPacket.CMD_UDP_NEW, json.toByteArray(Charsets.UTF_8), TuyaCrypto.UDP_BROADCAST_KEY)
        val parsed = TuyaLanDiscovery.parseUdpFrame(frame, encrypted = true, fallbackIp = null)
        assertNotNull(parsed)
        assertEquals("192.168.1.88", parsed!!.ip)
        assertEquals("58063204bcddc281aabc", parsed.gwId)
    }

    @Test
    fun udpV35AesGcmFrameParsesCleanly() {
        val json = """{"ip":"192.168.1.99","gwId":"v35dev","productKey":"pk35","version":"3.5"}"""
        val prefix = byteArrayOf(0x00, 0x00, 0x66, 0x99.toByte())
        val aad = ByteArray(14) { (it + 1).toByte() }
        val iv = ByteArray(12) { (it + 10).toByte() }
        val cipherAndTag = TuyaCrypto.aesGcmEncrypt(ByteArray(4) + json.toByteArray(Charsets.UTF_8), TuyaCrypto.UDP_BROADCAST_KEY, iv, aad)
        val frame = prefix + aad + iv + cipherAndTag + byteArrayOf(0x00, 0x00, 0x99.toByte(), 0x66)

        val parsed = TuyaLanDiscovery.parseUdpFrame(frame, encrypted = true, fallbackIp = null)
        assertNotNull(parsed)
        assertEquals("192.168.1.99", parsed!!.ip)
        assertEquals("v35dev", parsed.gwId)
        assertEquals("3.5", parsed.version)
    }

    @Test
    fun v31ControlEncodeMatchesReferenceSignatureAndRoundTrips() {
        val json = """{"devId":"58063204bcddc281aabc","dps":{"1":"1"}}"""
        val payload = json.toByteArray(Charsets.UTF_8)
        val frame = TuyaPacket.encodeV31(3, TuyaPacket.CMD_CONTROL, payload, testKey)
        val refB64 = Base64.getEncoder().encodeToString(TuyaCrypto.aesEcbEncrypt(payload, testKey))
        val refSig = TuyaCrypto.md5("data=$refB64||lpv=3.1||$testKeyStr".toByteArray(Charsets.UTF_8))
            .toHexString()
            .substring(8, 24)
        assertEquals("3.1$refSig$refB64", frame.copyOfRange(16, frame.size - 8).toString(Charsets.UTF_8))

        val respFrame = buildCrcResponseFrame(3, TuyaPacket.CMD_STATUS, 0, frame.copyOfRange(16, frame.size - 8))
        val decoded = TuyaPacket.decode(respFrame, testKey, TuyaProtocolVersion.V3_1)
        assertEquals(0, decoded.returnCode)
        assertEquals(json, decoded.jsonText)
    }

    @Test
    fun localOnlyModeNeverCallsCloudTokenProvider() = runBlocking {
        val tokenCalls = AtomicInteger(0)
        val childJob = Job()
        val controller = HybridDeviceController(
            config = shutterConfig(TuyaProtocolVersion.V3_1, ip = ""),
            scope = CoroutineScope(coroutineContext + childJob),
            tokenProvider = { tokenCalls.incrementAndGet(); null },
            onTokenUpdated = {},
            localOnlyProvider = { true }
        )
        controller.connect()
        controller.refresh()
        controller.preWarm(1_000L)
        controller.setDps(mapOf(1 to JsonPrimitive("1")))
        controller.releaseWarmSocket()
        controller.disconnect()
        childJob.cancel()

        assertEquals(0, tokenCalls.get())
        assertEquals(ConnectionState.OFFLINE, controller.state.value.connectionState)
    }

    @Test
    fun fastHexEncodingMatchesExpected() {
        assertEquals("000a7fff", byteArrayOf(0x00, 0x0a, 0x7f, 0xff.toByte()).toHexString())
    }

    @Test
    fun protocolVersionFromCodeParsesCleanly() {
        assertEquals(TuyaProtocolVersion.V3_1, TuyaProtocolVersion.fromCode("3.1"))
        assertEquals(TuyaProtocolVersion.V3_3, TuyaProtocolVersion.fromCode("3.3"))
        assertEquals(TuyaProtocolVersion.V3_4, TuyaProtocolVersion.fromCode("3.4"))
        assertEquals(TuyaProtocolVersion.V3_3, TuyaProtocolVersion.fromCode("unknown"))
    }

    @Test
    fun resolveShutterDirectionHandlesNumericAndText() {
        val cfg = DeviceConfig(
            id = "s1",
            name = "Volet",
            room = "Chambre",
            type = DeviceType.ROLLER_SHUTTER,
            shutterOpenValue = "1",
            shutterCloseValue = "2",
            shutterStopValue = "3"
        )
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection("1", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.CLOSING, cfg.resolveShutterDirection("2", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.IDLE, cfg.resolveShutterDirection("3", ShutterDirection.OPENING))
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection("OPEN", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.CLOSING, cfg.resolveShutterDirection("off", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection(null, ShutterDirection.OPENING))
    }

    @Test
    fun crc32SliceMatchesCopyOfRange() {
        val buf = byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8)
        assertEquals(TuyaCrypto.crc32(buf.copyOfRange(0, 5)), TuyaCrypto.crc32(buf, 0, 5))
    }

    @Test
    fun tuyaCloudRegionIncludesIndia() {
        assertEquals("https://openapi.tuyain.com", TuyaCloudRegion.IN.baseUrl)
    }

    @Test
    fun extractCompleteFrameResyncsPastLargeGarbageIteratively() {
        val valid = TuyaPacket.encodeV33(1, TuyaPacket.CMD_HEART_BEAT, ByteArray(0), testKey)
        val badHeader = byteArrayOf(
            0x00, 0x00, 0x55, 0xAA.toByte(),
            0x00, 0x00, 0x00, 0x01,
            0x00, 0x00, 0x00, 0x09,
            0x0F, 0x00, 0x00, 0x00 // invalid length > 65536
        )
        val bigGarbage = ByteArray(16 * 1024).apply {
            for (i in indices step badHeader.size) System.arraycopy(badHeader, 0, this, i, badHeader.size)
        }
        val extracted = TuyaPacket.extractCompleteFrame(bigGarbage + valid)
        assertNotNull(extracted)
        assertArrayEquals(valid, extracted!!.first)
        assertEquals(0, extracted.second.size)
    }

    @Test
    fun extractDevIdFromJsonParsesTopLevelDevId() {
        assertEquals("devABC", TuyaPacket.extractDevIdFromJson("""{"devId":"devABC","dps":{"1":true}}"""))
        assertNull(TuyaPacket.extractDevIdFromJson("""{"dps":{"1":true}}"""))
    }

    @Test
    fun stateReducerPreservesReferencesWhenLocalDpsUnchanged() {
        val cfg = plugConfig()
        val first = DeviceStateReducer.applyLocalDps(
            DeviceStateReducer.initialState(cfg),
            cfg,
            mapOf(1 to JsonPrimitive(true)),
            rttMs = 12
        )
        val unchanged = DeviceStateReducer.applyLocalDps(first, cfg, mapOf(1 to JsonPrimitive(true)), rttMs = 12)
        assertSame(first, unchanged)
        assertSame(first.channelStates, unchanged.channelStates)
        assertSame(first.power, unchanged.power)
    }

    @Test
    fun stateReducerCapsWattHistoryAt24Samples() {
        val cfg = plugConfig()
        var st = DeviceStateReducer.initialState(cfg)
        for (i in 1..30) {
            st = DeviceStateReducer.applyLocalDps(
                st,
                cfg,
                mapOf(19 to JsonPrimitive(i * 10), 20 to JsonPrimitive(2315), 18 to JsonPrimitive(420)),
                rttMs = null
            )
        }
        assertEquals(24, st.power.historyWatts.size)
        assertEquals(7f, st.power.historyWatts.first(), 0.01f)
        assertEquals(30f, st.power.historyWatts.last(), 0.01f)
        assertEquals(231.5, st.power.voltage, 0.01)
        assertEquals(420, st.power.currentMa)
    }

    @Test
    fun stateReducerAppliesCloudStatusAndOptimisticDps() {
        val plug = plugConfig()
        val cloudState = DeviceStateReducer.applyCloudStatus(
            DeviceStateReducer.initialState(plug),
            plug,
            mapOf(
                "switch_led" to JsonPrimitive(true),
                "cur_power" to JsonPrimitive(125),
                "countdown_1" to JsonPrimitive(300),
                "percent_state" to JsonPrimitive(120),
                "control" to JsonPrimitive("open")
            ),
            rttMs = 45
        )
        assertEquals(ConnectionState.CLOUD, cloudState.connectionState)
        assertEquals(45, cloudState.latencyMs)
        assertEquals(true, cloudState.channelStates[1])
        assertEquals(12.5, cloudState.power.watts, 0.01)
        assertEquals(300, cloudState.countdownSeconds[1])
        assertEquals(100, cloudState.shutterPosition)
        assertEquals(ShutterDirection.OPENING, cloudState.shutterMoving)

        val optimistic = DeviceStateReducer.applyOptimisticDps(
            cloudState,
            plug,
            mapOf(1 to JsonPrimitive(false))
        )
        assertEquals(false, optimistic.channelStates[1])
    }

    @Test
    fun localClientV31BurstWarmReuseAndCoalescedAck() = runBlocking {
        val receivedCmds = CopyOnWriteArrayList<Int>()
        LoopbackTuyaServer { _, sock ->
            sock.soTimeout = 2_000
            val input = sock.getInputStream()
            val out = sock.getOutputStream()
            while (!sock.isClosed) {
                val frame = readFrameBlocking(input) ?: break
                val seq = TuyaPacket.readIntBE(frame, 4)
                val cmd = TuyaPacket.readIntBE(frame, 8)
                receivedCmds += cmd
                when (cmd) {
                    TuyaPacket.CMD_DP_QUERY -> {
                        val json = """{"devId":"$testDevId","dps":{"1":"stop","2":50}}"""
                        out.write(buildCrcResponseFrame(seq, TuyaPacket.CMD_DP_QUERY, 0, json.toByteArray(Charsets.UTF_8)))
                        out.flush()
                    }
                    TuyaPacket.CMD_CONTROL -> {
                        val ack = buildCrcResponseFrame(seq, TuyaPacket.CMD_CONTROL, 0, ByteArray(0))
                        val statusJson = """{"devId":"$testDevId","dps":{"1":"open","2":80}}"""
                        val status = buildCrcResponseFrame(seq + 100, TuyaPacket.CMD_STATUS, 0, statusJson.toByteArray(Charsets.UTF_8))
                        out.write(ack + status)
                        out.flush()
                    }
                }
            }
        }.use { srv ->
            val job = Job()
            val client = TuyaLocalClient(
                config = shutterConfig(TuyaProtocolVersion.V3_1),
                scope = CoroutineScope(Dispatchers.IO + job),
                port = srv.port,
                postCommandWarmMs = 600L,
                defaultPreWarmMs = 400L,
                warmReadTimeoutMs = 40L,
                foregroundPollIntervalMs = 60_000L
            )
            try {
                client.connect()
                awaitCondition("initial query connected") {
                    client.state.value.connectionState == ConnectionState.CONNECTED &&
                        client.state.value.shutterPosition == 50
                }
                awaitCondition("initial burst socket closed") { srv.closedCount.get() >= 1 }
                assertEquals(1, srv.acceptCount.get())
                assertNotNull(client.state.value.latencyMs)

                client.preWarm(1_200L)
                awaitCondition("preWarm opened socket") { srv.acceptCount.get() == 2 }
                client.setDps(mapOf(1 to JsonPrimitive("open")))
                awaitCondition("first control received") { receivedCmds.count { it == TuyaPacket.CMD_CONTROL } == 1 }
                client.setDps(mapOf(1 to JsonPrimitive("stop")))
                awaitCondition("second control received") { receivedCmds.count { it == TuyaPacket.CMD_CONTROL } == 2 }

                assertEquals(2, srv.acceptCount.get())
                awaitCondition("coalesced status applied") { client.state.value.shutterPosition == 80 }

                val releaseStart = System.nanoTime()
                client.releaseWarmSocket()
                awaitCondition("warm socket released fast") { srv.closedCount.get() >= 2 }
                val releaseElapsedMs = (System.nanoTime() - releaseStart) / 1_000_000L
                assertTrue("Expected fast warm release, took ${releaseElapsedMs}ms", releaseElapsedMs < 400L)
                assertEquals(ConnectionState.CONNECTED, client.state.value.connectionState)
            } finally {
                client.disconnect()
                job.cancel()
            }
        }
    }

    @Test
    fun localClientRetriesContentionAndRequeuesPendingCommand() = runBlocking {
        val controlPayloads = CopyOnWriteArrayList<String>()
        LoopbackTuyaServer { idx, sock ->
            if (idx == 1) return@LoopbackTuyaServer // simulate single-client lwIP RST/close contention
            sock.soTimeout = 1_500
            val frame = readFrameBlocking(sock.getInputStream()) ?: return@LoopbackTuyaServer
            val seq = TuyaPacket.readIntBE(frame, 4)
            if (TuyaPacket.readIntBE(frame, 8) == TuyaPacket.CMD_CONTROL) {
                val body = frame.copyOfRange(16, frame.size - 8)
                val plain = TuyaCrypto.aesEcbDecrypt(Base64.getDecoder().decode(body.copyOfRange(19, body.size)), testKey)
                controlPayloads += String(plain, Charsets.UTF_8)
                sock.getOutputStream().write(buildCrcResponseFrame(seq, TuyaPacket.CMD_CONTROL, 0, ByteArray(0)))
                sock.getOutputStream().flush()
            }
        }.use { srv ->
            val job = Job()
            val client = TuyaLocalClient(
                config = shutterConfig(TuyaProtocolVersion.V3_1),
                scope = CoroutineScope(Dispatchers.IO + job),
                port = srv.port,
                postCommandWarmMs = 150L,
                warmReadTimeoutMs = 30L,
                foregroundPollIntervalMs = 60_000L
            )
            try {
                client.setDps(mapOf(1 to JsonPrimitive("1")))
                awaitCondition("control delivered after contention retry") { controlPayloads.isNotEmpty() }
                assertTrue(srv.acceptCount.get() >= 2)
                assertTrue(controlPayloads.first().contains(""""1":"1""""))
                assertEquals(ConnectionState.CONNECTED, client.state.value.connectionState)
                awaitCondition("empty ACK updated latencyMs") { client.state.value.latencyMs != null }
            } finally {
                client.disconnect()
                job.cancel()
            }
        }
    }

    @Test
    fun localClientV34SessionNegotiationAndQuery() = runBlocking {
        val remoteNonce = ByteArray(16) { (0xA0 + it).toByte() }
        LoopbackTuyaServer { _, sock ->
            sock.soTimeout = 2_000
            val input = sock.getInputStream()
            val out = sock.getOutputStream()

            val startFrame = readFrameBlocking(input) ?: return@LoopbackTuyaServer
            val startSeq = TuyaPacket.readIntBE(startFrame, 4)
            val localNonce = TuyaCrypto.aesEcbDecrypt(startFrame.copyOfRange(16, startFrame.size - 36), testKey)
                .copyOfRange(0, 16)
            val respEnc = TuyaCrypto.aesEcbEncrypt(remoteNonce + TuyaCrypto.hmacSha256(localNonce, testKey), testKey)
            out.write(buildV34ResponseFrame(startSeq, TuyaPacket.CMD_SESS_KEY_NEG_RESP, 0, respEnc, testKey))
            out.flush()

            val finishFrame = readFrameBlocking(input) ?: return@LoopbackTuyaServer
            if (TuyaPacket.readIntBE(finishFrame, 8) != TuyaPacket.CMD_SESS_KEY_NEG_FINISH) return@LoopbackTuyaServer

            val xored = ByteArray(16) { i -> (localNonce[i].toInt() xor remoteNonce[i].toInt()).toByte() }
            val sessKey = TuyaCrypto.aesEcbEncrypt(xored, testKey).copyOfRange(0, 16)

            val queryFrame = readFrameBlocking(input) ?: return@LoopbackTuyaServer
            val statusJson = """{"devId":"$testDevId","data":{"dps":{"1":"close","3":25}}}"""
            val statusEnc = TuyaCrypto.aesEcbEncrypt(statusJson.toByteArray(Charsets.UTF_8), sessKey)
            out.write(buildV34ResponseFrame(TuyaPacket.readIntBE(queryFrame, 4), TuyaPacket.CMD_DP_QUERY_NEW, 0, statusEnc, sessKey))
            out.flush()
        }.use { srv ->
            val job = Job()
            val client = TuyaLocalClient(
                config = shutterConfig(TuyaProtocolVersion.V3_4),
                scope = CoroutineScope(Dispatchers.IO + job),
                port = srv.port,
                postCommandWarmMs = 100L,
                warmReadTimeoutMs = 30L,
                foregroundPollIntervalMs = 60_000L
            )
            try {
                client.connect()
                awaitCondition("v3.4 query connected") {
                    client.state.value.connectionState == ConnectionState.CONNECTED &&
                        client.state.value.shutterPosition == 25
                }
                assertEquals(ShutterDirection.CLOSING, client.state.value.shutterMoving)
            } finally {
                client.disconnect()
                job.cancel()
            }
        }
    }

    @Test
    fun localClientDoesZeroPeriodicBurstsInBackground() = runBlocking {
        LoopbackTuyaServer { _, sock ->
            val frame = readFrameBlocking(sock.getInputStream()) ?: return@LoopbackTuyaServer
            val json = """{"devId":"$testDevId","dps":{"1":"stop"}}"""
            sock.getOutputStream().write(
                buildCrcResponseFrame(TuyaPacket.readIntBE(frame, 4), TuyaPacket.CMD_DP_QUERY, 0, json.toByteArray(Charsets.UTF_8))
            )
            sock.getOutputStream().flush()
        }.use { srv ->
            val foreground = AtomicBoolean(true)
            val job = Job()
            val client = TuyaLocalClient(
                config = shutterConfig(TuyaProtocolVersion.V3_1),
                scope = CoroutineScope(Dispatchers.IO + job),
                isForegroundProvider = { foreground.get() },
                port = srv.port,
                foregroundPollIntervalMs = 80L,
                defaultPreWarmMs = 120L,
                warmReadTimeoutMs = 20L
            )
            try {
                client.connect()
                awaitCondition("initial burst ran") { srv.acceptCount.get() >= 1 }
                foreground.set(false)
                client.releaseWarmSocket()
                Thread.sleep(60L)
                val countWhileBg = srv.acceptCount.get()
                Thread.sleep(250L)
                assertEquals(countWhileBg, srv.acceptCount.get())

                foreground.set(true)
                client.onForegroundResumed()
                awaitCondition("resumed burst ran") { srv.acceptCount.get() > countWhileBg }
            } finally {
                client.disconnect()
                job.cancel()
            }
        }
    }

    @Test
    fun phoneSyncServerWireProtocolMatchesDesktop() {
        val synced = AtomicBoolean(false)
        val exportPayload = """{"devices":[{"id":"d1","name":"Volet Chambre"}]}"""
        val server = PhoneSyncServer(
            infoProvider = { 1 to listOf("Volet Chambre") },
            jsonProvider = { exportPayload },
            onSynced = { synced.set(true) }
        )
        val session = server.startInternal(preferredPort = 0, udpPort = 0, ipOverride = "127.0.0.1")
        assertNotNull(session)
        try {
            val port = session!!.port
            val infoResp = simpleHttp("127.0.0.1", port, "GET", "/info")
            assertTrue(infoResp.startsWith("HTTP/1.1 200 OK\r\n"))
            val infoObj = Json.parseToJsonElement(infoResp.substringAfter("\r\n\r\n")).jsonObject
            assertEquals("VoltLite", infoObj["app"]?.jsonPrimitive?.content)
            assertEquals(1, infoObj["deviceCount"]?.jsonPrimitive?.int)
            assertEquals("Volet Chambre", infoObj["names"]?.jsonArray?.get(0)?.jsonPrimitive?.content)

            val expResp = simpleHttp("127.0.0.1", port, "GET", "/export")
            assertTrue(expResp.startsWith("HTTP/1.1 200 OK\r\n"))
            assertEquals(exportPayload, expResp.substringAfter("\r\n\r\n"))
            awaitCondition("onSynced callback invoked") { synced.get() }

            assertTrue(simpleHttp("127.0.0.1", port, "POST", "/info").startsWith("HTTP/1.1 405"))
            assertTrue(simpleHttp("127.0.0.1", port, "GET", "/missing").startsWith("HTTP/1.1 404"))

            val udpPort = server.currentUdpPort()
            assertNotNull(udpPort)
            DatagramSocket().use { clientUdp ->
                clientUdp.soTimeout = 1_500
                val probe = "VOLTLITE_DISCOVER".toByteArray(Charsets.UTF_8)
                clientUdp.send(DatagramPacket(probe, probe.size, InetAddress.getByName("127.0.0.1"), udpPort!!))
                val reply = DatagramPacket(ByteArray(512), 512)
                clientUdp.receive(reply)
                val udpObj = Json.parseToJsonElement(String(reply.data, 0, reply.length, Charsets.UTF_8)).jsonObject
                assertEquals("VoltLite", udpObj["app"]?.jsonPrimitive?.content)
                assertEquals("127.0.0.1", udpObj["ip"]?.jsonPrimitive?.content)
                assertEquals(port, udpObj["port"]?.jsonPrimitive?.int)
                assertEquals(1, udpObj["deviceCount"]?.jsonPrimitive?.int)
            }
        } finally {
            server.stop()
        }
        assertNull(server.currentUdpPort())
    }

    @Test
    fun oneShotUdpWakeBurstIsStrictlyFiniteAndCancellable() = runBlocking {
        DatagramSocket(0, InetAddress.getByName("127.0.0.1")).use { receiver ->
            receiver.soTimeout = 300
            val target = InetSocketAddress(InetAddress.getByName("127.0.0.1"), receiver.localPort)
            TuyaTransport.sendOneShotUdpWakeBurst(target, spacingMs = 10L) { true }
            val buf = ByteArray(16)
            var count = 0
            while (count < 5) {
                val pkt = DatagramPacket(buf, buf.size)
                val got = runCatching { receiver.receive(pkt); pkt.length }.getOrNull() ?: break
                assertEquals(1, got)
                count++
            }
            assertEquals(3, count)

            val sentCheck = AtomicInteger(0)
            TuyaTransport.sendOneShotUdpWakeBurst(target, spacingMs = 10L) { sentCheck.getAndIncrement() == 0 }
            val first = DatagramPacket(buf, buf.size)
            receiver.receive(first)
            assertEquals(1, first.length)
            assertTrue(runCatching { receiver.receive(DatagramPacket(buf, buf.size)) }.isFailure)
        }
    }

    @Test
    fun maxPreWarmIsBoundedForMultiClientSafety() {
        assertEquals(3_500L, DeviceController.DEFAULT_PREWARM_MS)
        assertEquals(4_000L, DeviceController.MAX_PREWARM_MS)
        assertTrue(TuyaLocalClient.DEFAULT_POST_COMMAND_WARM_MS <= DeviceController.MAX_PREWARM_MS)
    }

    private fun shutterConfig(version: TuyaProtocolVersion, ip: String = "127.0.0.1"): DeviceConfig = DeviceConfig(
        id = testDevId,
        name = "Volet",
        room = "Chambre",
        type = DeviceType.ROLLER_SHUTTER,
        ip = ip,
        deviceId = testDevId,
        localKey = testKeyStr,
        protocolVersion = version,
        channels = emptyList()
    )

    private fun plugConfig(): DeviceConfig = DeviceConfig(
        id = "plug1",
        name = "Prise",
        room = "Bureau",
        type = DeviceType.SMART_PLUG,
        ip = "127.0.0.1",
        deviceId = "plug1",
        localKey = testKeyStr,
        channels = listOf(ChannelConfig(1, "Principal", "switch_1"))
    )

    private fun buildCrcResponseFrame(seqNo: Int, cmd: Int, returnCode: Int, payload: ByteArray): ByteArray {
        val bodyLen = 4 + payload.size
        val dataEnd = 16 + bodyLen
        return ByteArray(dataEnd + 8).also { frame ->
            TuyaPacket.writeIntBE(frame, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(frame, 4, seqNo)
            TuyaPacket.writeIntBE(frame, 8, cmd)
            TuyaPacket.writeIntBE(frame, 12, bodyLen + 8)
            TuyaPacket.writeIntBE(frame, 16, returnCode)
            System.arraycopy(payload, 0, frame, 20, payload.size)
            TuyaPacket.writeIntBE(frame, dataEnd, TuyaCrypto.crc32(frame, 0, dataEnd))
            TuyaPacket.writeIntBE(frame, dataEnd + 4, TuyaPacket.SUFFIX)
        }
    }

    private fun buildV34ResponseFrame(
        seqNo: Int,
        cmd: Int,
        returnCode: Int,
        encPayload: ByteArray,
        key: ByteArray
    ): ByteArray {
        val bodyLen = 4 + encPayload.size
        val dataEnd = 16 + bodyLen
        return ByteArray(dataEnd + 36).also { frame ->
            TuyaPacket.writeIntBE(frame, 0, TuyaPacket.PREFIX)
            TuyaPacket.writeIntBE(frame, 4, seqNo)
            TuyaPacket.writeIntBE(frame, 8, cmd)
            TuyaPacket.writeIntBE(frame, 12, bodyLen + 36)
            TuyaPacket.writeIntBE(frame, 16, returnCode)
            System.arraycopy(encPayload, 0, frame, 20, encPayload.size)
            val hmac = TuyaCrypto.hmacSha256(frame, 0, dataEnd, key)
            System.arraycopy(hmac, 0, frame, dataEnd, 32)
            TuyaPacket.writeIntBE(frame, dataEnd + 32, TuyaPacket.SUFFIX)
        }
    }

    private fun readFrameBlocking(input: InputStream): ByteArray? {
        val header = ByteArray(16)
        if (!readExact(input, header, 0, 16)) return null
        val len = TuyaPacket.readIntBE(header, 12)
        val full = ByteArray(16 + len)
        System.arraycopy(header, 0, full, 0, 16)
        return if (readExact(input, full, 16, len)) full else null
    }

    private fun readExact(input: InputStream, dest: ByteArray, offset: Int, count: Int): Boolean {
        var pos = offset
        val end = offset + count
        while (pos < end) {
            val n = input.read(dest, pos, end - pos)
            if (n <= 0) return false
            pos += n
        }
        return true
    }

    private fun simpleHttp(host: String, port: Int, method: String, path: String): String =
        Socket(host, port).use { sock ->
            sock.soTimeout = 1_500
            val req = "$method $path HTTP/1.1\r\nHost: $host:$port\r\nConnection: close\r\n\r\n"
            sock.getOutputStream().write(req.toByteArray(Charsets.US_ASCII))
            sock.getOutputStream().flush()
            sock.getInputStream().readBytes().toString(Charsets.UTF_8)
        }

    private fun awaitCondition(label: String, timeoutMs: Long = 3_000L, predicate: () -> Boolean) {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            if (predicate()) return
            Thread.sleep(15L)
        }
        assertTrue("Timed out waiting for: $label", predicate())
    }
}
