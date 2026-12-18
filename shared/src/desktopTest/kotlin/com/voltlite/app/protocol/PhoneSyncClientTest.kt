package com.voltlite.app.protocol

import com.voltlite.app.data.DeviceRepository
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.TuyaProtocolVersion
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress

class PhoneSyncClientTest {

    private val repo = DeviceRepository(FakeKeyValueStore())
    private val expectedDevices = listOf(
        DeviceConfig(
            id = "dev-100",
            name = "Living Room Plug",
            room = "Living Room",
            type = com.voltlite.app.model.DeviceType.SMART_PLUG,
            ip = "10.0.0.5",
            deviceId = "device-100",
            localKey = "key-100",
            protocolVersion = TuyaProtocolVersion.V3_3,
            channels = listOf(ChannelConfig(1, "Principal"))
        ),
        DeviceConfig(
            id = "dev-200",
            name = "Kitchen Switch",
            room = "Kitchen",
            type = com.voltlite.app.model.DeviceType.WALL_SWITCH,
            ip = "10.0.0.6",
            deviceId = "device-200",
            localKey = "key-200",
            protocolVersion = TuyaProtocolVersion.V3_3,
            channels = listOf(ChannelConfig(2, "Lights"))
        )
    )

    private fun exportedJson(): String = repo.exportDevicesJson(expectedDevices)

    @Test
    fun parseHostPort_coversBareIpIpPortHttpInvalidPortWhitespaceAndEmpty() {
        runBlocking {
            assertEquals("127.0.0.1" to 47832, PhoneSyncClient.parseHostPort("127.0.0.1"))
            assertEquals("127.0.0.1" to 8080, PhoneSyncClient.parseHostPort("127.0.0.1:8080"))
            assertEquals("127.0.0.1" to 47832, PhoneSyncClient.parseHostPort("http://127.0.0.1:47832/export"))
            assertNull(PhoneSyncClient.parseHostPort("127.0.0.1:99999"))
            assertNull(PhoneSyncClient.parseHostPort("127.0.0.1:abc"))
            assertEquals("127.0.0.1" to 47832, PhoneSyncClient.parseHostPort("  127.0.0.1:47832  "))
            assertNull(PhoneSyncClient.parseHostPort("127.0.0.1 80"))
            assertNull(PhoneSyncClient.parseHostPort(""))
            assertEquals("localhost" to 47832, PhoneSyncClient.parseHostPort("localhost"))
        }
    }

    @Test
    fun parseExportedDevices_decodesDeviceListAndFiltersBlankIds() {
        runBlocking {
            val validJson = exportedJson()
            val result = PhoneSyncClient.parseExportedDevices(validJson)
            assertTrue(result.isSuccess)
            assertEquals(expectedDevices, result.getOrElse { emptyList() })

            val bareArray = validJson.removePrefix("""{"devices":""").removeSuffix("}")
            val bareResult = PhoneSyncClient.parseExportedDevices(bareArray)
            assertTrue(bareResult.isSuccess)
            assertEquals(expectedDevices, bareResult.getOrElse { emptyList() })

            assertTrue(PhoneSyncClient.parseExportedDevices("").isFailure)
            assertTrue(PhoneSyncClient.parseExportedDevices("{not json").isFailure)
            assertTrue(PhoneSyncClient.parseExportedDevices("{}").isFailure)

            val dirtyJson = """{"devices":[{"id":"","name":"x","room":"y","type":"SMART_PLUG"},{"id":"ok","name":"ok","room":"y","type":"SMART_PLUG","deviceId":"d1"}]}"""
            val dirtyResult = PhoneSyncClient.parseExportedDevices(dirtyJson)
            assertTrue(dirtyResult.isSuccess)
            assertEquals(1, dirtyResult.getOrElse { emptyList() }.size)
            assertEquals("ok", dirtyResult.getOrElse { emptyList() }.first().id)
        }
    }

    @Test
    fun endToEndRoundTrip() {
        runBlocking {
            var syncedInvoked = false
            val server = PhoneSyncServer(
                infoProvider = { expectedDevices.size to expectedDevices.map { it.name } },
                jsonProvider = { exportedJson() },
                onSynced = { syncedInvoked = true }
            )
            try {
                val session = server.startInternal(preferredPort = 0, udpPort = 0, ipOverride = "127.0.0.1")
                assertNotNull(session)
                val port = session!!.port
                val udpPort = server.currentUdpPort()!!
                assertTrue(udpPort > 0)

                val peers = PhoneSyncClient.discoverPhones(
                    timeoutMs = 1500L,
                    udpPort = udpPort,
                    broadcastTargets = listOf(InetAddress.getByName("127.0.0.1"))
                )
                assertFalse(peers.isEmpty())
                val found = peers.first { it.ip == "127.0.0.1" && it.port == port }
                assertEquals(expectedDevices.size, found.deviceCount)
                assertEquals(expectedDevices.map { it.name }, found.names)

                val probeResult = PhoneSyncClient.probePhone("127.0.0.1:$port")
                assertTrue(probeResult.isSuccess)
                val peer = probeResult.getOrElse { throw AssertionError("probe failed") }
                assertEquals("127.0.0.1", peer.ip)
                assertEquals(port, peer.port)
                assertEquals(expectedDevices.size, peer.deviceCount)

                val exportResult = PhoneSyncClient.fetchExportJson("127.0.0.1", port)
                assertTrue(exportResult.isSuccess)
                val devicesResult = PhoneSyncClient.parseExportedDevices(exportResult.getOrElse { "" })
                assertTrue(devicesResult.isSuccess)
                assertEquals(expectedDevices, devicesResult.getOrElse { emptyList() })
                assertTrue(syncedInvoked)
            } finally {
                server.stop()
            }
        }
    }

    @Test
    fun tcpHostDiscovery_findsServerEvenWhenUdpIsBlockedOrDisabled() {
        runBlocking {
            var lockAcquired = false
            var lockReleased = false
            val server = PhoneSyncServer(
                infoProvider = { expectedDevices.size to expectedDevices.map { it.name } },
                jsonProvider = { exportedJson() },
                acquireMulticastLock = {
                    lockAcquired = true
                    AutoCloseable { lockReleased = true }
                }
            )
            try {
                // UDP disabled (simulates UFW dropping UDP broadcast replies or router broadcast isolation)
                val session = server.startInternal(preferredPort = 0, udpPort = null, ipOverride = "127.0.0.1")
                assertNotNull(session)
                assertFalse(lockAcquired)

                val peers = PhoneSyncClient.discoverViaTcpHosts(
                    hosts = listOf("127.0.0.1"),
                    port = session!!.port
                )
                assertEquals(1, peers.size)
                assertEquals("127.0.0.1", peers.first().ip)
                assertEquals(session.port, peers.first().port)
                assertEquals(expectedDevices.size, peers.first().deviceCount)
            } finally {
                server.stop()
            }

            // Now verify MulticastLock lifecycle when UDP responder is enabled.
            val udpSession = server.startInternal(preferredPort = 0, udpPort = 0, ipOverride = "127.0.0.1")
            assertNotNull(udpSession)
            assertTrue(lockAcquired)
            assertFalse(lockReleased)
            server.stop()
            assertTrue(lockReleased)
        }
    }

    @Test
    fun arpTableParserAndInterfaceFilter_workAsExpected() {
        val sampleArp = """
            IP address       HW type     Flags       HW address            Mask     Device
            192.168.1.18     0x1         0x2         ea:5b:30:f7:2a:44     *        wlan0
            192.168.1.14     0x1         0x2         11:22:33:44:55:66     *        wlan0
            192.168.1.99     0x1         0x0         00:00:00:00:00:00     *        wlan0
            8.8.8.8          0x1         0x2         aa:bb:cc:dd:ee:ff     *        wlan0
            10.0.0.5         0x1         0x2         aa:bb:cc:dd:ee:01     *        eth0
        """.trimIndent()

        val parsed = TuyaTransport.parseArpTable(sampleArp, excludeIps = setOf("192.168.1.14"))
        assertEquals(listOf("192.168.1.18", "10.0.0.5"), parsed)

        assertTrue(TuyaTransport.isIgnoredInterfaceName("tun0"))
        assertTrue(TuyaTransport.isIgnoredInterfaceName("wg0"))
        assertTrue(TuyaTransport.isIgnoredInterfaceName("docker0"))
        assertTrue(TuyaTransport.isIgnoredInterfaceName("rmnet_data0"))
        assertTrue(TuyaTransport.isIgnoredInterfaceName("tailscale0"))
        assertFalse(TuyaTransport.isIgnoredInterfaceName("wlan0"))
        assertFalse(TuyaTransport.isIgnoredInterfaceName("enp4s0"))
    }
}

// Temporary local serialization helper to avoid extra module dependencies.
private fun DeviceConfig.toJson(): String {
    return buildString {
        append("""{"id":"${id}","name":"${name}","room":"${room}","type":"${type}","ip":"${ip}","deviceId":"${deviceId}","localKey":"${localKey}","protocolVersion":"${protocolVersion.code}","channels":[${channels.joinToString { """{"dpId":${it.dpId},"name":"${it.name}","commandCode":"${it.commandCode}"}""" }}],"shutterControlDp":${shutterControlDp},"shutterPositionDp":${shutterPositionDp},"shutterCurrentPosDp":${shutterCurrentPosDp},"shutterUseOnOff":${shutterUseOnOff},"shutterOpenValue":"${shutterOpenValue}","shutterCloseValue":"${shutterCloseValue}","shutterStopValue":"${shutterStopValue}","shutterSupportsPosition":${shutterSupportsPosition},"strategySynced":${strategySynced},"powerDp":${powerDp},"voltageDp":${voltageDp},"currentDp":${currentDp},"countdownDp":${countdownDp}}""")
    }
}

private class FakeKeyValueStore : com.voltlite.app.platform.KeyValueStore {
    private val map = mutableMapOf<String, String>()
    override fun getString(key: String): String? = map[key]
    override fun putString(key: String, value: String) { map[key] = value }
    override fun remove(key: String) { map.remove(key) }
    override fun getBoolean(key: String, default: Boolean): Boolean = map[key]?.toBoolean() ?: default
    override fun putBoolean(key: String, value: Boolean) { map[key] = value.toString() }
}
