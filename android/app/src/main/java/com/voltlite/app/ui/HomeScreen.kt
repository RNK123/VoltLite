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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.protocol.PhoneSyncSession
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltBrushes
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

private const val GRID_COLUMNS = 2
private const val ALL_ROOMS_KEY = "__all__"

private val GridPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 6.dp, bottom = 28.dp)
private val RoomRowPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp)

@Immutable
private data class HomeHeaderMetrics(
    val activeDevicesCount: Int = 0,
    val avgLatencyMs: Int? = null,
    val hasLan: Boolean = false,
    val hasCloud: Boolean = false,
    val allOffline: Boolean = false
)

private fun computeHeaderMetrics(
    deviceIds: List<String>,
    states: Map<String, DeviceRuntimeState>
): HomeHeaderMetrics {
    if (deviceIds.isEmpty()) return HomeHeaderMetrics()
    var activeCount = 0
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
        if (st.isAnyOn) activeCount++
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
    syncSession: PhoneSyncSession?,
    onStartPhoneSync: () -> Unit,
    onStopPhoneSync: () -> Unit,
    onExportJson: () -> String
) {
    var showPrivacyDialog by remember { mutableStateOf(false) }
    var showSyncDialog by remember { mutableStateOf(false) }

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

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(VoltColors.Background)
            .statusBarsPadding()
            .navigationBarsPadding()
    ) {
        HomeHeader(
            deviceIds = deviceIds,
            runtimeStatesFlow = runtimeStatesFlow,
            localOnlyMode = localOnlyMode,
            isSyncActive = syncSession != null,
            onTurnAllOff = onTurnAllOff,
            onOpenSync = openSyncDialog,
            onOpenPrivacy = openPrivacyDialog,
            onAddDevice = onAddDevice
        )

        if (devices.isEmpty()) {
            EmptyDevicesState(onAddDevice = onAddDevice)
        } else {
            if (rooms.size > 1) {
                RoomFilterRow(
                    rooms = rooms,
                    selectedRoom = selectedRoom,
                    onSelectRoom = onSelectRoom
                )
            }

            LazyVerticalGrid(
                columns = GridCells.Fixed(GRID_COLUMNS),
                contentPadding = GridPadding,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.fillMaxSize()
            ) {
                items(
                    items = filteredDevices,
                    key = { it.id },
                    contentType = { it.type },
                    span = { cfg ->
                        when (cfg.type) {
                            DeviceType.POWER_STRIP, DeviceType.ROLLER_SHUTTER -> GridItemSpan(GRID_COLUMNS)
                            else -> GridItemSpan(1)
                        }
                    }
                ) { device ->
                    DeviceBentoSlot(
                        device = device,
                        runtimeStatesFlow = runtimeStatesFlow,
                        onOpenDevice = onOpenDevice,
                        onToggleChannel = onToggleChannel,
                        onControlShutter = onControlShutter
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
        SyncDialog(
            hasDevices = devices.isNotEmpty(),
            syncSession = syncSession,
            onStartPhoneSync = onStartPhoneSync,
            onStopPhoneSync = onStopPhoneSync,
            onExportJson = onExportJson,
            onDismiss = closeSyncDialog
        )
    }
}

@Composable
private fun HomeHeader(
    deviceIds: List<String>,
    runtimeStatesFlow: StateFlow<Map<String, DeviceRuntimeState>>,
    localOnlyMode: Boolean,
    isSyncActive: Boolean,
    onTurnAllOff: () -> Unit,
    onOpenSync: () -> Unit,
    onOpenPrivacy: () -> Unit,
    onAddDevice: () -> Unit
) {
    val haptic = LocalHapticFeedback.current
    val initialMetrics = remember(runtimeStatesFlow, deviceIds) {
        computeHeaderMetrics(deviceIds, runtimeStatesFlow.value)
    }
    val metricsFlow = remember(runtimeStatesFlow, deviceIds) {
        runtimeStatesFlow
            .map { states -> computeHeaderMetrics(deviceIds, states) }
            .distinctUntilChanged()
    }
    val metrics by metricsFlow.collectAsStateWithLifecycle(initialValue = initialMetrics)

    val headerSubtitle = formatHeaderSubtitle(deviceIds.isNotEmpty(), localOnlyMode, metrics)
    val subtitleColor = when {
        metrics.hasLan -> VoltColors.AccentEmerald
        metrics.hasCloud -> VoltColors.AccentCyan
        else -> VoltColors.TextSecondary
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(
            modifier = Modifier
                .size(42.dp)
                .clip(VoltShapes.Card14)
                .background(VoltBrushes.LogoGradient),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = VoltIcons.Bolt,
                contentDescription = null,
                tint = VoltColors.AccentAmber,
                modifier = Modifier.size(26.dp)
            )
        }
        Spacer(Modifier.width(12.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = "VoltLite",
                style = MaterialTheme.typography.headlineMedium,
                fontSize = 22.sp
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

        if (metrics.activeDevicesCount > 0) {
            val handleTurnAllOff = remember(haptic, onTurnAllOff) {
                {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onTurnAllOff()
                }
            }
            Surface(
                onClick = handleTurnAllOff,
                shape = VoltShapes.Pill,
                color = VoltColors.SurfaceElevated,
                border = VoltBorders.Default
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(
                        imageVector = VoltIcons.PowerSettingsNew,
                        contentDescription = null,
                        tint = VoltColors.AccentCoral,
                        modifier = Modifier.size(16.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = "Tout couper",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = VoltColors.TextPrimary
                    )
                }
            }
            Spacer(Modifier.width(8.dp))
        }

        HeaderCircleButton(
            icon = VoltIcons.Sync,
            contentDescription = "Synchroniser avec VoltLite PC",
            containerColor = if (isSyncActive) VoltColors.Amber20 else VoltColors.SurfaceElevated,
            iconTint = if (isSyncActive) VoltColors.AccentAmber else VoltColors.TextPrimary,
            border = if (isSyncActive) VoltBorders.Amber else VoltBorders.Default,
            onClick = onOpenSync
        )
        Spacer(Modifier.width(8.dp))
        HeaderCircleButton(
            icon = VoltIcons.Security,
            contentDescription = "Confidentialité & Mode Local",
            containerColor = VoltColors.SurfaceElevated,
            iconTint = if (localOnlyMode) VoltColors.AccentEmerald else VoltColors.TextSecondary,
            border = if (localOnlyMode) VoltBorders.Emerald50 else VoltBorders.Default,
            onClick = onOpenPrivacy
        )
        Spacer(Modifier.width(8.dp))
        HeaderCircleButton(
            icon = VoltIcons.Add,
            contentDescription = "Ajouter un appareil",
            containerColor = VoltColors.AccentAmber,
            iconTint = VoltColors.Background,
            border = null,
            onClick = onAddDevice
        )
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
private fun EmptyDevicesState(onAddDevice: () -> Unit) {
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
            modifier = Modifier.fillMaxWidth()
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
                    text = "Importez directement vos appareils depuis Tuya Smart ou Smart Life pour un contrôle local sans latence.",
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
                            text = "Importer depuis Tuya / Smart Life",
                            fontWeight = FontWeight.Bold,
                            color = VoltColors.Background
                        )
                    }
                }
            }
        }
    }
}
