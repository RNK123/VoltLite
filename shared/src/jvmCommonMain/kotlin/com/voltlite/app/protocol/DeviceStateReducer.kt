package com.voltlite.app.protocol

import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.PowerMetrics
import com.voltlite.app.model.ShutterDirection
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/**
 * Pure copy-on-write state reducers shared by [TuyaLocalClient] and [HybridDeviceController].
 * Preserves existing map and [PowerMetrics] references whenever values are unchanged for Compose stability.
 */
internal object DeviceStateReducer {

    private const val POWER_SCALE = 10.0
    private const val MAX_WATT_HISTORY = 24
    private const val MIN_SHUTTER_POS = 0
    private const val MAX_SHUTTER_POS = 100
    private const val PRIMARY_COUNTDOWN_KEY = 1

    fun initialState(config: DeviceConfig): DeviceRuntimeState = DeviceRuntimeState(
        connectionState = ConnectionState.CONNECTING,
        channelStates = config.channels.associate { it.dpId to false }
    )

    fun applyLocalDps(
        current: DeviceRuntimeState,
        config: DeviceConfig,
        dps: Map<Int, JsonPrimitive>,
        rttMs: Int?
    ): DeviceRuntimeState {
        var dpsChanged = false
        for ((k, v) in dps) {
            if (current.dps[k] != v) {
                dpsChanged = true
                break
            }
        }
        val mergedDps = if (dpsChanged) current.dps + dps else current.dps
        val updatedChannels = updateChannels(current.channelStates, config) { ch -> dps[ch.dpId] }
        val updatedPower = updatePowerMetrics(
            current = current.power,
            powerRaw = dps[config.powerDp]?.intOrNull,
            voltageRaw = dps[config.voltageDp]?.intOrNull,
            currentRaw = dps[config.currentDp]?.intOrNull
        )
        val updatedCountdowns = updateCountdown(current.countdownSeconds, dps[config.countdownDp]?.intOrNull)
        val shutterPos = (dps[config.shutterCurrentPosDp]?.intOrNull
            ?: dps[config.shutterPositionDp]?.intOrNull
            ?: current.shutterPosition).coerceIn(MIN_SHUTTER_POS, MAX_SHUTTER_POS)
        val shutterDir = config.resolveShutterDirection(
            dps[config.shutterControlDp]?.contentOrNull,
            current.shutterMoving
        )
        val nextLatency = rttMs ?: current.latencyMs

        return if (!dpsChanged &&
            updatedChannels === current.channelStates &&
            updatedPower === current.power &&
            updatedCountdowns === current.countdownSeconds &&
            shutterPos == current.shutterPosition &&
            shutterDir == current.shutterMoving &&
            nextLatency == current.latencyMs
        ) {
            current
        } else {
            current.copy(
                latencyMs = nextLatency,
                dps = mergedDps,
                channelStates = updatedChannels,
                countdownSeconds = updatedCountdowns,
                power = updatedPower,
                shutterPosition = shutterPos,
                shutterMoving = shutterDir
            )
        }
    }

    fun applyOptimisticDps(
        current: DeviceRuntimeState,
        config: DeviceConfig,
        dps: Map<Int, JsonPrimitive>
    ): DeviceRuntimeState {
        var dpsChanged = false
        for ((k, v) in dps) {
            if (current.dps[k] != v) {
                dpsChanged = true
                break
            }
        }
        val updatedChannels = updateChannels(current.channelStates, config) { ch -> dps[ch.dpId] }
        val shutterPos = (dps[config.shutterPositionDp]?.intOrNull ?: current.shutterPosition)
            .coerceIn(MIN_SHUTTER_POS, MAX_SHUTTER_POS)
        val shutterDir = config.resolveShutterDirection(
            dps[config.shutterControlDp]?.contentOrNull,
            current.shutterMoving
        )
        if (!dpsChanged &&
            updatedChannels === current.channelStates &&
            shutterPos == current.shutterPosition &&
            shutterDir == current.shutterMoving
        ) {
            return current
        }
        return current.copy(
            dps = if (dpsChanged) current.dps + dps else current.dps,
            channelStates = updatedChannels,
            shutterPosition = shutterPos,
            shutterMoving = shutterDir
        )
    }

    fun applyCloudStatus(
        current: DeviceRuntimeState,
        config: DeviceConfig,
        statusMap: Map<String, JsonPrimitive>,
        rttMs: Int
    ): DeviceRuntimeState {
        val updatedChannels = updateChannels(current.channelStates, config) { ch ->
            statusMap[ch.commandCode]
                ?: statusMap["switch_${ch.dpId}"]
                ?: if (ch.dpId == 1) statusMap["switch"] ?: statusMap["switch_led"] else null
        }
        val updatedPower = updatePowerMetrics(
            current = current.power,
            powerRaw = statusMap["cur_power"]?.intOrNull,
            voltageRaw = statusMap["cur_voltage"]?.intOrNull,
            currentRaw = statusMap["cur_current"]?.intOrNull
        )
        val updatedCountdowns = updateCountdown(current.countdownSeconds, statusMap["countdown_1"]?.intOrNull)
        val shutterPos = (statusMap["percent_state"]?.intOrNull
            ?: statusMap["percent_control"]?.intOrNull
            ?: current.shutterPosition).coerceIn(MIN_SHUTTER_POS, MAX_SHUTTER_POS)
        val ctrlRaw = statusMap["control"]?.contentOrNull
        val shutterDir = when {
            ctrlRaw == null -> current.shutterMoving
            ctrlRaw.equals("open", ignoreCase = true) -> ShutterDirection.OPENING
            ctrlRaw.equals("close", ignoreCase = true) -> ShutterDirection.CLOSING
            ctrlRaw.equals("stop", ignoreCase = true) -> ShutterDirection.IDLE
            else -> current.shutterMoving
        }
        return current.copy(
            connectionState = ConnectionState.CLOUD,
            latencyMs = rttMs,
            errorMessage = null,
            channelStates = updatedChannels,
            countdownSeconds = updatedCountdowns,
            power = updatedPower,
            shutterPosition = shutterPos,
            shutterMoving = shutterDir
        )
    }

    private inline fun updateChannels(
        current: Map<Int, Boolean>,
        config: DeviceConfig,
        lookup: (ChannelConfig) -> JsonPrimitive?
    ): Map<Int, Boolean> {
        var copy: MutableMap<Int, Boolean>? = null
        for (ch in config.channels) {
            val boolVal = lookup(ch)?.booleanOrNull ?: continue
            if (current[ch.dpId] != boolVal) {
                if (copy == null) copy = current.toMutableMap()
                copy[ch.dpId] = boolVal
            }
        }
        return copy ?: current
    }

    private fun updatePowerMetrics(
        current: PowerMetrics,
        powerRaw: Int?,
        voltageRaw: Int?,
        currentRaw: Int?
    ): PowerMetrics {
        if (powerRaw == null && voltageRaw == null && currentRaw == null) return current
        val watts = powerRaw?.div(POWER_SCALE) ?: current.watts
        val voltage = voltageRaw?.div(POWER_SCALE) ?: current.voltage
        val currentMa = currentRaw ?: current.currentMa
        // Avoid allocating a new history list & triggering UI recomposition every 8s on steady 0 W standby plugs.
        if (watts == 0.0 &&
            current.watts == 0.0 &&
            voltage == current.voltage &&
            currentMa == current.currentMa &&
            current.historyWatts.isNotEmpty() &&
            current.historyWatts.last() == 0f
        ) {
            return current
        }
        val history = if (powerRaw != null) {
            appendWattHistory(current.historyWatts, watts.toFloat())
        } else {
            current.historyWatts
        }
        return PowerMetrics(watts, voltage, currentMa, history)
    }

    private fun appendWattHistory(prev: List<Float>, nextWatt: Float): List<Float> {
        val startIdx = (prev.size - (MAX_WATT_HISTORY - 1)).coerceAtLeast(0)
        return ArrayList<Float>(prev.size - startIdx + 1).apply {
            for (i in startIdx until prev.size) add(prev[i])
            add(nextWatt)
        }
    }

    private fun updateCountdown(current: Map<Int, Int>, rawSeconds: Int?): Map<Int, Int> {
        if (rawSeconds == null || current[PRIMARY_COUNTDOWN_KEY] == rawSeconds) return current
        return current.toMutableMap().apply { put(PRIMARY_COUNTDOWN_KEY, rawSeconds) }
    }
}
