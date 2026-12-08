package com.voltlite.app.protocol

import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceType
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HybridDeviceControllerTest {

    private fun controllerFor(config: DeviceConfig): HybridDeviceController =
        HybridDeviceController(
            config = config,
            scope = CoroutineScope(Job()),
            tokenProvider = { null },
            onTokenUpdated = {},
            localOnlyProvider = { true }
        )

    @Test
    fun mapsRollerShutterDefaultAndCustomControlAndPositionDps() {
        val defaultShutter = DeviceConfig(
            id = "s1",
            name = "Volet Salon",
            room = "Salon",
            type = DeviceType.ROLLER_SHUTTER,
            channels = emptyList()
        )
        val ctrlDefault = controllerFor(defaultShutter)
        assertEquals(
            listOf(
                "control" to JsonPrimitive("open"),
                "percent_control" to JsonPrimitive(65)
            ),
            ctrlDefault.mapDpsToCloudCommands(
                linkedMapOf(1 to JsonPrimitive("open"), 2 to JsonPrimitive(65))
            )
        )

        val customShutter = DeviceConfig(
            id = "s2",
            name = "Volet Chambre",
            room = "Chambre",
            type = DeviceType.ROLLER_SHUTTER,
            channels = emptyList(),
            shutterControlDp = 101,
            shutterPositionDp = 102,
            shutterOpenValue = "1",
            shutterCloseValue = "2",
            shutterStopValue = "3"
        )
        val ctrlCustom = controllerFor(customShutter)
        assertEquals(
            listOf("control" to JsonPrimitive("open")),
            ctrlCustom.mapDpsToCloudCommands(mapOf(101 to JsonPrimitive("1")))
        )
        assertEquals(
            listOf("control" to JsonPrimitive("close")),
            ctrlCustom.mapDpsToCloudCommands(mapOf(101 to JsonPrimitive("2")))
        )
        assertEquals(
            listOf("control" to JsonPrimitive("stop")),
            ctrlCustom.mapDpsToCloudCommands(mapOf(101 to JsonPrimitive("3")))
        )
        // Unknown control value passes through raw string; unrelated DPs are ignored on shutter.
        assertEquals(
            listOf(
                "control" to JsonPrimitive("continue"),
                "percent_control" to JsonPrimitive(0)
            ),
            ctrlCustom.mapDpsToCloudCommands(
                linkedMapOf(
                    101 to JsonPrimitive("continue"),
                    9 to JsonPrimitive(300),
                    102 to JsonPrimitive(0),
                    19 to JsonPrimitive(50)
                )
            )
        )
    }

    @Test
    fun mapsSwitchPlugPowerStripChannelsFallbackAndCountdown() {
        val strip = DeviceConfig(
            id = "p1",
            name = "Multiprise",
            room = "Bureau",
            type = DeviceType.POWER_STRIP,
            channels = listOf(
                ChannelConfig(1, "Principal", "switch_led"),
                ChannelConfig(2, "Écran", "switch_2")
            ),
            countdownDp = 9
        )
        val ctrl = controllerFor(strip)

        val mapped = ctrl.mapDpsToCloudCommands(
            linkedMapOf(
                1 to JsonPrimitive(true),
                2 to JsonPrimitive(false),
                5 to JsonPrimitive(true), // not in config.channels -> fallback switch_5
                9 to JsonPrimitive(600)
            )
        )
        assertEquals(
            listOf(
                "switch_led" to JsonPrimitive(true),
                "switch_2" to JsonPrimitive(false),
                "switch_5" to JsonPrimitive(true),
                "countdown_1" to JsonPrimitive(600)
            ),
            mapped
        )

        assertEquals(emptyList<Pair<String, JsonPrimitive>>(), ctrl.mapDpsToCloudCommands(emptyMap()))
    }

    @Test
    fun mapsCustomCountdownDpForWallSwitch() {
        val wallSwitch = DeviceConfig(
            id = "w1",
            name = "Interrupteur",
            room = "Entrée",
            type = DeviceType.WALL_SWITCH,
            channels = listOf(ChannelConfig(1, "Plafonnier", "switch_1")),
            countdownDp = 7
        )
        val ctrl = controllerFor(wallSwitch)
        assertEquals(
            listOf(
                "switch_1" to JsonPrimitive(true),
                "countdown_1" to JsonPrimitive(120)
            ),
            ctrl.mapDpsToCloudCommands(linkedMapOf(1 to JsonPrimitive(true), 7 to JsonPrimitive(120)))
        )
    }

    @Test
    fun privateLanIpBoundaryChecks() {
        assertTrue(HybridDeviceController.isPrivateLanIp("10.0.0.0"))
        assertTrue(HybridDeviceController.isPrivateLanIp("10.255.255.255"))
        assertTrue(HybridDeviceController.isPrivateLanIp("172.16.0.0"))
        assertTrue(HybridDeviceController.isPrivateLanIp("172.31.255.255"))
        assertTrue(HybridDeviceController.isPrivateLanIp("192.168.0.0"))
        assertTrue(HybridDeviceController.isPrivateLanIp("192.168.255.255"))

        assertTrue(HybridDeviceController.isPrivateLanIp("  192.168.1.5  "))
        assertFalse(HybridDeviceController.isPrivateLanIp("127.0.0.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("192.169.0.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("169.254.1.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("172.abc.0.1"))
        assertFalse(HybridDeviceController.isPrivateLanIp("not-an-ip"))
        assertEquals(null, TuyaTransport.parseIpv4SocketAddress("192.168.1.999", 6668))
    }
}
