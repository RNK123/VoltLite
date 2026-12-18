package com.voltlite.app.protocol

import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

class HybridDeviceController(
    private val config: DeviceConfig,
    private val scope: CoroutineScope,
    private val tokenProvider: () -> SmartLifeTokenInfo?,
    private val onTokenUpdated: (SmartLifeTokenInfo) -> Unit,
    private val onWrongIpOrKey: (() -> Unit)? = null,
    private val localOnlyProvider: () -> Boolean = { false },
    private val isForegroundProvider: () -> Boolean = { true }
) : DeviceController {

    private val _state = MutableStateFlow(DeviceStateReducer.initialState(config))
    override val state: StateFlow<DeviceRuntimeState> = _state.asStateFlow()

    private val localClient: TuyaLocalClient? =
        if (isPrivateLanIp(config.ip) && config.localKey.length >= TuyaTransport.LOCAL_KEY_LEN) {
            TuyaLocalClient(config, scope, onWrongIpOrKey, isForegroundProvider)
        } else {
            null
        }

    private val jobLock = Any()
    private val cloudWakeup = Channel<Unit>(Channel.CONFLATED)
    private var localObserverJob: Job? = null
    private var cloudPollJob: Job? = null

    override suspend fun connect() {
        localClient?.let { client ->
            ensureLocalObserver(client)
            client.connect()
        }

        if (localClient == null && localOnlyProvider()) {
            _state.update {
                it.copy(
                    connectionState = ConnectionState.OFFLINE,
                    errorMessage = "IP locale introuvable (mode 100 % local)"
                )
            }
        }

        if (!localOnlyProvider()) ensureCloudPoller()
    }

    override suspend fun disconnect() {
        val (obs, cloud) = synchronized(jobLock) {
            val pair = localObserverJob to cloudPollJob
            localObserverJob = null
            cloudPollJob = null
            pair
        }
        obs?.cancel()
        cloud?.cancel()
        localClient?.disconnect()
    }

    override suspend fun setDps(dps: Map<Int, JsonPrimitive>) {
        if (dps.isEmpty()) return
        // Optimistic UI update (<1ms)
        _state.update { DeviceStateReducer.applyOptimisticDps(it, config, dps) }

        if (canUseLocalClient()) {
            localClient!!.setDps(dps)
            return
        }
        if (localOnlyProvider()) {
            _state.update { it.copy(errorMessage = "Hors ligne en LAN (mode 100 % local)") }
            return
        }

        val token = tokenProvider() ?: return
        val activeToken = SmartLifeImporter.refreshTokenIfNeeded(token, onTokenUpdated)
        val commands = mapDpsToCloudCommands(dps)
        if (commands.isEmpty()) return

        val startNs = System.nanoTime()
        val res = SmartLifeImporter.sendDeviceCommands(activeToken, config.deviceId, commands)
        val rtt = elapsedRttMs(startNs)
        res.onSuccess {
            _state.update {
                it.copy(connectionState = ConnectionState.CLOUD, latencyMs = rtt, errorMessage = null)
            }
        }.onFailure { err ->
            _state.update { it.copy(errorMessage = err.message) }
        }
    }

    override suspend fun refresh() {
        if (canUseLocalClient()) {
            localClient!!.refresh()
        } else if (!localOnlyProvider()) {
            fetchCloudStatus()
        }
    }

    override fun onForegroundResumed() {
        localClient?.onForegroundResumed()
        if (!localOnlyProvider()) cloudWakeup.trySend(Unit)
    }

    override fun preWarm(durationMs: Long) {
        localClient?.preWarm(durationMs)
    }

    override fun releaseWarmSocket() {
        localClient?.releaseWarmSocket()
    }

    private fun canUseLocalClient(): Boolean {
        val client = localClient ?: return false
        return client.state.value.connectionState == ConnectionState.CONNECTED ||
            localOnlyProvider() ||
            tokenProvider() == null
    }

    private fun ensureLocalObserver(client: TuyaLocalClient) {
        synchronized(jobLock) {
            if (localObserverJob?.isActive == true) return
            localObserverJob = scope.launch {
                client.state.collect { lanState ->
                    if (lanState.connectionState == ConnectionState.CONNECTED ||
                        _state.value.connectionState != ConnectionState.CLOUD
                    ) {
                        _state.value = lanState
                    }
                }
            }
        }
    }

    private fun ensureCloudPoller() {
        synchronized(jobLock) {
            if (cloudPollJob?.isActive == true) return
            cloudPollJob = scope.launch(Dispatchers.IO) {
                if (localClient != null) delay(CLOUD_INITIAL_DELAY_MS)
                while (isActive) {
                    if (isForegroundProvider() &&
                        !localOnlyProvider() &&
                        localClient?.state?.value?.connectionState != ConnectionState.CONNECTED
                    ) {
                        fetchCloudStatus()
                    }
                    if (isForegroundProvider()) {
                        withTimeoutOrNull(CLOUD_POLL_INTERVAL_MS) { cloudWakeup.receive() }
                    } else {
                        // Zero cloud poll wakeups while backgrounded.
                        cloudWakeup.receive()
                    }
                }
            }
        }
    }

    private suspend fun fetchCloudStatus() {
        val token = tokenProvider() ?: run {
            if (localClient == null) {
                _state.update {
                    it.copy(connectionState = ConnectionState.OFFLINE, errorMessage = "IP locale introuvable")
                }
            }
            return
        }

        val activeToken = SmartLifeImporter.refreshTokenIfNeeded(token, onTokenUpdated)
        val startNs = System.nanoTime()
        val res = SmartLifeImporter.fetchDeviceStatus(activeToken, config.deviceId)
        val rtt = elapsedRttMs(startNs)

        res.onSuccess { statusMap ->
            _state.update { DeviceStateReducer.applyCloudStatus(it, config, statusMap, rtt) }
        }.onFailure { err ->
            if (localClient?.state?.value?.connectionState != ConnectionState.CONNECTED) {
                _state.update {
                    it.copy(
                        connectionState = ConnectionState.OFFLINE,
                        errorMessage = err.message ?: "Hors ligne"
                    )
                }
            }
        }
    }

    internal fun mapDpsToCloudCommands(dps: Map<Int, JsonPrimitive>): List<Pair<String, JsonPrimitive>> {
        val list = ArrayList<Pair<String, JsonPrimitive>>(dps.size)
        for ((dpId, value) in dps) {
            if (config.type == DeviceType.ROLLER_SHUTTER) {
                when (dpId) {
                    config.shutterControlDp -> {
                        val raw = value.contentOrNull.orEmpty()
                        val cloudVal = when (raw) {
                            config.shutterOpenValue -> "open"
                            config.shutterCloseValue -> "close"
                            config.shutterStopValue -> "stop"
                            else -> raw
                        }
                        list += "control" to JsonPrimitive(cloudVal)
                    }
                    config.shutterPositionDp -> list += "percent_control" to value
                }
            } else if (dpId == config.countdownDp) {
                list += "countdown_1" to value
            } else {
                val code = config.channels.find { it.dpId == dpId }?.commandCode ?: "switch_$dpId"
                list += code to value
            }
        }
        return list
    }

    companion object {
        private const val CLOUD_INITIAL_DELAY_MS = 1_800L
        private const val CLOUD_POLL_INTERVAL_MS = 6_000L
        private const val MIN_CLOUD_RTT_MS = 1
        private const val MAX_CLOUD_RTT_MS = 9_999
        private const val NANOS_PER_MILLI = 1_000_000L

        fun isPrivateLanIp(ip: String): Boolean = TuyaTransport.isPrivateLanIp(ip)

        private fun elapsedRttMs(startNs: Long): Int =
            ((System.nanoTime() - startNs) / NANOS_PER_MILLI).toInt().coerceIn(MIN_CLOUD_RTT_MS, MAX_CLOUD_RTT_MS)
    }
}
