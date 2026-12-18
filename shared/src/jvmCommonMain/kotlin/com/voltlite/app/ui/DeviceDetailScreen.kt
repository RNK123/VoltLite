package com.voltlite.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.serialization.json.JsonPrimitive

private const val MAX_FOOTER_DPS = 3

@Composable
fun DeviceDetailScreen(
    config: DeviceConfig,
    state: DeviceRuntimeState,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
    onToggleChannel: (Int) -> Unit,
    onToggleAll: (Boolean) -> Unit,
    onSetCountdown: (Int) -> Unit,
    onControlShutter: (String) -> Unit,
    onSetShutterPosition: (Int) -> Unit,
    onRenameChannel: (Int, String) -> Unit = { _, _ -> }
) {
    var showDeleteConfirm by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(VoltColors.Background)
            .statusBarsPadding()
            .navigationBarsPadding()
    ) {
        DetailTopBar(
            name = config.name,
            room = config.room,
            connectionState = state.connectionState,
            latencyMs = state.latencyMs,
            onBack = onBack,
            onRefresh = onRefresh,
            onEdit = onEdit,
            onRequestDelete = { showDeleteConfirm = true }
        )

        Box(
            modifier = Modifier.fillMaxSize(),
            contentAlignment = Alignment.TopCenter
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .widthIn(max = 680.dp)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 20.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                val errMsg = state.errorMessage
                if (state.connectionState == ConnectionState.OFFLINE && !errMsg.isNullOrBlank()) {
                    Surface(shape = VoltShapes.Pill, color = VoltColors.Coral14) {
                        Text(
                            text = errMsg,
                            color = VoltColors.AccentCoral,
                            fontSize = 11.sp,
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                        )
                    }
                }

                when (config.type) {
                    DeviceType.SMART_PLUG -> {
                        val primaryDp = config.primaryDpId()
                        val onToggle = remember(onToggleChannel, primaryDp) { { onToggleChannel(primaryDp) } }
                        SmartPlugDetailContent(state, onToggle, onSetCountdown)
                    }

                    DeviceType.POWER_STRIP, DeviceType.WALL_SWITCH ->
                        MultiChannelDetailContent(
                            config = config,
                            state = state,
                            onToggleChannel = onToggleChannel,
                            onToggleAll = onToggleAll,
                            onRenameChannel = onRenameChannel
                        )

                    DeviceType.ROLLER_SHUTTER ->
                        RollerShutterDetailContent(
                            supportsPosition = config.shutterSupportsPosition,
                            state = state,
                            onControl = onControlShutter,
                            onSetPosition = onSetShutterPosition
                        )
                }

                if (config.ip.isNotBlank() || state.dps.isNotEmpty()) {
                    DeviceInfoFooter(config.ip, config.protocolVersion.code, state.dps)
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }

    if (showDeleteConfirm) {
        DeleteDeviceDialog(
            deviceName = config.name,
            onConfirm = {
                showDeleteConfirm = false
                onDelete()
            },
            onDismiss = { showDeleteConfirm = false }
        )
    }
}

@Composable
private fun DetailTopBar(
    name: String,
    room: String,
    connectionState: ConnectionState,
    latencyMs: Int?,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onEdit: () -> Unit,
    onRequestDelete: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        IconButton(onClick = onBack) {
            Icon(VoltIcons.ArrowBack, contentDescription = "Retour", tint = VoltColors.TextPrimary)
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = name,
                style = MaterialTheme.typography.titleLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = room,
                    style = MaterialTheme.typography.bodyMedium,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false)
                )
                Spacer(Modifier.width(8.dp))
                LatencyPill(connectionState, latencyMs)
            }
        }
        IconButton(onClick = onRefresh) {
            Icon(VoltIcons.Refresh, contentDescription = "Actualiser", tint = VoltColors.TextSecondary)
        }
        IconButton(onClick = onEdit) {
            Icon(VoltIcons.Edit, contentDescription = "Modifier", tint = VoltColors.TextSecondary)
        }
        IconButton(onClick = onRequestDelete) {
            Icon(VoltIcons.Delete, contentDescription = "Supprimer", tint = VoltColors.AccentCoral)
        }
    }
}

@Composable
private fun DeviceInfoFooter(ip: String, protocolCode: String, dps: Map<Int, JsonPrimitive>) {
    val infoLine = remember(ip, protocolCode, dps) {
        buildString {
            if (ip.isNotBlank()) {
                append(ip)
                append(" • v")
                append(protocolCode)
            }
            if (dps.isNotEmpty()) {
                if (isNotEmpty()) append(" • ")
                var count = 0
                for ((k, v) in dps) {
                    if (count >= MAX_FOOTER_DPS) break
                    if (count > 0) append(", ")
                    append("DP")
                    append(k)
                    append('=')
                    append(v.content)
                    count++
                }
            }
        }
    }
    Text(
        text = infoLine,
        fontSize = 11.sp,
        color = VoltColors.TextSecondary70,
        modifier = Modifier.padding(top = 4.dp)
    )
}

@Composable
private fun DeleteDeviceDialog(
    deviceName: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = VoltColors.SurfaceElevated,
        title = { Text("Supprimer l'appareil ?", color = VoltColors.TextPrimary) },
        text = { Text("« $deviceName » sera retiré de VoltLite.", color = VoltColors.TextSecondary) },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text("Supprimer", color = VoltColors.AccentCoral)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Annuler", color = VoltColors.TextSecondary)
            }
        }
    )
}
