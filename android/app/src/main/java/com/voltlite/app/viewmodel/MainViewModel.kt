package com.voltlite.app.viewmodel

import android.app.Application
import android.content.Context
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.voltlite.app.data.DeviceRepository
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.model.ShutterDirection
import com.voltlite.app.protocol.DeviceController
import com.voltlite.app.protocol.HybridDeviceController
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.PhoneSyncSession
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeImporter
import com.voltlite.app.protocol.SmartLifeTokenInfo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonPrimitive
import java.util.concurrent.ConcurrentHashMap

class MainViewModel(application: Application) : AndroidViewModel(application) {

    // Lazy so SharedPreferences never touches the main thread during cold start.
    private val repository by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        DeviceRepository(getApplication())
    }
    private val wifiLock = LowLatencyWifiLock(application.applicationContext, viewModelScope)
    private val phoneSync = PhoneSyncController(viewModelScope)
    private val lanResolver = LanIpResolver(
        scope = viewModelScope,
        allDevices = { _devices.value },
        findDevice = { deviceMap[it] },
        onDeviceResolved = ::addOrUpdateDevice
    )

    private val _devices = MutableStateFlow<List<DeviceConfig>>(emptyList())
    val devices: StateFlow<List<DeviceConfig>> = _devices.asStateFlow()

    @Volatile
    private var deviceMap: Map<String, DeviceConfig> = emptyMap()

    private val _runtimeStates = MutableStateFlow<Map<String, DeviceRuntimeState>>(emptyMap())
    val runtimeStates: StateFlow<Map<String, DeviceRuntimeState>> = _runtimeStates.asStateFlow()

    private val _selectedRoom = MutableStateFlow<String?>(null)
    val selectedRoom: StateFlow<String?> = _selectedRoom.asStateFlow()

    private val _localOnlyMode = MutableStateFlow(true)
    val localOnlyMode: StateFlow<Boolean> = _localOnlyMode.asStateFlow()

    private val _hasCloudToken = MutableStateFlow(false)
    val hasCloudToken: StateFlow<Boolean> = _hasCloudToken.asStateFlow()

    val discoveredDevices: StateFlow<List<DiscoveredTuyaDevice>> = lanResolver.discoveredDevices
    val isScanning: StateFlow<Boolean> = lanResolver.isScanning
    val syncSession: StateFlow<PhoneSyncSession?> = phoneSync.session

    private val controllers = ConcurrentHashMap<String, DeviceController>()
    private val observerJobs = ConcurrentHashMap<String, Job>()
    private val deviceLock = Any()
    private val persistMutex = Mutex()
    private var backgroundDisconnectJob: Job? = null

    @Volatile
    private var smartLifeToken: SmartLifeTokenInfo? = null

    @Volatile
    private var isForeground: Boolean = true

    init {
        viewModelScope.launch(Dispatchers.IO) {
            val localOnly = repository.loadLocalOnlyMode()
            val token = repository.loadSmartLifeToken()
            val loaded = repository.loadDevices()
            _localOnlyMode.value = localOnly
            smartLifeToken = token
            _hasCloudToken.value = token != null
            synchronized(deviceLock) { updateDevicesStateLocked(loaded) }
            loaded.forEach { attachController(it, warmOnConnect = isForeground) }
            if (loaded.any { !HybridDeviceController.isPrivateLanIp(it.ip) }) {
                lanResolver.resolveMissingIps(getApplication())
            }
            if (!localOnly && token != null) {
                syncDeviceStrategies()
            }
        }
    }

    fun setForeground(foreground: Boolean) {
        isForeground = foreground
        wifiLock.setWanted(foreground)
        if (foreground) {
            backgroundDisconnectJob?.cancel()
            backgroundDisconnectJob = null
            val active = controllers.values.toList()
            if (active.isNotEmpty()) {
                viewModelScope.launch(Dispatchers.IO) {
                    active.forEach { ctrl ->
                        ctrl.connect()
                        ctrl.onForegroundResumed()
                    }
                }
            }
        } else {
            // Release warm TCP sockets immediately so Desktop PCs are never blocked on port 6668.
            controllers.values.forEach { it.releaseWarmSocket() }
            backgroundDisconnectJob?.cancel()
            backgroundDisconnectJob = viewModelScope.launch(Dispatchers.IO) {
                delay(BACKGROUND_DISCONNECT_GRACE_MS)
                if (!isForeground && !phoneSync.isActive) {
                    controllers.values.forEach { it.disconnect() }
                }
            }
        }
    }

    /** One-shot bounded pre-warm on interactive resume (no continuous keep-alive loop). */
    fun onAppResumed() {
        controllers.values.forEach { it.preWarm(PREWARM_RESUME_MS) }
    }

    /** Immediately drops idle warm TCP sockets on pause without aborting in-flight writes. */
    fun onAppPaused() {
        controllers.values.forEach { it.releaseWarmSocket() }
    }

    /** One-shot bounded pre-warm when opening a device's detail screen. */
    fun preWarmDevice(deviceId: String) {
        controllers[deviceId]?.preWarm(PREWARM_DETAIL_MS)
    }

    fun selectRoom(room: String?) {
        _selectedRoom.value = room
    }

    fun toggleChannel(deviceId: String, dpId: Int) {
        val nextOn = !(_runtimeStates.value[deviceId]?.channelStates?.get(dpId) ?: false)
        updateDeviceRuntimeState(deviceId) { cur ->
            cur.copy(channelStates = cur.channelStates + (dpId to nextOn))
        }
        launchSetDps(deviceId, mapOf(dpId to JsonPrimitive(nextOn)))
    }

    fun toggleAllChannels(deviceId: String, turnOn: Boolean) {
        val config = deviceMap[deviceId] ?: return
        val dps = config.channels.associate { it.dpId to JsonPrimitive(turnOn) }
        updateDeviceRuntimeState(deviceId) { cur ->
            cur.copy(channelStates = cur.channelStates.withChannels(config.channels, turnOn))
        }
        launchSetDps(deviceId, dps)
    }

    fun setCountdown(deviceId: String, seconds: Int) {
        val config = deviceMap[deviceId] ?: return
        launchSetDps(deviceId, mapOf(config.countdownDp to JsonPrimitive(seconds)))
    }

    fun controlShutter(deviceId: String, action: String) {
        val config = deviceMap[deviceId] ?: return
        val mappedAction = when (action) {
            CMD_OPEN -> if (config.shutterUseOnOff && config.shutterOpenValue == CMD_OPEN) "on" else config.shutterOpenValue
            CMD_CLOSE -> if (config.shutterUseOnOff && config.shutterCloseValue == CMD_CLOSE) "off" else config.shutterCloseValue
            CMD_STOP -> config.shutterStopValue
            else -> action
        }
        val targetDir = config.resolveShutterDirection(mappedAction, ShutterDirection.IDLE)
        updateDeviceRuntimeState(deviceId) { cur ->
            if (cur.shutterMoving == targetDir) cur else cur.copy(shutterMoving = targetDir)
        }
        launchSetDps(deviceId, mapOf(config.shutterControlDp to JsonPrimitive(mappedAction)))
    }

    fun setShutterPosition(deviceId: String, percent: Int) {
        val config = deviceMap[deviceId] ?: return
        val clamped = percent.coerceIn(0, 100)
        updateDeviceRuntimeState(deviceId) { cur ->
            if (cur.shutterPosition == clamped) cur else cur.copy(shutterPosition = clamped)
        }
        launchSetDps(deviceId, mapOf(config.shutterPositionDp to JsonPrimitive(clamped)))
    }

    fun turnAllOff() {
        val targets = _devices.value.filter { it.channels.isNotEmpty() }
        if (targets.isEmpty()) return
        _runtimeStates.update { map ->
            map.toMutableMap().apply {
                for (cfg in targets) {
                    val cur = this[cfg.id] ?: continue
                    if (cur.isAnyOn) {
                        this[cfg.id] = cur.copy(channelStates = cur.channelStates.withChannels(cfg.channels, false))
                    }
                }
            }
        }
        targets.forEach { cfg ->
            launchSetDps(cfg.id, cfg.channels.associate { it.dpId to JsonPrimitive(false) })
        }
    }

    fun refreshDevice(context: Context, deviceId: String) {
        viewModelScope.launch(Dispatchers.IO) { controllers[deviceId]?.refresh() }
        val cfg = deviceMap[deviceId]
        if (cfg != null && !HybridDeviceController.isPrivateLanIp(cfg.ip)) {
            lanResolver.resolveMissingIps(context)
        }
    }

    fun addOrUpdateDevice(config: DeviceConfig) {
        val shouldReconnect = synchronized(deviceLock) {
            val currentList = _devices.value
            val existingIndex = currentList.indexOfFirst { it.id == config.id }
            val existing = if (existingIndex >= 0) currentList[existingIndex] else null
            if (existing == config) return
            val updated = if (existingIndex >= 0) {
                currentList.toMutableList().apply { set(existingIndex, config) }
            } else {
                currentList + config
            }
            updateDevicesStateLocked(updated)
            needsControllerReconnect(existing, config)
        }
        persistDevicesAsync()
        if (shouldReconnect) reattachController(config)
    }

    suspend fun importDevicesFromSmartLife(
        context: Context,
        tokenInfo: SmartLifeTokenInfo,
        imported: List<SmartLifeImportedDevice>
    ) {
        val appCtx = context.applicationContext
        val toReconnect = withContext(Dispatchers.IO) {
            smartLifeToken = tokenInfo
            repository.saveSmartLifeToken(tokenInfo)
            _hasCloudToken.value = true

            val changed = mutableListOf<DeviceConfig>()
            val snapshot = synchronized(deviceLock) {
                val mutable = _devices.value.toMutableList()
                val indexById = HashMap<String, Int>(mutable.size + imported.size)
                mutable.forEachIndexed { idx, cfg -> indexById[cfg.id] = idx }

                for (item in imported) {
                    val existingIdx = indexById[item.id]
                    val existing = existingIdx?.let { mutable[it] }
                    val merged = mergeImportedDevice(
                        existing = existing,
                        id = item.id,
                        name = item.name,
                        defaultRoom = item.roomName,
                        category = item.category,
                        rawChannels = item.channels,
                        localKey = item.localKey,
                        lanIp = item.lanIp
                    )
                    if (existingIdx != null) {
                        mutable[existingIdx] = merged
                    } else {
                        indexById[merged.id] = mutable.size
                        mutable.add(merged)
                    }
                    if (needsControllerReconnect(existing, merged)) changed.add(merged)
                }
                mutable.toList().also(::updateDevicesStateLocked)
            }
            persistMutex.withLock { repository.saveDevices(snapshot) }
            changed
        }

        toReconnect.forEach(::reattachController)
        lanResolver.resolveMissingIps(appCtx)
        if (!_localOnlyMode.value) syncDeviceStrategies()
    }

    fun importDeviceFromTuyaCloud(context: Context, info: ImportedTuyaDeviceInfo) {
        val existing = deviceMap[info.deviceId]
            ?: _devices.value.find { it.deviceId == info.deviceId }
        val merged = mergeImportedDevice(
            existing = existing,
            id = info.deviceId,
            name = info.name,
            defaultRoom = DEFAULT_IMPORT_ROOM,
            category = info.category,
            rawChannels = info.channels,
            localKey = info.localKey,
            lanIp = ""
        )
        addOrUpdateDevice(merged)
        lanResolver.resolveMissingIps(context)
    }

    fun setLocalOnlyMode(enabled: Boolean) {
        _localOnlyMode.value = enabled
        viewModelScope.launch(Dispatchers.IO) {
            repository.saveLocalOnlyMode(enabled)
            reattachAllControllers()
            if (!enabled) syncDeviceStrategies()
        }
    }

    fun clearCloudToken() {
        smartLifeToken = null
        _hasCloudToken.value = false
        viewModelScope.launch(Dispatchers.IO) {
            repository.saveSmartLifeToken(null)
            reattachAllControllers()
        }
    }

    fun rescanAndHealAllLanIps() = lanResolver.healAll()

    fun exportDevicesJson(): String = repository.exportDevicesJson(_devices.value)

    fun startPhoneSyncServer() {
        if (_devices.value.isEmpty()) return
        phoneSync.start(
            infoProvider = {
                val list = _devices.value
                list.size to list.map { it.name }
            },
            jsonProvider = ::exportDevicesJson
        )
    }

    fun stopPhoneSyncServer() = phoneSync.stop()

    fun deleteDevice(deviceId: String) {
        detachController(deviceId)
        synchronized(deviceLock) {
            updateDevicesStateLocked(_devices.value.filterNot { it.id == deviceId })
        }
        persistDevicesAsync()
        _runtimeStates.update { if (deviceId in it) it - deviceId else it }
    }

    fun startLanScan(context: Context) = lanResolver.startScan(context)

    fun stopLanScan() = lanResolver.stopScan()

    override fun onCleared() {
        backgroundDisconnectJob?.cancel()
        lanResolver.stopScan()
        val syncToStop = phoneSync.takeForShutdown()
        observerJobs.values.forEach { it.cancel() }
        observerJobs.clear()
        val toDisconnect = controllers.values.toList()
        controllers.clear()
        wifiLock.markReleased()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            syncToStop?.stop()
            toDisconnect.forEach {
                it.releaseWarmSocket()
                it.disconnect()
            }
            wifiLock.applyState()
        }
        super.onCleared()
    }

    private fun updateDevicesStateLocked(updated: List<DeviceConfig>) {
        deviceMap = updated.associateBy { it.id }
        _devices.value = updated
    }

    private fun persistDevicesAsync() {
        viewModelScope.launch(Dispatchers.IO) {
            persistMutex.withLock { repository.saveDevices(_devices.value) }
        }
    }

    private inline fun updateDeviceRuntimeState(
        deviceId: String,
        crossinline transform: (DeviceRuntimeState) -> DeviceRuntimeState
    ) {
        _runtimeStates.update { map ->
            val cur = map[deviceId] ?: EMPTY_RUNTIME_STATE
            val next = transform(cur)
            if (next == cur) map else map + (deviceId to next)
        }
    }

    private fun launchSetDps(deviceId: String, dps: Map<Int, JsonPrimitive>) {
        viewModelScope.launch(Dispatchers.IO) {
            controllers[deviceId]?.setDps(dps)
        }
    }

    private fun syncDeviceStrategies() {
        val token = smartLifeToken ?: return
        viewModelScope.launch(Dispatchers.IO) {
            val activeToken = SmartLifeImporter.refreshTokenIfNeeded(token) { updated ->
                smartLifeToken = updated
                repository.saveSmartLifeToken(updated)
            }
            val toSync = _devices.value.filter { it.type == DeviceType.ROLLER_SHUTTER && !it.strategySynced }
            for (dev in toSync) {
                SmartLifeImporter.fetchLocalStrategy(activeToken, dev.deviceId).onSuccess { st ->
                    val latest = deviceMap[dev.id] ?: return@onSuccess
                    addOrUpdateDevice(
                        latest.copy(
                            shutterControlDp = st.shutterControlDp,
                            shutterOpenValue = st.shutterOpenValue,
                            shutterCloseValue = st.shutterCloseValue,
                            shutterStopValue = st.shutterStopValue,
                            shutterSupportsPosition = st.shutterSupportsPosition,
                            strategySynced = true
                        )
                    )
                }
            }
        }
    }

    private fun reattachAllControllers() = _devices.value.forEach(::reattachController)

    private fun reattachController(config: DeviceConfig) {
        detachController(config.id)
        attachController(config, warmOnConnect = isForeground)
    }

    private fun attachController(config: DeviceConfig, warmOnConnect: Boolean = false) {
        val controller: DeviceController = HybridDeviceController(
            config = config,
            scope = viewModelScope,
            tokenProvider = { smartLifeToken },
            onTokenUpdated = { updated ->
                smartLifeToken = updated
                viewModelScope.launch(Dispatchers.IO) { repository.saveSmartLifeToken(updated) }
            },
            onWrongIpOrKey = { lanResolver.healDevice(config.id) },
            localOnlyProvider = { _localOnlyMode.value },
            isForegroundProvider = { isForeground }
        )
        controllers[config.id] = controller
        observerJobs[config.id] = viewModelScope.launch(Dispatchers.Default) {
            controller.state.collect { st ->
                _runtimeStates.update { map ->
                    if (map[config.id] == st) map else map + (config.id to st)
                }
                if (config.type == DeviceType.ROLLER_SHUTTER && st.dps.isNotEmpty()) {
                    maybeAutoDetectNumericShutter(config, st)
                }
            }
        }
        viewModelScope.launch(Dispatchers.IO) {
            controller.connect()
            if (warmOnConnect) controller.preWarm(PREWARM_RESUME_MS)
        }
    }

    private fun maybeAutoDetectNumericShutter(initial: DeviceConfig, st: DeviceRuntimeState) {
        val latest = deviceMap[initial.id] ?: initial
        if (latest.shutterOpenValue == "1" && latest.strategySynced) return
        if (st.dps[latest.shutterControlDp]?.content !in NUMERIC_SHUTTER_CODES) return
        addOrUpdateDevice(
            latest.copy(
                shutterOpenValue = "1",
                shutterCloseValue = "2",
                shutterStopValue = "3",
                shutterUseOnOff = false,
                shutterSupportsPosition = st.dps.containsKey(latest.shutterPositionDp) ||
                    st.dps.containsKey(latest.shutterCurrentPosDp),
                strategySynced = true
            )
        )
    }

    private fun detachController(deviceId: String) {
        observerJobs.remove(deviceId)?.cancel()
        controllers.remove(deviceId)?.let { ctrl ->
            ctrl.releaseWarmSocket()
            viewModelScope.launch(Dispatchers.IO) { ctrl.disconnect() }
        }
    }

    companion object {
        internal val EMPTY_RUNTIME_STATE = DeviceRuntimeState()

        private const val PREWARM_RESUME_MS = 3_500L
        private const val PREWARM_DETAIL_MS = 4_000L
        private const val BACKGROUND_DISCONNECT_GRACE_MS = 1_500L
        private const val DEFAULT_IMPORT_ROOM = "Maison"
        private const val CMD_OPEN = "open"
        private const val CMD_CLOSE = "close"
        private const val CMD_STOP = "stop"
        private val NUMERIC_SHUTTER_CODES = setOf("1", "2", "3")

        private fun Map<Int, Boolean>.withChannels(
            channels: List<ChannelConfig>,
            value: Boolean
        ): Map<Int, Boolean> = toMutableMap().apply {
            for (ch in channels) put(ch.dpId, value)
        }

        private fun needsControllerReconnect(existing: DeviceConfig?, updated: DeviceConfig): Boolean =
            existing == null ||
                existing.ip != updated.ip ||
                existing.deviceId != updated.deviceId ||
                existing.localKey != updated.localKey ||
                existing.protocolVersion != updated.protocolVersion ||
                existing.type != updated.type ||
                existing.channels != updated.channels ||
                existing.shutterControlDp != updated.shutterControlDp ||
                existing.shutterOpenValue != updated.shutterOpenValue ||
                existing.shutterCloseValue != updated.shutterCloseValue ||
                existing.shutterStopValue != updated.shutterStopValue

        private fun mergeImportedDevice(
            existing: DeviceConfig?,
            id: String,
            name: String,
            defaultRoom: String,
            category: String,
            rawChannels: List<ChannelConfig>,
            localKey: String,
            lanIp: String
        ): DeviceConfig {
            val type = SmartLifeImporter.mapCategoryToDeviceType(category, rawChannels.map { it.dpId })
            val channels = if (type == DeviceType.ROLLER_SHUTTER) emptyList() else rawChannels
            val base = existing ?: DeviceConfig(
                id = id,
                name = name,
                room = defaultRoom,
                type = type,
                deviceId = id
            )
            return base.copy(
                name = name,
                room = existing?.room?.takeIf { it.isNotBlank() } ?: defaultRoom,
                type = type,
                ip = lanIp.ifBlank { existing?.ip ?: "" },
                deviceId = id,
                localKey = localKey,
                channels = channels
            )
        }
    }
}
