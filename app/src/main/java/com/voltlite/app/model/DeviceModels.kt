package com.voltlite.app.model

import androidx.compose.runtime.Immutable
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonPrimitive

@Serializable
enum class DeviceType {
    SMART_PLUG,
    POWER_STRIP,
    WALL_SWITCH,
    ROLLER_SHUTTER
}

@Serializable
enum class TuyaProtocolVersion(val code: String) {
    V3_1("3.1"),
    V3_3("3.3"),
    V3_4("3.4");

    companion object {
        fun fromCode(raw: String): TuyaProtocolVersion = when {
            raw.startsWith("3.1") -> V3_1
            raw.startsWith("3.4") -> V3_4
            else -> V3_3
        }
    }
}

@Immutable
@Serializable
data class ChannelConfig(
    val dpId: Int,
    val name: String,
    val commandCode: String = "switch_1"
)

@Immutable
@Serializable
data class DeviceConfig(
    val id: String,
    val name: String,
    val room: String,
    val type: DeviceType,
    val ip: String = "",
    val deviceId: String = "",
    val localKey: String = "",
    val protocolVersion: TuyaProtocolVersion = TuyaProtocolVersion.V3_3,
    val channels: List<ChannelConfig> = listOf(ChannelConfig(1, "Principal")),
    val shutterControlDp: Int = 1,
    val shutterPositionDp: Int = 2,
    val shutterCurrentPosDp: Int = 3,
    val shutterUseOnOff: Boolean = false,
    val shutterOpenValue: String = "open",
    val shutterCloseValue: String = "close",
    val shutterStopValue: String = "stop",
    val shutterSupportsPosition: Boolean = true,
    val strategySynced: Boolean = false,
    val powerDp: Int = 19,
    val voltageDp: Int = 20,
    val currentDp: Int = 18,
    val countdownDp: Int = 9
) {
    fun resolveShutterDirection(rawValue: String?, fallback: ShutterDirection): ShutterDirection {
        if (rawValue == null) return fallback
        return when {
            rawValue.equals("open", ignoreCase = true) ||
                rawValue.equals("on", ignoreCase = true) ||
                rawValue.equals(shutterOpenValue, ignoreCase = true) -> ShutterDirection.OPENING
            rawValue.equals("close", ignoreCase = true) ||
                rawValue.equals("off", ignoreCase = true) ||
                rawValue.equals(shutterCloseValue, ignoreCase = true) -> ShutterDirection.CLOSING
            rawValue.equals("stop", ignoreCase = true) ||
                rawValue.equals(shutterStopValue, ignoreCase = true) -> ShutterDirection.IDLE
            else -> fallback
        }
    }
}

enum class ConnectionState {
    CONNECTED,
    CLOUD,
    CONNECTING,
    OFFLINE
}

enum class ShutterDirection {
    IDLE,
    OPENING,
    CLOSING
}

@Immutable
data class PowerMetrics(
    val watts: Double = 0.0,
    val voltage: Double = 230.0,
    val currentMa: Int = 0,
    val historyWatts: List<Float> = emptyList()
)

@Immutable
data class DeviceRuntimeState(
    val connectionState: ConnectionState = ConnectionState.OFFLINE,
    val latencyMs: Int? = null,
    val errorMessage: String? = null,
    val dps: Map<Int, JsonPrimitive> = emptyMap(),
    val channelStates: Map<Int, Boolean> = emptyMap(),
    val countdownSeconds: Map<Int, Int> = emptyMap(),
    val power: PowerMetrics = PowerMetrics(),
    val shutterPosition: Int = 0,
    val shutterMoving: ShutterDirection = ShutterDirection.IDLE
) {
    val isAnyOn: Boolean
        get() = channelStates.values.any { it }

    val activeCount: Int
        get() = channelStates.values.count { it }

    val totalChannels: Int
        get() = channelStates.size
}

@Immutable
data class DiscoveredTuyaDevice(
    val ip: String,
    val gwId: String,
    val productKey: String,
    val version: String,
    val lastSeenMs: Long
)
