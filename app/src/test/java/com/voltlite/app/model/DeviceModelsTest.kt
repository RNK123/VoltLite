package com.voltlite.app.model

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceModelsTest {

    @Test
    fun protocolVersionFromCodeParsesPrefixesAndFallbacks() {
        assertEquals(TuyaProtocolVersion.V3_1, TuyaProtocolVersion.fromCode("3.1"))
        assertEquals(TuyaProtocolVersion.V3_1, TuyaProtocolVersion.fromCode("3.1.2"))
        assertEquals(TuyaProtocolVersion.V3_3, TuyaProtocolVersion.fromCode("3.3"))
        assertEquals(TuyaProtocolVersion.V3_4, TuyaProtocolVersion.fromCode("3.4"))
        assertEquals(TuyaProtocolVersion.V3_4, TuyaProtocolVersion.fromCode("3.4.0"))
        assertEquals(TuyaProtocolVersion.V3_3, TuyaProtocolVersion.fromCode("3.5"))
        assertEquals(TuyaProtocolVersion.V3_3, TuyaProtocolVersion.fromCode(""))
    }

    @Test
    fun resolveShutterDirectionHandlesCustomStandardAndUnknownValues() {
        val cfg = DeviceConfig(
            id = "sh1",
            name = "Volet",
            room = "Salon",
            type = DeviceType.ROLLER_SHUTTER,
            shutterOpenValue = "up",
            shutterCloseValue = "down",
            shutterStopValue = "halt"
        )
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection("UP", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection("on", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection("Open", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.CLOSING, cfg.resolveShutterDirection("down", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.CLOSING, cfg.resolveShutterDirection("OFF", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.CLOSING, cfg.resolveShutterDirection("Close", ShutterDirection.IDLE))
        assertEquals(ShutterDirection.IDLE, cfg.resolveShutterDirection("HALT", ShutterDirection.OPENING))
        assertEquals(ShutterDirection.IDLE, cfg.resolveShutterDirection("stop", ShutterDirection.CLOSING))
        assertEquals(ShutterDirection.CLOSING, cfg.resolveShutterDirection("unknown", ShutterDirection.CLOSING))
        assertEquals(ShutterDirection.OPENING, cfg.resolveShutterDirection(null, ShutterDirection.OPENING))
    }

    @Test
    fun runtimeStateComputedChannelProperties() {
        val empty = DeviceRuntimeState()
        assertFalse(empty.isAnyOn)
        assertEquals(0, empty.activeCount)
        assertEquals(0, empty.totalChannels)

        val allOff = DeviceRuntimeState(channelStates = mapOf(1 to false, 2 to false))
        assertFalse(allOff.isAnyOn)
        assertEquals(0, allOff.activeCount)
        assertEquals(2, allOff.totalChannels)

        val partial = DeviceRuntimeState(channelStates = mapOf(1 to true, 2 to false, 3 to true))
        assertTrue(partial.isAnyOn)
        assertEquals(2, partial.activeCount)
        assertEquals(3, partial.totalChannels)
    }

    @Test
    fun deviceConfigJsonRoundTripPreservesCustomFields() {
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
        val original = DeviceConfig(
            id = "dev-42",
            name = "Volet Cuisine",
            room = "Cuisine",
            type = DeviceType.ROLLER_SHUTTER,
            ip = "192.168.1.42",
            deviceId = "abc123",
            localKey = "0123456789abcdef",
            protocolVersion = TuyaProtocolVersion.V3_4,
            channels = listOf(ChannelConfig(1, "Principal", "switch_1")),
            shutterControlDp = 101,
            shutterPositionDp = 102,
            shutterCurrentPosDp = 103,
            shutterOpenValue = "1",
            shutterCloseValue = "2",
            shutterStopValue = "3",
            shutterSupportsPosition = false,
            strategySynced = true,
            countdownDp = 7
        )
        val encoded = json.encodeToString(original)
        val decoded = json.decodeFromString<DeviceConfig>(encoded)
        assertEquals(original, decoded)
    }
}
