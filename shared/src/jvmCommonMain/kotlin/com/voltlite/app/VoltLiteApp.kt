package com.voltlite.app

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.ui.AddDevicePairTab
import com.voltlite.app.ui.AddDeviceScreen
import com.voltlite.app.ui.DeviceDetailScreen
import com.voltlite.app.ui.HomeScreen
import com.voltlite.app.ui.UpdateDialog
import com.voltlite.app.ui.collectDeviceConfigAsState
import com.voltlite.app.update.UpdateState
import com.voltlite.app.viewmodel.MainViewModel
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

private const val NAV_FADE_IN_MS = 100
private const val NAV_FADE_OUT_MS = 75

sealed interface VoltScreen {
    data object Home : VoltScreen
    data class Detail(val deviceId: String) : VoltScreen
    data class AddEdit(val deviceId: String? = null) : VoltScreen
}

private val ScreenTransition = fadeIn(tween(NAV_FADE_IN_MS)) togetherWith fadeOut(tween(NAV_FADE_OUT_MS))

@Composable
fun VoltLiteApp(
    viewModel: MainViewModel,
    currentScreen: VoltScreen,
    onScreenChange: (VoltScreen) -> Unit
) {
    val goHome = remember(onScreenChange) { { onScreenChange(VoltScreen.Home) } }
    val openDevice = remember(viewModel, onScreenChange) {
        { id: String ->
            viewModel.preWarmDevice(id)
            onScreenChange(VoltScreen.Detail(id))
        }
    }
    val openAdd = remember(onScreenChange) { { onScreenChange(VoltScreen.AddEdit(null)) } }
    val openEdit = remember(onScreenChange) { { id: String -> onScreenChange(VoltScreen.AddEdit(id)) } }

    AnimatedContent(
        targetState = currentScreen,
        transitionSpec = { ScreenTransition },
        label = "screenNav"
    ) { screen ->
        when (screen) {
            is VoltScreen.Home -> HomeRoute(viewModel, openDevice, openAdd)
            is VoltScreen.Detail -> DetailRoute(viewModel, screen.deviceId, goHome, openEdit)
            is VoltScreen.AddEdit -> AddEditRoute(viewModel, screen.deviceId, goHome)
        }
    }
}

@Composable
private fun HomeRoute(
    viewModel: MainViewModel,
    onOpenDevice: (String) -> Unit,
    onAddDevice: () -> Unit
) {
    val devices by viewModel.devices.collectAsState()
    val selectedRoom by viewModel.selectedRoom.collectAsState()
    val localOnlyMode by viewModel.localOnlyMode.collectAsState()
    val hasCloudToken by viewModel.hasCloudToken.collectAsState()
    var showUpdateDialog by remember { mutableStateOf(false) }

    // Collect only the concise banner label here so download progress ticks (10x/s) never recompose HomeScreen.
    val updateBannerFlow = remember(viewModel.updateState) {
        viewModel.updateState.map(::formatUpdateBannerText).distinctUntilChanged()
    }
    val updateBannerText by updateBannerFlow.collectAsState(
        initial = formatUpdateBannerText(viewModel.updateState.value)
    )
    val openUpdateDialog = remember { { showUpdateDialog = true } }
    val checkForUpdates = remember(viewModel) {
        {
            showUpdateDialog = true
            viewModel.checkForUpdatesManual()
        }
    }

    HomeScreen(
        devices = devices,
        runtimeStatesFlow = viewModel.runtimeStates,
        deviceStateFlowProvider = viewModel::deviceStateFlow,
        selectedRoom = selectedRoom,
        localOnlyMode = localOnlyMode,
        hasCloudToken = hasCloudToken,
        onSelectRoom = viewModel::selectRoom,
        onOpenDevice = onOpenDevice,
        onAddDevice = onAddDevice,
        onToggleChannel = viewModel::toggleChannel,
        onToggleAllChannels = viewModel::toggleAllChannels,
        onRenameChannel = viewModel::renameChannel,
        onControlShutter = viewModel::controlShutter,
        onTurnAllOff = viewModel::turnAllOff,
        onToggleLocalOnly = viewModel::setLocalOnlyMode,
        onClearCloudToken = viewModel::clearCloudToken,
        onRescanLan = viewModel::rescanAndHealAllLanIps,
        syncSessionFlow = viewModel.syncSession,
        syncErrorFlow = viewModel.syncError,
        onStartPhoneSync = viewModel::startPhoneSyncServer,
        onStopPhoneSync = viewModel::stopPhoneSyncServer,
        onExportJson = viewModel::exportDevicesJson,
        phoneSyncClientStateFlow = viewModel.phoneSyncClientState,
        onDiscoverPhonePeers = viewModel::discoverPhoneSyncPeers,
        onProbePhonePeer = viewModel::probePhoneSyncPeer,
        onSyncFromPhone = viewModel::syncDevicesFromPhone,
        onImportDevicesJson = viewModel::importDevicesFromJson,
        onResetPhoneSyncClient = viewModel::resetPhoneSyncClient,
        updateBannerText = updateBannerText,
        onOpenUpdate = openUpdateDialog,
        onCheckForUpdates = checkForUpdates,
        appVersion = viewModel.appVersion
    )

    if (showUpdateDialog) {
        UpdateDialogHost(
            viewModel = viewModel,
            onClose = { showUpdateDialog = false }
        )
    }
}

private fun formatUpdateBannerText(state: UpdateState): String? = when (state) {
    is UpdateState.Available -> "Mise à jour v${state.release.version}"
    is UpdateState.Downloading -> "Mise à jour v${state.release.version}"
    is UpdateState.Verifying -> "Mise à jour v${state.release.version}"
    is UpdateState.ReadyToInstall -> "Installer v${state.release.version}"
    else -> null
}

@Composable
private fun UpdateDialogHost(
    viewModel: MainViewModel,
    onClose: () -> Unit
) {
    val updateState by viewModel.updateState.collectAsState()
    UpdateDialog(
        state = updateState,
        currentVersion = viewModel.appVersion,
        onDownload = viewModel::downloadUpdate,
        onInstall = viewModel::installReadyUpdate,
        onSkipVersion = { version ->
            viewModel.skipUpdateVersion(version)
            onClose()
        },
        onOpenGitHub = { release -> viewModel.openUpdateReleasePage(release) },
        onSaveGitHubToken = viewModel::saveUpdateGitHubToken,
        onRetry = {
            val st = updateState
            if (st is UpdateState.Error && st.release != null && !st.requiresAuth) {
                viewModel.downloadUpdate(st.release)
            } else {
                viewModel.checkForUpdatesManual()
            }
        },
        onDismiss = {
            val shouldReset = when (updateState) {
                is UpdateState.Available,
                is UpdateState.Downloading,
                is UpdateState.Verifying,
                is UpdateState.ReadyToInstall -> false
                else -> true
            }
            if (shouldReset) viewModel.dismissUpdate()
            onClose()
        }
    )
}

@Composable
private fun DetailRoute(
    viewModel: MainViewModel,
    deviceId: String,
    onBack: () -> Unit,
    onEdit: (String) -> Unit
) {
    val cfg by collectDeviceConfigAsState(viewModel.devices, deviceId)

    LaunchedEffect(deviceId) { viewModel.preWarmDevice(deviceId) }

    val currentCfg = cfg
    if (currentCfg == null) {
        LaunchedEffect(deviceId) { onBack() }
        return
    }

    val stateFlow = remember(viewModel, deviceId) { viewModel.deviceStateFlow(deviceId) }
    val st by stateFlow.collectAsState()
    val onRefresh = remember(viewModel, deviceId) { { viewModel.refreshDevice(deviceId) } }
    val onEditClick = remember(onEdit, deviceId) { { onEdit(deviceId) } }
    val onDelete = remember(viewModel, onBack, deviceId) {
        {
            viewModel.deleteDevice(deviceId)
            onBack()
        }
    }
    val onToggleChannel = remember(viewModel, deviceId) { { dpId: Int -> viewModel.toggleChannel(deviceId, dpId) } }
    val onToggleAll = remember(viewModel, deviceId) { { on: Boolean -> viewModel.toggleAllChannels(deviceId, on) } }
    val onRenameChannel = remember(viewModel, deviceId) { { dpId: Int, name: String -> viewModel.renameChannel(deviceId, dpId, name) } }
    val onSetCountdown = remember(viewModel, deviceId) { { sec: Int -> viewModel.setCountdown(deviceId, sec) } }
    val onControlShutter = remember(viewModel, deviceId) { { act: String -> viewModel.controlShutter(deviceId, act) } }
    val onSetShutterPosition = remember(viewModel, deviceId) { { pct: Int -> viewModel.setShutterPosition(deviceId, pct) } }

    DeviceDetailScreen(
        config = currentCfg,
        state = st,
        onBack = onBack,
        onRefresh = onRefresh,
        onEdit = onEditClick,
        onDelete = onDelete,
        onToggleChannel = onToggleChannel,
        onToggleAll = onToggleAll,
        onSetCountdown = onSetCountdown,
        onControlShutter = onControlShutter,
        onSetShutterPosition = onSetShutterPosition,
        onRenameChannel = onRenameChannel
    )
}

@Composable
private fun AddEditRoute(
    viewModel: MainViewModel,
    deviceId: String?,
    onBack: () -> Unit
) {
    val devices by viewModel.devices.collectAsState()
    val existing by collectDeviceConfigAsState(viewModel.devices, deviceId)
    val discoveredDevices by viewModel.discoveredDevices.collectAsState()
    val isScanning by viewModel.isScanning.collectAsState()
    val smartLifeToken by viewModel.smartLifeTokenFlow.collectAsState()
    val existingDeviceIds = remember(devices) {
        devices.map { it.deviceId }.filter { it.isNotBlank() }.toSet()
    }

    val onStartScan = remember(viewModel) { { viewModel.startLanScan() } }
    val onImportSmartLife: suspend (SmartLifeTokenInfo, List<SmartLifeImportedDevice>) -> Unit =
        remember(viewModel, onBack) {
            { tokenInfo, imported ->
                viewModel.importDevicesFromSmartLife(tokenInfo, imported)
                onBack()
            }
        }
    val onImportTuyaCloud = remember(viewModel, onBack) {
        { info: ImportedTuyaDeviceInfo ->
            viewModel.importDeviceFromTuyaCloud(info)
            onBack()
        }
    }
    val onSave = remember(viewModel, onBack) {
        { saved: DeviceConfig ->
            viewModel.addOrUpdateDevice(saved)
            onBack()
        }
    }
    val onPairedSmartLifeDevice: suspend (SmartLifeTokenInfo, SmartLifeImportedDevice, String, String, DeviceType, List<ChannelConfig>) -> Unit =
        remember(viewModel, onBack) {
            { tokenInfo, imported, customName, customRoom, customType, customChannels ->
                viewModel.importPairedSmartLifeDevice(tokenInfo, imported, customName, customRoom, customType, customChannels)
                onBack()
            }
        }
    val onPairedLocalDevice: (DiscoveredTuyaDevice, String, String, DeviceType, List<ChannelConfig>) -> Unit =
        remember(viewModel, onBack) {
            { discovered, customName, customRoom, type, channels ->
                viewModel.addPairedLocalDevice(discovered, customName, customRoom, type, channels)
                onBack()
            }
        }

    AddDeviceScreen(
        existingDevice = existing,
        discoveredDevices = discoveredDevices,
        isScanning = isScanning,
        onStartScan = onStartScan,
        onStopScan = viewModel::stopLanScan,
        onImportSmartLifeDevices = onImportSmartLife,
        onImportTuyaCloudDevice = onImportTuyaCloud,
        onSave = onSave,
        onBack = onBack,
        pairTabContent = { onSwitchToImport ->
            AddDevicePairTab(
                smartLifeToken = smartLifeToken,
                existingDeviceIds = existingDeviceIds,
                onNeedSmartLifeLogin = onSwitchToImport,
                onPairedSmartLifeDevice = onPairedSmartLifeDevice,
                onPairedLocalDevice = onPairedLocalDevice
            )
        }
    )
}
