package com.voltlite.app

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.ui.AddDeviceScreen
import com.voltlite.app.ui.DeviceDetailScreen
import com.voltlite.app.ui.HomeScreen
import com.voltlite.app.ui.collectDeviceConfigAsState
import com.voltlite.app.ui.collectDeviceStateAsState
import com.voltlite.app.ui.theme.VoltLiteTheme
import com.voltlite.app.util.DiagnosticLog
import com.voltlite.app.viewmodel.MainViewModel

private const val NAV_FADE_IN_MS = 100
private const val NAV_FADE_OUT_MS = 75

private sealed interface Screen {
    data object Home : Screen
    data class Detail(val deviceId: String) : Screen
    data class AddEdit(val deviceId: String? = null) : Screen
}

private val ScreenTransition = fadeIn(tween(NAV_FADE_IN_MS)) togetherWith fadeOut(tween(NAV_FADE_OUT_MS))

class MainActivity : ComponentActivity() {

    private val viewModel: MainViewModel by viewModels()

    override fun onStart() {
        super.onStart()
        viewModel.setForeground(true)
    }

    override fun onResume() {
        super.onResume()
        viewModel.onAppResumed()
    }

    override fun onPause() {
        viewModel.onAppPaused()
        super.onPause()
    }

    override fun onStop() {
        viewModel.setForeground(false)
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        DiagnosticLog.install(applicationContext)
        val darkBar = SystemBarStyle.dark(Color.TRANSPARENT)
        enableEdgeToEdge(statusBarStyle = darkBar, navigationBarStyle = darkBar)
        setContent {
            VoltLiteTheme {
                VoltLiteApp(viewModel = viewModel)
            }
        }
    }
}

@Composable
private fun VoltLiteApp(viewModel: MainViewModel) {
    var currentScreen by remember { mutableStateOf<Screen>(Screen.Home) }

    val goHome = remember { { currentScreen = Screen.Home } }
    val openDevice = remember(viewModel) {
        { id: String ->
            viewModel.preWarmDevice(id)
            currentScreen = Screen.Detail(id)
        }
    }
    val openAdd = remember { { currentScreen = Screen.AddEdit(null) } }
    val openEdit = remember { { id: String -> currentScreen = Screen.AddEdit(id) } }

    BackHandler(enabled = currentScreen !is Screen.Home, onBack = goHome)

    AnimatedContent(
        targetState = currentScreen,
        transitionSpec = { ScreenTransition },
        label = "screenNav"
    ) { screen ->
        when (screen) {
            is Screen.Home -> HomeRoute(viewModel, openDevice, openAdd)
            is Screen.Detail -> DetailRoute(viewModel, screen.deviceId, goHome, openEdit)
            is Screen.AddEdit -> AddEditRoute(viewModel, screen.deviceId, goHome)
        }
    }
}

@Composable
private fun HomeRoute(
    viewModel: MainViewModel,
    onOpenDevice: (String) -> Unit,
    onAddDevice: () -> Unit
) {
    val devices by viewModel.devices.collectAsStateWithLifecycle()
    val selectedRoom by viewModel.selectedRoom.collectAsStateWithLifecycle()
    val localOnlyMode by viewModel.localOnlyMode.collectAsStateWithLifecycle()
    val hasCloudToken by viewModel.hasCloudToken.collectAsStateWithLifecycle()
    val syncSession by viewModel.syncSession.collectAsStateWithLifecycle()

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
    val context = LocalContext.current
    val cfg by collectDeviceConfigAsState(viewModel.devices, deviceId)

    LaunchedEffect(deviceId) { viewModel.preWarmDevice(deviceId) }

    val currentCfg = cfg
    if (currentCfg == null) {
        LaunchedEffect(deviceId) { onBack() }
        return
    }

    val st by collectDeviceStateAsState(viewModel.runtimeStates, deviceId)
    val onRefresh = remember(viewModel, context, deviceId) { { viewModel.refreshDevice(context, deviceId) } }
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
    val context = LocalContext.current
    val existing by collectDeviceConfigAsState(viewModel.devices, deviceId)
    val discoveredDevices by viewModel.discoveredDevices.collectAsStateWithLifecycle()
    val isScanning by viewModel.isScanning.collectAsStateWithLifecycle()

    val onStartScan = remember(viewModel, context) { { viewModel.startLanScan(context) } }
    val onImportSmartLife: suspend (SmartLifeTokenInfo, List<SmartLifeImportedDevice>) -> Unit =
        remember(viewModel, context, onBack) {
            { tokenInfo, imported ->
                viewModel.importDevicesFromSmartLife(context, tokenInfo, imported)
                onBack()
            }
        }
    val onImportTuyaCloud = remember(viewModel, context, onBack) {
        { info: ImportedTuyaDeviceInfo ->
            viewModel.importDeviceFromTuyaCloud(context, info)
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
