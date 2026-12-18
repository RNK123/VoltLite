package com.voltlite.app.data

import android.content.Context
import android.content.SharedPreferences
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.protocol.SmartLifeTokenInfo
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

class DeviceRepository(context: Context) {

    private val appContext: Context = context.applicationContext

    // Deferred so constructing DeviceRepository on the main thread triggers zero disk I/O.
    private val prefs: SharedPreferences by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    private val cacheLock = Any()
    private var cachedDevices: List<DeviceConfig>? = null
    private var cachedDevicesJson: String? = null
    private var tokenLoaded: Boolean = false
    private var cachedToken: SmartLifeTokenInfo? = null
    private var cachedLocalOnly: Boolean? = null

    fun loadDevices(): List<DeviceConfig> {
        synchronized(cacheLock) { cachedDevices?.let { return it } }
        val raw = prefs.getString(KEY_DEVICES, null)
        if (raw == null) {
            synchronized(cacheLock) {
                cachedDevices = emptyList()
                cachedDevicesJson = null
            }
            return emptyList()
        }
        var decodedOk = false
        val loaded = runCatching {
            val list = json.decodeFromString(deviceListSerializer, raw)
            val cleaned = list.filterNot { it.id.startsWith(DEMO_ID_PREFIX) }
            if (cleaned.size != list.size) {
                saveDevices(cleaned)
                return cleaned
            }
            decodedOk = true
            cleaned
        }.getOrElse { emptyList() }
        synchronized(cacheLock) {
            cachedDevices = loaded
            cachedDevicesJson = if (decodedOk) raw else null
        }
        return loaded
    }

    fun saveDevices(devices: List<DeviceConfig>) {
        val snapshot = devices.toList()
        val encoded = synchronized(cacheLock) {
            if (cachedDevices == snapshot) return
            val serialized = json.encodeToString(deviceListSerializer, snapshot)
            cachedDevices = snapshot
            if (cachedDevicesJson == serialized) return
            cachedDevicesJson = serialized
            serialized
        }
        prefs.edit().putString(KEY_DEVICES, encoded).apply()
    }

    fun exportDevicesJson(devices: List<DeviceConfig>): String {
        val arr = synchronized(cacheLock) {
            val cached = cachedDevicesJson
            if (cachedDevices == devices && cached != null) cached
            else json.encodeToString(deviceListSerializer, devices)
        }
        return """{"devices":$arr}"""
    }

    fun loadSmartLifeToken(): SmartLifeTokenInfo? {
        synchronized(cacheLock) { if (tokenLoaded) return cachedToken }
        val raw = prefs.getString(KEY_SMART_LIFE_TOKEN, null)
        val parsed = raw?.let { runCatching { json.decodeFromString(tokenSerializer, it) }.getOrNull() }
        synchronized(cacheLock) {
            cachedToken = parsed
            tokenLoaded = true
        }
        return parsed
    }

    fun saveSmartLifeToken(token: SmartLifeTokenInfo?) {
        synchronized(cacheLock) {
            if (tokenLoaded && cachedToken == token) return
            cachedToken = token
            tokenLoaded = true
        }
        prefs.edit().apply {
            if (token == null) remove(KEY_SMART_LIFE_TOKEN)
            else putString(KEY_SMART_LIFE_TOKEN, json.encodeToString(tokenSerializer, token))
        }.apply()
    }

    fun loadLocalOnlyMode(): Boolean {
        synchronized(cacheLock) { cachedLocalOnly?.let { return it } }
        val value = prefs.getBoolean(KEY_LOCAL_ONLY_MODE, true)
        synchronized(cacheLock) { cachedLocalOnly = value }
        return value
    }

    fun saveLocalOnlyMode(enabled: Boolean) {
        synchronized(cacheLock) {
            if (cachedLocalOnly == enabled) return
            cachedLocalOnly = enabled
        }
        prefs.edit().putBoolean(KEY_LOCAL_ONLY_MODE, enabled).apply()
    }

    companion object {
        private const val PREFS_NAME = "voltlite_prefs"
        private const val KEY_DEVICES = "devices_json_v1"
        private const val KEY_SMART_LIFE_TOKEN = "smart_life_token_v1"
        private const val KEY_LOCAL_ONLY_MODE = "local_only_mode_v1"
        private const val DEMO_ID_PREFIX = "demo-"

        private val deviceListSerializer = ListSerializer(DeviceConfig.serializer())
        private val tokenSerializer = SmartLifeTokenInfo.serializer()
        private val json = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
        }
    }
}
