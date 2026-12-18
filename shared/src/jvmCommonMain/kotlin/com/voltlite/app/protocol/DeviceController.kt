package com.voltlite.app.protocol

import com.voltlite.app.model.DeviceRuntimeState
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.json.JsonPrimitive

interface DeviceController {
    val state: StateFlow<DeviceRuntimeState>
    suspend fun connect()
    suspend fun disconnect()
    suspend fun setDps(dps: Map<Int, JsonPrimitive>)
    suspend fun refresh()
    fun onForegroundResumed() {}
    fun preWarm(durationMs: Long = DEFAULT_PREWARM_MS) {}
    fun releaseWarmSocket() {}

    companion object {
        const val DEFAULT_PREWARM_MS: Long = 3_500L
        // Bounded to the ESP8266 active-window sweet spot (no continuous keep-alive on Android).
        const val MAX_PREWARM_MS: Long = 4_000L
    }
}
