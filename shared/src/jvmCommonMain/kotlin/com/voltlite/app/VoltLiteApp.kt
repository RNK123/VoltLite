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
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.ui.AddDeviceScreen
import com.voltlite.app.ui.DeviceDetailScreen
import com.voltlite.app.ui.HomeScreen
import com.voltlite.app.ui.collectDeviceConfigAsState
import com.voltlite.app.ui.collectDeviceStateAsState
import com.voltlite.app.viewmodel.MainViewModel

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
    val syncSession by viewModel.syncSession.collectAsState()

    HomeScreen(
        devices = devices,
        runtimeStatesFlow = viewModel.runtimeStates,
        selectedRoom = selectedRoom,
        localOnlyMode = localOnlyMode,
        hasCloudToken = hasCloudToken,
        onSelectRoom = viewModel::selectRoom,
        onOpenDevice = onOpenDevice,
        onAddDevice = onAddDevice,
        onToggleChannel = viewModel::toggleChannel,
        onControlShutter = viewModel::controlShutter,
        onTurnAllOff = viewModel::turnAllOff,
        onToggleLocalOnly = viewModel::setLocalOnlyMode,
        onClearCloudToken = viewModel::clearCloudToken,
        onRescanLan = viewModel::rescanAndHealAllLanIps,
        syncSession = syncSession,
        onStartPhoneSync = viewModel::startPhoneSyncServer,
        onStopPhoneSync = viewModel::stopPhoneSyncServer,
        onExportJson = viewModel::exportDevicesJson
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

    val st by collectDeviceStateAsState(viewModel.runtimeStates, deviceId)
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
        onSetShutterPosition = onSetShutterPosition
    )
}

@Composable
private fun AddEditRoute(
    viewModel: MainViewModel,
    deviceId: String?,
    onBack: () -> Unit
) {
    val existing by collectDeviceConfigAsState(viewModel.devices, deviceId)
    val discoveredDevices by viewModel.discoveredDevices.collectAsState()
    val isScanning by viewModel.isScanning.collectAsState()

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

    AddDeviceScreen(
        existingDevice = existing,
        discoveredDevices = discoveredDevices,
        isScanning = isScanning,
        onStartScan = onStartScan,
        onStopScan = viewModel::stopLanScan,
        onImportSmartLifeDevices = onImportSmartLife,
        onImportTuyaCloudDevice = onImportTuyaCloud,
        onSave = onSave,
        onBack = onBack
    )
}
