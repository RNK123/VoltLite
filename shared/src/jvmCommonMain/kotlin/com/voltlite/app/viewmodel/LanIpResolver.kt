package com.voltlite.app.viewmodel

import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.model.TuyaProtocolVersion
import com.voltlite.app.protocol.HybridDeviceController
import com.voltlite.app.protocol.TuyaLanDiscovery
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Coordinates interactive UDP 6666/6667 LAN scans, initial IP resolution for newly
 * imported devices, and rate-limited cryptographic IP auto-healing on port 6668.
 */
internal class LanIpResolver(
    private val scope: CoroutineScope,
    private val acquireMulticastLock: () -> AutoCloseable,
    private val allDevices: () -> List<DeviceConfig>,
    private val findDevice: (String) -> DeviceConfig?,
    private val onDeviceResolved: (DeviceConfig) -> Unit
) {
    private val lastHealAttemptMs = HashMap<String, Long>()
    private val probeLock = Any()
    private var inFlightPort6668Scan: Deferred<List<String>>? = null
    private var scanJob: Job? = null

    private val _discoveredDevices = MutableStateFlow<List<DiscoveredTuyaDevice>>(emptyList())
    val discoveredDevices: StateFlow<List<DiscoveredTuyaDevice>> = _discoveredDevices.asStateFlow()

    private val _isScanning = MutableStateFlow(false)
    val isScanning: StateFlow<Boolean> = _isScanning.asStateFlow()

    fun startScan() {
        if (scanJob?.isActive == true) return
        _discoveredDevices.value = emptyList()
        _isScanning.value = true
        scanJob = scope.launch(Dispatchers.IO) {
            TuyaLanDiscovery.discover(acquireMulticastLock).collect { found ->
                _discoveredDevices.update { list -> list.filterNot { it.gwId == found.gwId } + found }
            }
        }
    }

    fun stopScan() {
        scanJob?.cancel()
        scanJob = null
        _isScanning.value = false
    }

    fun resolveMissingIps() {
        scope.launch(Dispatchers.IO) {
            val missing = allDevices().filter { !HybridDeviceController.isPrivateLanIp(it.ip) }
            if (missing.isEmpty()) return@launch
            val missingIds = missing.mapTo(HashSet(missing.size)) { it.id }

            // 1. Passive UDP 6666/6667 discovery burst
            withTimeoutOrNull(UDP_DISCOVERY_TIMEOUT_MS) {
                var udpJob: Job? = null
                udpJob = launch {
                    TuyaLanDiscovery.discover(acquireMulticastLock).collect { found ->
                        if (found.gwId in missingIds) {
                            missingIds -= found.gwId
                            val current = findDevice(found.gwId) ?: return@collect
                            val version = TuyaProtocolVersion.fromCode(found.version)
                            onDeviceResolved(current.copy(ip = found.ip, protocolVersion = version))
                            if (missingIds.isEmpty()) udpJob?.cancel()
                        }
                    }
                }
                udpJob.join()
            }

            // 2. Fallback: cryptographic TCP 6668 verification across LAN Tuya hosts
            if (missingIds.isNotEmpty()) {
                val openHosts = sharedLanPort6668Scan()
                for (devId in missingIds.toList()) {
                    val current = findDevice(devId) ?: continue
                    val match = findMatchingHost(current, openHosts) ?: continue
                    onDeviceResolved(current.copy(ip = match.first, protocolVersion = match.second))
                }
            }
        }
    }

    fun healAll() {
        synchronized(lastHealAttemptMs) { lastHealAttemptMs.clear() }
        val devices = allDevices().filter { it.localKey.length >= MIN_LOCAL_KEY_LEN }
        if (devices.isEmpty()) return
        scope.launch(Dispatchers.IO) {
            val openHosts = sharedLanPort6668Scan()
            if (openHosts.isEmpty()) return@launch
            for (dev in devices) {
                launch {
                    val current = findDevice(dev.id) ?: return@launch
                    val match = findMatchingHost(current, openHosts) ?: return@launch
                    if (match.first != current.ip || match.second != current.protocolVersion) {
                        onDeviceResolved(current.copy(ip = match.first, protocolVersion = match.second))
                    }
                }
            }
        }
    }

    fun healDevice(deviceId: String) {
        val now = System.currentTimeMillis()
        synchronized(lastHealAttemptMs) {
            val prev = lastHealAttemptMs[deviceId] ?: 0L
            if (now - prev < HEAL_COOLDOWN_MS) return
            lastHealAttemptMs[deviceId] = now
        }
        scope.launch(Dispatchers.IO) {
            val current = findDevice(deviceId) ?: return@launch
            if (current.localKey.length < MIN_LOCAL_KEY_LEN) return@launch
            val match = findMatchingHost(current, sharedLanPort6668Scan()) ?: return@launch
            if (match.first != current.ip || match.second != current.protocolVersion) {
                onDeviceResolved(current.copy(ip = match.first, protocolVersion = match.second))
            }
        }
    }

    private suspend fun sharedLanPort6668Scan(): List<String> {
        val deferred = synchronized(probeLock) {
            inFlightPort6668Scan?.takeIf { it.isActive } ?: scope.async(Dispatchers.IO) {
                try {
                    TuyaLanDiscovery.probeLanPort6668()
                } finally {
                    synchronized(probeLock) { inFlightPort6668Scan = null }
                }
            }.also { inFlightPort6668Scan = it }
        }
        return deferred.await()
    }

    private suspend fun findMatchingHost(
        device: DeviceConfig,
        openHosts: List<String>
    ): Pair<String, TuyaProtocolVersion>? {
        if (device.localKey.length < MIN_LOCAL_KEY_LEN) return null
        for (candidateIp in openHosts) {
            val version = TuyaLanDiscovery.verifyDeviceAtIp(
                ip = candidateIp,
                deviceId = device.deviceId,
                localKey = device.localKey,
                preferredVersion = device.protocolVersion
            )
            if (version != null) return candidateIp to version
        }
        return null
    }

    private companion object {
        const val UDP_DISCOVERY_TIMEOUT_MS = 2_500L
        const val HEAL_COOLDOWN_MS = 15_000L
        const val MIN_LOCAL_KEY_LEN = 16
    }
}
