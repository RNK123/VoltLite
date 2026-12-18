package com.voltlite.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.platform.LocalVoltPlatform
import com.voltlite.app.protocol.PhoneSyncClientState
import com.voltlite.app.protocol.PhoneSyncPeer
import com.voltlite.app.protocol.PhoneSyncSession
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltBrushes
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlin.math.roundToInt

private const val ALL_ROOMS_KEY = "__all__"

private val GridPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 6.dp, bottom = 28.dp)
private val RoomRowPadding = PaddingValues(horizontal = 20.dp, vertical = 6.dp)
private val NullSyncSessionFlow: StateFlow<PhoneSyncSession?> = MutableStateFlow(null)
private val NullSyncErrorFlow: StateFlow<String?> = MutableStateFlow(null)
private val IdleSyncClientFlow: StateFlow<PhoneSyncClientState> = MutableStateFlow(PhoneSyncClientState.Idle)

@Immutable
private data class HomeHeaderMetrics(
    val activeDevicesCount: Int = 0,
    val totalWattsTenths: Int = 0,
    val avgLatencyMs: Int? = null,
    val hasLan: Boolean = false,
    val hasCloud: Boolean = false,
    val allOffline: Boolean = false
) {
    val totalWatts: Double get() = totalWattsTenths / 10.0
}

private fun computeHeaderMetrics(
    deviceIds: List<String>,
    states: Map<String, DeviceRuntimeState>
): HomeHeaderMetrics {
    if (deviceIds.isEmpty()) return HomeHeaderMetrics()
    var activeCount = 0
    var wattsSum = 0.0
    var latSum = 0
    var latCount = 0
    var hasLan = false
    var hasCloud = false
    var allOffline = true
    for (i in deviceIds.indices) {
        val st = states[deviceIds[i]]
        if (st == null) {
            allOffline = false
            continue
        }
        if (st.isAnyOn) {
            activeCount++
            if (st.power.watts > 0.0) {
                wattsSum += st.power.watts
            }
        }
        when (st.connectionState) {
            ConnectionState.CONNECTED -> {
                hasLan = true
                allOffline = false
                st.latencyMs?.let { latSum += it; latCount++ }
            }
            ConnectionState.CLOUD -> {
                hasCloud = true
                allOffline = false
                st.latencyMs?.let { latSum += it; latCount++ }
            }
            ConnectionState.CONNECTING -> allOffline = false
            ConnectionState.OFFLINE -> Unit
        }
    }
    return HomeHeaderMetrics(
        activeDevicesCount = activeCount,
        totalWattsTenths = (wattsSum * 10.0).toInt(),
        avgLatencyMs = if (latCount > 0) latSum / latCount else null,
        hasLan = hasLan,
        hasCloud = hasCloud,
        allOffline = allOffline
    )
}

private fun formatHeaderSubtitle(
    hasDevices: Boolean,
    localOnlyMode: Boolean,
    metrics: HomeHeaderMetrics
): String {
    if (!hasDevices) return "Aucun appareil • Prêt"
    val ms = metrics.avgLatencyMs
    if (metrics.activeDevicesCount > 0) {
        val latSuffix = ms?.let { " $it ms" } ?: ""
        val net = when {
            metrics.hasLan -> "LAN$latSuffix"
            metrics.hasCloud -> "Cloud$latSuffix"
            else -> "Connexion…"
        }
        val plural = if (metrics.activeDevicesCount > 1) "s" else ""
        return "${metrics.activeDevicesCount} actif$plural • $net"
    }
    val bulletMs = ms?.let { " • $it ms" } ?: ""
    return when {
        localOnlyMode && metrics.hasLan -> "100 % Local$bulletMs"
        localOnlyMode && metrics.allOffline -> "100 % Local • Hors ligne"
        localOnlyMode -> "100 % Local • Connexion…"
        metrics.hasLan -> "LAN$bulletMs"
        metrics.hasCloud -> "Cloud$bulletMs"
        metrics.allOffline -> "Hors ligne"
        else -> "Connexion…"
    }
}

@Composable
fun HomeScreen(
    devices: List<DeviceConfig>,
    runtimeStatesFlow: StateFlow<Map<String, DeviceRuntimeState>>,
    selectedRoom: String?,
    localOnlyMode: Boolean,
    hasCloudToken: Boolean,
    onSelectRoom: (String?) -> Unit,
    onOpenDevice: (String) -> Unit,
    onAddDevice: () -> Unit,
    onToggleChannel: (String, Int) -> Unit,
    onControlShutter: (String, String) -> Unit,
    onTurnAllOff: () -> Unit,
    onToggleLocalOnly: (Boolean) -> Unit,
    onClearCloudToken: () -> Unit,
    onRescanLan: () -> Unit,
    onStartPhoneSync: () -> Unit,
    onStopPhoneSync: () -> Unit,
    onExportJson: () -> String,
    deviceStateFlowProvider: ((String) -> StateFlow<DeviceRuntimeState>)? = null,
    syncSessionFlow: StateFlow<PhoneSyncSession?> = NullSyncSessionFlow,
    syncErrorFlow: StateFlow<String?> = NullSyncErrorFlow,
    phoneSyncClientStateFlow: StateFlow<PhoneSyncClientState> = IdleSyncClientFlow,
    onDiscoverPhonePeers: () -> Unit = {},
    onProbePhonePeer: (String) -> Unit = {},
    onSyncFromPhone: (PhoneSyncPeer) -> Unit = {},
    onImportDevicesJson: (String) -> Unit = {},
    onResetPhoneSyncClient: () -> Unit = {},
    onToggleAllChannels: (String, Boolean) -> Unit = { _, _ -> },
    onRenameChannel: (String, Int, String) -> Unit = { _, _, _ -> },
    updateBannerText: String? = null,
    onOpenUpdate: () -> Unit = {},
    onCheckForUpdates: () -> Unit = {},
    appVersion: String = ""
) {
    var showPrivacyDialog by remember { mutableStateOf(false) }
    var showSyncDialog by remember { mutableStateOf(false) }
    var renamingTarget by remember { mutableStateOf<Pair<String, ChannelConfig>?>(null) }

    val deviceIds = remember(devices) { devices.map { it.id } }
    val rooms = remember(devices) {
        devices.asSequence().map { it.room }.filter { it.isNotBlank() }.distinct().toList()
    }
    val filteredDevices = remember(devices, selectedRoom) {
        if (selectedRoom == null) devices else devices.filter { it.room == selectedRoom }
    }

    val openSyncDialog = remember { { showSyncDialog = true } }
    val closeSyncDialog = remember { { showSyncDialog = false } }
    val openPrivacyDialog = remember { { showPrivacyDialog = true } }
    val closePrivacyDialog = remember { { showPrivacyDialog = false } }
    val requestRenameChannel = remember {
        { deviceId: String, ch: ChannelConfig -> renamingTarget = deviceId to ch }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(VoltColors.Background)
            .statusBarsPadding()
            .navigationBarsPadding()
    ) {
        HomeTopSection(
            deviceIds = deviceIds,
            runtimeStatesFlow = runtimeStatesFlow,
            localOnlyMode = localOnlyMode,
            syncSessionFlow = syncSessionFlow,
            updateBannerText = updateBannerText,
            appVersion = appVersion,
            onTurnAllOff = onTurnAllOff,
            onRescanLan = onRescanLan,
            onOpenSync = openSyncDialog,
            onOpenPrivacy = openPrivacyDialog,
            onOpenUpdate = onOpenUpdate,
            onCheckForUpdates = onCheckForUpdates,
            onAddDevice = onAddDevice
        )

        if (devices.isEmpty()) {
            EmptyDevicesState(
                onAddDevice = onAddDevice,
                onOpenSync = openSyncDialog
            )
        } else {
            if (rooms.size > 1) {
                RoomFilterRow(
                    rooms = rooms,
                    selectedRoom = selectedRoom,
                    onSelectRoom = onSelectRoom
                )
            }

            // Compute column count via onSizeChanged instead of BoxWithConstraints to skip subcomposition.
            val isDesktop = LocalVoltPlatform.current.isDesktop
            val density = LocalDensity.current
            var gridWidthPx by remember { mutableIntStateOf(0) }
            val columns = remember(gridWidthPx, density, isDesktop) {
                if (gridWidthPx <= 0) {
                    if (isDesktop) 3 else 2
                } else {
                    val widthDp = with(density) { gridWidthPx.toDp() }
                    when {
                        widthDp < 680.dp -> 2
                        widthDp <= 1040.dp -> 3
                        else -> 4
                    }
                }
            }
            val wideSpan = minOf(2, columns)

            LazyVerticalGrid(
                columns = GridCells.Fixed(columns),
                contentPadding = GridPadding,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier
                    .fillMaxSize()
                    .onSizeChanged { size ->
                        if (size.width != gridWidthPx) gridWidthPx = size.width
                    }
            ) {
                items(
                    items = filteredDevices,
                    key = { it.id },
                    contentType = { cfg ->
                        if (cfg.type == DeviceType.WALL_SWITCH && cfg.channels.size >= 2) {
                            DeviceType.POWER_STRIP
                        } else {
                            cfg.type
                        }
                    },
                    span = { cfg ->
                        when {
                            cfg.type == DeviceType.POWER_STRIP ||
                                cfg.type == DeviceType.ROLLER_SHUTTER ||
                                (cfg.type == DeviceType.WALL_SWITCH && cfg.channels.size >= 2) ->
                                GridItemSpan(wideSpan)
                            else -> GridItemSpan(1)
                        }
                    }
                ) { device ->
                    DeviceBentoSlot(
                        device = device,
                        runtimeStatesFlow = runtimeStatesFlow,
                        deviceStateFlowProvider = deviceStateFlowProvider,
                        onOpenDevice = onOpenDevice,
                        onToggleChannel = onToggleChannel,
                        onControlShutter = onControlShutter,
                        onToggleAllChannels = onToggleAllChannels,
                        onRequestRenameChannel = requestRenameChannel
                    )
                }
            }
        }
    }

    if (showPrivacyDialog) {
        PrivacyDialog(
            localOnlyMode = localOnlyMode,
            hasCloudToken = hasCloudToken,
            onToggleLocalOnly = onToggleLocalOnly,
            onClearCloudToken = onClearCloudToken,
            onRescanLan = onRescanLan,
            onDismiss = closePrivacyDialog
        )
    }

    if (showSyncDialog) {
        SyncDialogHost(
            hasDevices = devices.isNotEmpty(),
            syncSessionFlow = syncSessionFlow,
            syncErrorFlow = syncErrorFlow,
            phoneSyncClientStateFlow = phoneSyncClientStateFlow,
            onStartPhoneSync = onStartPhoneSync,
            onStopPhoneSync = onStopPhoneSync,
            onExportJson = onExportJson,
            onDiscoverPhones = onDiscoverPhonePeers,
            onProbePhone = onProbePhonePeer,
            onSyncFromPhone = onSyncFromPhone,
            onImportJson = onImportDevicesJson,
            onResetClient = onResetPhoneSyncClient,
            onDismiss = closeSyncDialog
        )
    }

    renamingTarget?.let { (deviceId, channel) ->
        RenameChannelDialog(
            currentName = channel.name,
            channelDpId = channel.dpId,
            onConfirm = { newName ->
                onRenameChannel(deviceId, channel.dpId, newName)
                renamingTarget = null
            },
            onDismiss = { renamingTarget = null }
        )
    }
}

@Composable
private fun SyncDialogHost(
    hasDevices: Boolean,
    syncSessionFlow: StateFlow<PhoneSyncSession?>,
    syncErrorFlow: StateFlow<String?>,
    phoneSyncClientStateFlow: StateFlow<PhoneSyncClientState>,
    onStartPhoneSync: () -> Unit,
    onStopPhoneSync: () -> Unit,
    onExportJson: () -> String,
    onDiscoverPhones: () -> Unit,
    onProbePhone: (String) -> Unit,
    onSyncFromPhone: (PhoneSyncPeer) -> Unit,
    onImportJson: (String) -> Unit,
    onResetClient: () -> Unit,
    onDismiss: () -> Unit
) {
    val syncSession by syncSessionFlow.collectAsState()
    val syncError by syncErrorFlow.collectAsState()
    val clientState by phoneSyncClientStateFlow.collectAsState()
    SyncDialog(
        hasDevices = hasDevices,
        syncSession = syncSession,
        syncError = syncError,
        onStartPhoneSync = onStartPhoneSync,
        onStopPhoneSync = onStopPhoneSync,
        onExportJson = onExportJson,
        clientState = clientState,
        onDiscoverPhones = onDiscoverPhones,
        onProbePhone = onProbePhone,
        onSyncFromPhone = onSyncFromPhone,
        onImportJson = onImportJson,
        onResetClient = onResetClient,
        onDismiss = onDismiss
    )
}

@Composable
private fun HomeTopSection(
    deviceIds: List<String>,
    runtimeStatesFlow: StateFlow<Map<String, DeviceRuntimeState>>,
    localOnlyMode: Boolean,
    syncSessionFlow: StateFlow<PhoneSyncSession?>,
    updateBannerText: String?,
    appVersion: String,
    onTurnAllOff: () -> Unit,
    onRescanLan: () -> Unit,
    onOpenSync: () -> Unit,
    onOpenPrivacy: () -> Unit,
    onOpenUpdate: () -> Unit,
    onCheckForUpdates: () -> Unit,
    onAddDevice: () -> Unit
) {
    val haptic = LocalHapticFeedback.current
    var menuExpanded by remember { mutableStateOf(false) }
    val isSyncActiveFlow = remember(syncSessionFlow) {
        syncSessionFlow.map { it != null }.distinctUntilChanged()
    }
    val isSyncActive by isSyncActiveFlow.collectAsState(initial = syncSessionFlow.value != null)

    val initialMetrics = remember(runtimeStatesFlow, deviceIds) {
        computeHeaderMetrics(deviceIds, runtimeStatesFlow.value)
    }
    val metricsFlow = remember(runtimeStatesFlow, deviceIds) {
        runtimeStatesFlow
            .map { states -> computeHeaderMetrics(deviceIds, states) }
            .distinctUntilChanged()
    }
    val metrics by metricsFlow.collectAsState(initial = initialMetrics)

    val headerSubtitle = formatHeaderSubtitle(deviceIds.isNotEmpty(), localOnlyMode, metrics)
    val subtitleColor = when {
        metrics.hasLan -> VoltColors.AccentEmerald
        metrics.hasCloud -> VoltColors.AccentCyan
        else -> VoltColors.TextSecondary
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(VoltShapes.Card12)
                    .background(VoltBrushes.LogoGradient),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = VoltIcons.Bolt,
                    contentDescription = null,
                    tint = VoltColors.AccentAmber,
                    modifier = Modifier.size(24.dp)
                )
            }
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = "VoltLite",
                    style = MaterialTheme.typography.headlineMedium,
                    fontSize = 21.sp
                )
                Text(
                    text = headerSubtitle,
                    style = MaterialTheme.typography.labelMedium,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    color = subtitleColor
                )
            }
            Spacer(Modifier.width(8.dp))

            if (!updateBannerText.isNullOrBlank()) {
                Surface(
                    onClick = onOpenUpdate,
                    shape = VoltShapes.Pill,
                    color = VoltColors.Cyan14,
                    border = VoltBorders.Cyan40
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(
                            imageVector = VoltIcons.SystemUpdate,
                            contentDescription = "Mise à jour disponible",
                            tint = VoltColors.AccentCyan,
                            modifier = Modifier.size(15.dp)
                        )
                        Spacer(Modifier.width(5.dp))
                        Text(
                            text = updateBannerText,
                            style = MaterialTheme.typography.labelMedium,
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = VoltColors.AccentCyan,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
                Spacer(Modifier.width(8.dp))
            }

            HeaderCircleButton(
                icon = VoltIcons.Add,
                contentDescription = "Ajouter un appareil",
                containerColor = VoltColors.AccentAmber,
                iconTint = VoltColors.Background,
                border = null,
                onClick = onAddDevice
            )
            Spacer(Modifier.width(8.dp))

            Box {
                HeaderCircleButton(
                    icon = VoltIcons.MoreVert,
                    contentDescription = "Outils et options",
                    containerColor = VoltColors.SurfaceElevated,
                    iconTint = VoltColors.TextPrimary,
                    border = if (isSyncActive) VoltBorders.Amber else VoltBorders.Default,
                    badgeColor = when {
                        isSyncActive -> VoltColors.AccentAmber
                        localOnlyMode -> VoltColors.AccentEmerald
                        else -> null
                    },
                    onClick = { menuExpanded = true }
                )

                DropdownMenu(
                    expanded = menuExpanded,
                    onDismissRequest = { menuExpanded = false },
                    containerColor = VoltColors.SurfaceElevated
                ) {
                    DropdownMenuItem(
                        leadingIcon = {
                            Icon(VoltIcons.Radar, contentDescription = null, tint = VoltColors.AccentCyan, modifier = Modifier.size(19.dp))
                        },
                        text = { Text("Rescan LAN", color = VoltColors.TextPrimary, fontSize = 14.sp) },
                        onClick = {
                            menuExpanded = false
                            onRescanLan()
                        }
                    )
                    DropdownMenuItem(
                        leadingIcon = {
                            Icon(
                                VoltIcons.Security,
                                contentDescription = null,
                                tint = if (localOnlyMode) VoltColors.AccentEmerald else VoltColors.TextSecondary,
                                modifier = Modifier.size(19.dp)
                            )
                        },
                        text = {
                            Text(
                                text = if (localOnlyMode) "Mode 100 % Local (Actif)" else "Mode Local / Cloud",
                                color = VoltColors.TextPrimary,
                                fontSize = 14.sp
                            )
                        },
                        onClick = {
                            menuExpanded = false
                            onOpenPrivacy()
                        }
                    )
                    DropdownMenuItem(
                        leadingIcon = {
                            Icon(
                                VoltIcons.Sync,
                                contentDescription = null,
                                tint = if (isSyncActive) VoltColors.AccentAmber else VoltColors.TextSecondary,
                                modifier = Modifier.size(19.dp)
                            )
                        },
                        text = { Text("Synchro Téléphone", color = VoltColors.TextPrimary, fontSize = 14.sp) },
                        onClick = {
                            menuExpanded = false
                            onOpenSync()
                        }
                    )
                    DropdownMenuItem(
                        leadingIcon = {
                            Icon(VoltIcons.SystemUpdate, contentDescription = null, tint = VoltColors.AccentCyan, modifier = Modifier.size(19.dp))
                        },
                        text = { Text("Vérifier les mises à jour", color = VoltColors.TextPrimary, fontSize = 14.sp) },
                        onClick = {
                            menuExpanded = false
                            onCheckForUpdates()
                        }
                    )
                    if (appVersion.isNotBlank()) {
                        HorizontalDivider(color = VoltColors.Border)
                        DropdownMenuItem(
                            enabled = false,
                            text = {
                                Text(
                                    text = "Version $appVersion",
                                    color = VoltColors.TextSecondary70,
                                    fontSize = 12.sp
                                )
                            },
                            onClick = {}
                        )
                    }
                }
            }
        }

        if (deviceIds.isNotEmpty()) {
            HomeDashboardBar(
                activeDevicesCount = metrics.activeDevicesCount,
                totalDevicesCount = deviceIds.size,
                totalWatts = metrics.totalWatts,
                onTurnAllOff = remember(haptic, onTurnAllOff) {
                    {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        onTurnAllOff()
                    }
                }
            )
        }
    }
}

@Composable
private fun HomeDashboardBar(
    activeDevicesCount: Int,
    totalDevicesCount: Int,
    totalWatts: Double,
    onTurnAllOff: () -> Unit
) {
    Surface(
        shape = VoltShapes.Card16,
        color = VoltColors.Surface,
        border = if (activeDevicesCount > 0) VoltBorders.Amber35 else VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(if (activeDevicesCount > 0) VoltColors.AccentEmerald else VoltColors.TextSecondary40)
            )
            Spacer(Modifier.width(8.dp))
            Text(
                text = if (activeDevicesCount > 0) {
                    val plural = if (activeDevicesCount > 1) "s" else ""
                    "$activeDevicesCount/$totalDevicesCount actif$plural"
                } else {
                    "Tout est éteint"
                },
                style = MaterialTheme.typography.labelLarge,
                fontSize = 12.5.sp,
                color = if (activeDevicesCount > 0) VoltColors.TextPrimary else VoltColors.TextSecondary
            )

            if (totalWatts >= 0.5) {
                Spacer(Modifier.width(10.dp))
                Surface(
                    shape = VoltShapes.Pill,
                    color = VoltColors.Amber14,
                    border = VoltBorders.Amber28
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(
                            imageVector = VoltIcons.Bolt,
                            contentDescription = null,
                            tint = VoltColors.AccentAmber,
                            modifier = Modifier.size(13.dp)
                        )
                        Spacer(Modifier.width(3.dp))
                        Text(
                            text = "${totalWatts.roundToInt()} W",
                            style = MaterialTheme.typography.labelMedium,
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.Bold,
                            color = VoltColors.AccentAmber
                        )
                    }
                }
            }

            Spacer(Modifier.weight(1f))

            if (activeDevicesCount > 0) {
                Surface(
                    onClick = onTurnAllOff,
                    shape = VoltShapes.Pill,
                    color = VoltColors.Coral14,
                    border = VoltBorders.Coral28
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(
                            imageVector = VoltIcons.PowerSettingsNew,
                            contentDescription = null,
                            tint = VoltColors.AccentCoral,
                            modifier = Modifier.size(14.dp)
                        )
                        Spacer(Modifier.width(5.dp))
                        Text(
                            text = "Tout éteindre",
                            fontSize = 11.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = VoltColors.TextPrimary
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun RoomFilterRow(
    rooms: List<String>,
    selectedRoom: String?,
    onSelectRoom: (String?) -> Unit
) {
    LazyRow(
        contentPadding = RoomRowPadding,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        item(key = ALL_ROOMS_KEY) {
            val selectAll = remember(onSelectRoom) { { onSelectRoom(null) } }
            RoomChip(label = "Tous", selected = selectedRoom == null, onClick = selectAll)
        }
        items(items = rooms, key = { it }) { room ->
            val isSelected = selectedRoom == room
            val onChipClick = remember(onSelectRoom, room, isSelected) {
                { onSelectRoom(if (isSelected) null else room) }
            }
            RoomChip(label = room, selected = isSelected, onClick = onChipClick)
        }
    }
}

@Composable
private fun RoomChip(label: String, selected: Boolean, onClick: () -> Unit) {
    FilterChip(
        selected = selected,
        onClick = onClick,
        label = {
            Text(
                text = label,
                fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium
            )
        },
        shape = VoltShapes.Pill,
        colors = FilterChipDefaults.filterChipColors(
            containerColor = VoltColors.Surface,
            labelColor = VoltColors.TextSecondary,
            selectedContainerColor = VoltColors.Amber18,
            selectedLabelColor = VoltColors.AccentAmber
        ),
        border = FilterChipDefaults.filterChipBorder(
            enabled = true,
            selected = selected,
            borderColor = VoltColors.Border,
            selectedBorderColor = VoltColors.Amber50
        )
    )
}

@Composable
private fun EmptyDevicesState(
    onAddDevice: () -> Unit,
    onOpenSync: () -> Unit
) {
    val isDesktop = LocalVoltPlatform.current.isDesktop
    Box(
        modifier = Modifier
            .fillMaxSize()
            .padding(24.dp),
        contentAlignment = Alignment.Center
    ) {
        Surface(
            shape = VoltShapes.Card24,
            color = VoltColors.Surface,
            border = VoltBorders.Default,
            modifier = Modifier
                .fillMaxWidth()
                .widthIn(max = 440.dp)
        ) {
            Column(
                modifier = Modifier.padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Box(
                    modifier = Modifier
                        .size(56.dp)
                        .clip(CircleShape)
                        .background(VoltColors.Amber16),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = VoltIcons.Bolt,
                        contentDescription = null,
                        tint = VoltColors.AccentAmber,
                        modifier = Modifier.size(30.dp)
                    )
                }
                Spacer(Modifier.height(16.dp))
                Text(
                    text = "Aucun appareil configuré",
                    style = MaterialTheme.typography.titleLarge
                )
                Spacer(Modifier.height(8.dp))
                Text(
                    text = "Appairez un nouvel appareil ou importez vos équipements Tuya / Smart Life pour un contrôle local instantané.",
                    style = MaterialTheme.typography.bodyMedium,
                    fontSize = 13.sp,
                    textAlign = TextAlign.Center
                )
                Spacer(Modifier.height(20.dp))
                Surface(
                    onClick = onAddDevice,
                    shape = VoltShapes.Card14,
                    color = VoltColors.AccentAmber,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Box(
                        modifier = Modifier.padding(vertical = 14.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(
                            text = "Ajouter / Appairer un appareil",
                            fontWeight = FontWeight.Bold,
                            color = VoltColors.Background
                        )
                    }
                }
                if (isDesktop) {
                    Spacer(Modifier.height(10.dp))
                    Surface(
                        onClick = onOpenSync,
                        shape = VoltShapes.Card14,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Amber50,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(vertical = 12.dp, horizontal = 14.dp),
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                imageVector = VoltIcons.Sync,
                                contentDescription = null,
                                tint = VoltColors.AccentAmber,
                                modifier = Modifier.size(18.dp)
                            )
                            Spacer(Modifier.width(8.dp))
                            Text(
                                text = "Synchroniser depuis le téléphone",
                                fontWeight = FontWeight.SemiBold,
                                color = VoltColors.AccentAmber,
                                fontSize = 13.5.sp
                            )
                        }
                    }
                }
            }
        }
    }
}
