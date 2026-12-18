package com.voltlite.app.viewmodel

import com.voltlite.app.data.DeviceRepository
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.model.ShutterDirection
import com.voltlite.app.model.TuyaProtocolVersion
import com.voltlite.app.platform.VoltPlatform
import com.voltlite.app.protocol.DeviceController
import com.voltlite.app.protocol.HybridDeviceController
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.PhoneSyncClient
import com.voltlite.app.protocol.PhoneSyncClientState
import com.voltlite.app.protocol.PhoneSyncPeer
import com.voltlite.app.protocol.PhoneSyncSession
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeImporter
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.update.AppReleaseInfo
import com.voltlite.app.update.AppUpdateManager
import com.voltlite.app.update.UpdateState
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

class MainViewModel(
    private val platform: VoltPlatform,
    private val viewModelScope: CoroutineScope
) {

    // Lazy so disk storage never touches the main thread during cold start.
    private val repository by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        DeviceRepository(platform.store)
    }
    private val phoneSync = PhoneSyncController(viewModelScope, platform::acquireMulticastLock)
    private val lanResolver = LanIpResolver(
        scope = viewModelScope,
        acquireMulticastLock = platform::acquireMulticastLock,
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

    private val _smartLifeTokenFlow = MutableStateFlow<SmartLifeTokenInfo?>(null)
    val smartLifeTokenFlow: StateFlow<SmartLifeTokenInfo?> = _smartLifeTokenFlow.asStateFlow()

    private val updateManager = AppUpdateManager(platform, viewModelScope)
    val updateState: StateFlow<UpdateState> = updateManager.state
    val appVersion: String
        get() = platform.appVersion

    val discoveredDevices: StateFlow<List<DiscoveredTuyaDevice>> = lanResolver.discoveredDevices
    val isScanning: StateFlow<Boolean> = lanResolver.isScanning
    val syncSession: StateFlow<PhoneSyncSession?> = phoneSync.session
    val syncError: StateFlow<String?> = phoneSync.error

    private val _phoneSyncClientState = MutableStateFlow<PhoneSyncClientState>(PhoneSyncClientState.Idle)
    val phoneSyncClientState: StateFlow<PhoneSyncClientState> = _phoneSyncClientState.asStateFlow()
    private var phoneSyncClientJob: Job? = null

    private val controllers = ConcurrentHashMap<String, DeviceController>()
    private val observerJobs = ConcurrentHashMap<String, Job>()
    private val deviceStateFlows = ConcurrentHashMap<String, MutableStateFlow<DeviceRuntimeState>>()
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
            setSmartLifeToken(token)
            synchronized(deviceLock) { updateDevicesStateLocked(loaded) }
            loaded.forEach { attachController(it, warmOnConnect = isForeground) }
            if (loaded.any { !HybridDeviceController.isPrivateLanIp(it.ip) }) {
                lanResolver.resolveMissingIps()
            }
            if (!localOnly && token != null) {
                syncDeviceStrategies()
            }
        }
        viewModelScope.launch(Dispatchers.IO) {
            delay(UPDATE_STARTUP_DELAY_MS)
            updateManager.checkForUpdate(force = false)
        }
    }

    fun setForeground(foreground: Boolean) {
        isForeground = foreground
        platform.setLowLatencyWifiWanted(foreground)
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

    fun deviceStateFlow(deviceId: String): StateFlow<DeviceRuntimeState> =
        deviceStateFlows.computeIfAbsent(deviceId) {
            MutableStateFlow(_runtimeStates.value[deviceId] ?: EMPTY_RUNTIME_STATE)
        }.asStateFlow()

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

    fun renameChannel(deviceId: String, dpId: Int, newName: String) {
        val trimmed = newName.trim().take(MAX_CHANNEL_NAME_LENGTH)
        if (trimmed.isEmpty()) return
        val changed = synchronized(deviceLock) {
            val currentList = _devices.value
            val idx = currentList.indexOfFirst { it.id == deviceId }
            if (idx < 0) return@synchronized false
            val cfg = currentList[idx]
            val chIdx = cfg.channels.indexOfFirst { it.dpId == dpId }
            if (chIdx < 0 || cfg.channels[chIdx].name == trimmed) return@synchronized false
            val updatedChannels = cfg.channels.toMutableList().apply {
                set(chIdx, get(chIdx).copy(name = trimmed))
            }
            val updatedList = currentList.toMutableList().apply {
                set(idx, cfg.copy(channels = updatedChannels))
            }
            updateDevicesStateLocked(updatedList)
            true
        }
        if (changed) persistDevicesAsync()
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
        val updatedEntries = ArrayList<Pair<String, DeviceRuntimeState>>(targets.size)
        _runtimeStates.update { map ->
            map.toMutableMap().apply {
                for (cfg in targets) {
                    val cur = this[cfg.id] ?: continue
                    if (cur.isAnyOn) {
                        val next = cur.copy(channelStates = cur.channelStates.withChannels(cfg.channels, false))
                        this[cfg.id] = next
                        updatedEntries += cfg.id to next
                    }
                }
            }
        }
        for ((id, st) in updatedEntries) {
            deviceStateFlows[id]?.value = st
        }
        targets.forEach { cfg ->
            launchSetDps(cfg.id, cfg.channels.associate { it.dpId to JsonPrimitive(false) })
        }
    }

    fun refreshDevice(deviceId: String) {
        viewModelScope.launch(Dispatchers.IO) { controllers[deviceId]?.refresh() }
        val cfg = deviceMap[deviceId]
        if (cfg != null && !HybridDeviceController.isPrivateLanIp(cfg.ip)) {
            lanResolver.resolveMissingIps()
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
        tokenInfo: SmartLifeTokenInfo,
        imported: List<SmartLifeImportedDevice>
    ) {
        val toReconnect = withContext(Dispatchers.IO) {
            setSmartLifeToken(tokenInfo)
            repository.saveSmartLifeToken(tokenInfo)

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
        lanResolver.resolveMissingIps()
        if (!_localOnlyMode.value) syncDeviceStrategies()
    }

    fun importDeviceFromTuyaCloud(info: ImportedTuyaDeviceInfo) {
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
        lanResolver.resolveMissingIps()
    }

    suspend fun importPairedSmartLifeDevice(
        tokenInfo: SmartLifeTokenInfo,
        imported: SmartLifeImportedDevice,
        customName: String,
        customRoom: String,
        customType: DeviceType,
        customChannels: List<ChannelConfig>
    ) {
        val finalName = customName.trim().ifBlank { imported.name }
        val finalRoom = customRoom.trim().ifBlank { imported.roomName.ifBlank { DEFAULT_IMPORT_ROOM } }
        val finalChannels = if (customType == DeviceType.ROLLER_SHUTTER) {
            emptyList()
        } else {
            customChannels.ifEmpty { imported.channels }
        }
        val mergedDevice = withContext(Dispatchers.IO) {
            setSmartLifeToken(tokenInfo)
            repository.saveSmartLifeToken(tokenInfo)

            var result: DeviceConfig? = null
            val snapshot = synchronized(deviceLock) {
                val mutable = _devices.value.toMutableList()
                val existingIdx = mutable.indexOfFirst { it.id == imported.id || it.deviceId == imported.id }
                val existing = if (existingIdx >= 0) mutable[existingIdx] else null
                val merged = mergeImportedDevice(
                    existing = existing,
                    id = imported.id,
                    name = finalName,
                    defaultRoom = finalRoom,
                    category = imported.category,
                    rawChannels = finalChannels,
                    localKey = imported.localKey,
                    lanIp = imported.lanIp
                ).copy(
                    room = finalRoom,
                    type = customType,
                    channels = finalChannels
                )
                if (existingIdx >= 0) {
                    mutable[existingIdx] = merged
                } else {
                    mutable.add(merged)
                }
                result = merged
                mutable.toList().also(::updateDevicesStateLocked)
            }
            persistMutex.withLock { repository.saveDevices(snapshot) }
            result
        }

        mergedDevice?.let(::reattachController)
        lanResolver.resolveMissingIps()
        if (!_localOnlyMode.value) syncDeviceStrategies()
    }

    fun addPairedLocalDevice(
        discovered: DiscoveredTuyaDevice,
        customName: String,
        customRoom: String,
        type: DeviceType,
        channels: List<ChannelConfig>
    ) {
        val gwId = discovered.gwId
        val existing = deviceMap[gwId]
            ?: _devices.value.find { it.deviceId == gwId && gwId.isNotBlank() }
        val id = existing?.id ?: gwId.ifBlank { java.util.UUID.randomUUID().toString() }
        val protocolVersion = if (discovered.version.isNotBlank()) {
            TuyaProtocolVersion.fromCode(discovered.version)
        } else {
            existing?.protocolVersion ?: TuyaProtocolVersion.V3_3
        }
        val config = (existing ?: DeviceConfig(
            id = id,
            name = customName.trim().ifBlank { "Appareil Tuya" },
            room = customRoom.trim().ifBlank { DEFAULT_IMPORT_ROOM },
            type = type,
            deviceId = gwId
        )).copy(
            name = customName.trim().ifBlank { existing?.name ?: "Appareil Tuya" },
            room = customRoom.trim().ifBlank { existing?.room ?: DEFAULT_IMPORT_ROOM },
            type = type,
            ip = discovered.ip.ifBlank { existing?.ip ?: "" },
            deviceId = gwId.ifBlank { existing?.deviceId ?: "" },
            protocolVersion = protocolVersion,
            channels = if (type == DeviceType.ROLLER_SHUTTER) emptyList() else channels
        )
        addOrUpdateDevice(config)
    }

    fun checkForUpdatesManual() = updateManager.checkForUpdate(force = true)

    fun saveUpdateGitHubToken(token: String) = updateManager.saveGitHubTokenAndRecheck(token)

    fun downloadUpdate(release: AppReleaseInfo) = updateManager.downloadUpdate(release)

    fun installReadyUpdate() = updateManager.installReadyUpdate()

    fun skipUpdateVersion(version: String) = updateManager.skipVersion(version)

    fun dismissUpdate() = updateManager.dismiss()

    fun openUpdateReleasePage(release: AppReleaseInfo): Boolean = updateManager.openReleasePage(release)

    fun setLocalOnlyMode(enabled: Boolean) {
        _localOnlyMode.value = enabled
        viewModelScope.launch(Dispatchers.IO) {
            repository.saveLocalOnlyMode(enabled)
            reattachAllControllers()
            if (!enabled) syncDeviceStrategies()
        }
    }

    fun clearCloudToken() {
        setSmartLifeToken(null)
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

    fun discoverPhoneSyncPeers() {
        phoneSyncClientJob?.cancel()
        _phoneSyncClientState.value = PhoneSyncClientState.Searching
        phoneSyncClientJob = viewModelScope.launch(Dispatchers.IO) {
            val peers = PhoneSyncClient.discoverPhones()
            _phoneSyncClientState.value = if (peers.isEmpty()) {
                PhoneSyncClientState.NotFound
            } else {
                PhoneSyncClientState.Found(peers)
            }
        }
    }

    fun probePhoneSyncPeer(addressInput: String) {
        phoneSyncClientJob?.cancel()
        _phoneSyncClientState.value = PhoneSyncClientState.Searching
        phoneSyncClientJob = viewModelScope.launch(Dispatchers.IO) {
            PhoneSyncClient.probePhone(addressInput)
                .onSuccess { peer ->
                    _phoneSyncClientState.value = PhoneSyncClientState.Found(listOf(peer))
                }
                .onFailure { err ->
                    _phoneSyncClientState.value = PhoneSyncClientState.Error(
                        err.message ?: "Impossible de joindre le téléphone à cette adresse."
                    )
                }
        }
    }

    fun syncDevicesFromPhone(peer: PhoneSyncPeer) {
        phoneSyncClientJob?.cancel()
        _phoneSyncClientState.value = PhoneSyncClientState.Syncing(peer)
        phoneSyncClientJob = viewModelScope.launch(Dispatchers.IO) {
            val rawJson = PhoneSyncClient.fetchExportJson(peer.ip, peer.port).getOrElse { err ->
                _phoneSyncClientState.value = PhoneSyncClientState.Error(
                    err.message ?: "Échec du transfert depuis ${peer.ip}:${peer.port}."
                )
                return@launch
            }
            importDevicesFromJsonInternal(rawJson)
                .onSuccess { count ->
                    _phoneSyncClientState.value = PhoneSyncClientState.Synced(count, peer)
                }
                .onFailure { err ->
                    _phoneSyncClientState.value = PhoneSyncClientState.Error(
                        err.message ?: "Données reçues invalides."
                    )
                }
        }
    }

    fun importDevicesFromJson(rawJson: String) {
        phoneSyncClientJob?.cancel()
        phoneSyncClientJob = viewModelScope.launch(Dispatchers.IO) {
            importDevicesFromJsonInternal(rawJson)
                .onSuccess { count ->
                    _phoneSyncClientState.value = PhoneSyncClientState.Synced(count, peer = null)
                }
                .onFailure { err ->
                    _phoneSyncClientState.value = PhoneSyncClientState.Error(
                        err.message ?: "JSON invalide."
                    )
                }
        }
    }

    fun resetPhoneSyncClient() {
        phoneSyncClientJob?.cancel()
        phoneSyncClientJob = null
        _phoneSyncClientState.value = PhoneSyncClientState.Idle
    }

    private suspend fun importDevicesFromJsonInternal(rawJson: String): Result<Int> {
        val imported = PhoneSyncClient.parseExportedDevices(rawJson).getOrElse {
            return Result.failure(it)
        }
        val toReconnect = mutableListOf<DeviceConfig>()
        val snapshot = synchronized(deviceLock) {
            val mutable = _devices.value.toMutableList()
            val indexById = HashMap<String, Int>(mutable.size + imported.size)
            val indexByDevId = HashMap<String, Int>(mutable.size + imported.size)
            mutable.forEachIndexed { idx, cfg ->
                indexById[cfg.id] = idx
                if (cfg.deviceId.isNotBlank()) indexByDevId[cfg.deviceId] = idx
            }

            for (item in imported) {
                val existingIdx = indexById[item.id]
                    ?: item.deviceId.takeIf { it.isNotBlank() }?.let { indexByDevId[it] }
                val existing = existingIdx?.let { mutable[it] }
                val normalized = if (existing != null) {
                    item.copy(
                        id = existing.id,
                        ip = item.ip.ifBlank { existing.ip }
                    )
                } else {
                    item
                }
                if (existingIdx != null) {
                    mutable[existingIdx] = normalized
                } else {
                    indexById[normalized.id] = mutable.size
                    if (normalized.deviceId.isNotBlank()) indexByDevId[normalized.deviceId] = mutable.size
                    mutable.add(normalized)
                }
                if (needsControllerReconnect(existing, normalized)) toReconnect.add(normalized)
            }
            mutable.toList().also(::updateDevicesStateLocked)
        }
        persistMutex.withLock { repository.saveDevices(snapshot) }
        toReconnect.forEach(::reattachController)
        if (snapshot.any { !HybridDeviceController.isPrivateLanIp(it.ip) }) {
            lanResolver.resolveMissingIps()
        }
        return Result.success(imported.size)
    }

    fun deleteDevice(deviceId: String) {
        detachController(deviceId)
        synchronized(deviceLock) {
            updateDevicesStateLocked(_devices.value.filterNot { it.id == deviceId })
        }
        persistDevicesAsync()
        deviceStateFlows.remove(deviceId)
        _runtimeStates.update { if (deviceId in it) it - deviceId else it }
    }

    fun startLanScan() = lanResolver.startScan()

    fun stopLanScan() = lanResolver.stopScan()

    fun close() {
        backgroundDisconnectJob?.cancel()
        phoneSyncClientJob?.cancel()
        lanResolver.stopScan()
        updateManager.close()
        val syncToStop = phoneSync.takeForShutdown()
        observerJobs.values.forEach { it.cancel() }
        observerJobs.clear()
        deviceStateFlows.clear()
        val toDisconnect = controllers.values.toList()
        controllers.clear()
        platform.markWifiLockReleased()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            syncToStop?.stop()
            toDisconnect.forEach {
                it.releaseWarmSocket()
                it.disconnect()
            }
            platform.applyWifiLockState()
        }
    }

    private fun setSmartLifeToken(token: SmartLifeTokenInfo?) {
        smartLifeToken = token
        _smartLifeTokenFlow.value = token
        _hasCloudToken.value = token != null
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
        var published: DeviceRuntimeState? = null
        _runtimeStates.update { map ->
            val cur = map[deviceId] ?: EMPTY_RUNTIME_STATE
            val next = transform(cur)
            if (next == cur) {
                published = null
                map
            } else {
                published = next
                map + (deviceId to next)
            }
        }
        published?.let { next ->
            deviceStateFlows.computeIfAbsent(deviceId) { MutableStateFlow(next) }.value = next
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
                setSmartLifeToken(updated)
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
                setSmartLifeToken(updated)
                viewModelScope.launch(Dispatchers.IO) { repository.saveSmartLifeToken(updated) }
            },
            onWrongIpOrKey = { lanResolver.healDevice(config.id) },
            localOnlyProvider = { _localOnlyMode.value },
            isForegroundProvider = { isForeground }
        )
        controllers[config.id] = controller
        observerJobs[config.id] = viewModelScope.launch(Dispatchers.Default) {
            controller.state.collect { st ->
                val flow = deviceStateFlows.computeIfAbsent(config.id) { MutableStateFlow(st) }
                if (flow.value != st) {
                    flow.value = st
                }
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
        private const val UPDATE_STARTUP_DELAY_MS = 2_000L
        private const val MAX_CHANNEL_NAME_LENGTH = 24
        private const val DEFAULT_IMPORT_ROOM = "Maison"
        private const val CMD_OPEN = "open"
        private const val CMD_CLOSE = "close"
        private const val CMD_STOP = "stop"
        private val NUMERIC_SHUTTER_CODES = setOf("1", "2", "3")
        private val GENERIC_CHANNEL_NAME_REGEX =
            Regex("^(principal|canal\\s*\\d+|prise\\s*\\d+|switch\\s*\\d+|channel\\s*\\d+)$", RegexOption.IGNORE_CASE)

        internal fun isGenericChannelName(name: String): Boolean =
            name.isBlank() || GENERIC_CHANNEL_NAME_REGEX.matches(name.trim())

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

        internal fun mergeImportedDevice(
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
            val existingNamesByDp = existing?.channels?.associate { it.dpId to it.name }.orEmpty()
            val channels = if (type == DeviceType.ROLLER_SHUTTER) {
                emptyList()
            } else {
                rawChannels.map { ch ->
                    val existingName = existingNamesByDp[ch.dpId]?.trim()
                    val chosenName = when {
                        !existingName.isNullOrBlank() && !isGenericChannelName(existingName) -> existingName
                        !existingName.isNullOrBlank() && isGenericChannelName(ch.name) -> existingName
                        else -> ch.name
                    }
                    if (chosenName == ch.name) ch else ch.copy(name = chosenName)
                }
            }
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
