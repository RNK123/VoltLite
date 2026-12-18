package com.voltlite.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.ShutterDirection
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltBrushes
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.coroutines.flow.StateFlow
import java.util.Locale

private val ShutterProgressSpec = spring<Float>(stiffness = Spring.StiffnessMediumLow)

@Composable
internal fun DeviceBentoSlot(
    device: DeviceConfig,
    runtimeStatesFlow: StateFlow<Map<String, DeviceRuntimeState>>,
    onOpenDevice: (String) -> Unit,
    onToggleChannel: (String, Int) -> Unit,
    onControlShutter: (String, String) -> Unit
) {
    val haptic = LocalHapticFeedback.current
    val state by collectDeviceStateAsState(runtimeStatesFlow, device.id)
    val openClick = remember(onOpenDevice, device.id) { { onOpenDevice(device.id) } }

    when (device.type) {
        DeviceType.POWER_STRIP -> {
            val toggleCh = remember(onToggleChannel, haptic, device.id) {
                { dpId: Int ->
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onToggleChannel(device.id, dpId)
                }
            }
            PowerStripBentoCard(device, state, openClick, toggleCh)
        }

        DeviceType.ROLLER_SHUTTER -> {
            val onAction = remember(onControlShutter, device.id) {
                { action: String -> onControlShutter(device.id, action) }
            }
            RollerShutterBentoCard(device, state, openClick, onAction)
        }

        else -> {
            val firstDp = device.primaryDpId()
            val quickToggle = remember(onToggleChannel, haptic, device.id, firstDp) {
                {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onToggleChannel(device.id, firstDp)
                }
            }
            CompactDeviceBentoCard(device, state, openClick, quickToggle)
        }
    }
}

@Composable
private fun CompactDeviceBentoCard(
    config: DeviceConfig,
    state: DeviceRuntimeState,
    onClick: () -> Unit,
    onQuickToggle: () -> Unit
) {
    val isOn = state.isAnyOn
    val bgColor by animateColorAsState(
        targetValue = if (isOn) VoltColors.SurfaceElevated else VoltColors.Surface,
        animationSpec = FastColorSpec,
        label = "cardBg"
    )
    val borderColor by animateColorAsState(
        targetValue = if (isOn) VoltColors.BorderActive else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "cardBorder"
    )

    Surface(
        onClick = onClick,
        shape = VoltShapes.Card22,
        color = bgColor,
        border = BorderStroke(1.dp, borderColor),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(if (isOn) VoltColors.Amber20 else VoltColors.Bg70),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = config.type.icon(),
                        contentDescription = null,
                        tint = if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary,
                        modifier = Modifier.size(22.dp)
                    )
                }

                Surface(
                    onClick = onQuickToggle,
                    shape = CircleShape,
                    color = if (isOn) VoltColors.AccentAmber else VoltColors.Background,
                    border = if (isOn) null else VoltBorders.Default
                ) {
                    Icon(
                        imageVector = VoltIcons.PowerSettingsNew,
                        contentDescription = "Basculer",
                        tint = if (isOn) VoltColors.Background else VoltColors.TextSecondary,
                        modifier = Modifier
                            .padding(8.dp)
                            .size(18.dp)
                    )
                }
            }

            Spacer(Modifier.height(16.dp))
            Text(
                text = config.name,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = config.room,
                style = MaterialTheme.typography.bodyMedium,
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(10.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                val metricText = when (config.type) {
                    DeviceType.SMART_PLUG -> if (isOn) String.format(Locale.US, "%.0f W", state.power.watts) else "Veille"
                    DeviceType.WALL_SWITCH -> "${state.activeCount}/${state.totalChannels} actifs"
                    else -> if (isOn) "Allumé" else "Éteint"
                }
                Text(
                    text = metricText,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                Spacer(Modifier.width(6.dp))
                LatencyPill(state.connectionState, state.latencyMs)
            }
        }
    }
}

@Composable
private fun PowerStripBentoCard(
    config: DeviceConfig,
    state: DeviceRuntimeState,
    onClick: () -> Unit,
    onToggleChannel: (Int) -> Unit
) {
    val isOn = state.isAnyOn
    Surface(
        onClick = onClick,
        shape = VoltShapes.Card22,
        color = if (isOn) VoltColors.SurfaceElevated else VoltColors.Surface,
        border = if (isOn) VoltBorders.Active else VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = config.name,
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "${config.room} • ${state.activeCount}/${config.channels.size} prises actives",
                        style = MaterialTheme.typography.bodyMedium,
                        fontSize = 12.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Spacer(Modifier.width(8.dp))
                LatencyPill(state.connectionState, state.latencyMs)
            }

            Spacer(Modifier.height(12.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                config.channels.forEach { ch ->
                    ChannelTile(
                        channel = ch,
                        isOn = state.channelStates[ch.dpId] == true,
                        onToggle = onToggleChannel,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }
    }
}

@Composable
private fun ChannelTile(
    channel: ChannelConfig,
    isOn: Boolean,
    onToggle: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val onClick = remember(onToggle, channel.dpId) { { onToggle(channel.dpId) } }
    Surface(
        onClick = onClick,
        shape = VoltShapes.Card14,
        color = if (isOn) VoltColors.Amber18 else VoltColors.Background,
        border = if (isOn) VoltBorders.Amber65 else VoltBorders.Default,
        modifier = modifier
    ) {
        Column(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary40)
            )
            Spacer(Modifier.height(6.dp))
            Text(
                text = channel.name,
                fontSize = 11.sp,
                fontWeight = if (isOn) FontWeight.SemiBold else FontWeight.Normal,
                color = if (isOn) VoltColors.TextPrimary else VoltColors.TextSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun RollerShutterBentoCard(
    config: DeviceConfig,
    state: DeviceRuntimeState,
    onClick: () -> Unit,
    onAction: (String) -> Unit
) {
    val isMoving = state.shutterMoving != ShutterDirection.IDLE
    val cardBorderColor by animateColorAsState(
        targetValue = if (isMoving) VoltColors.Cyan45 else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "shutterCardBorder"
    )

    Surface(
        onClick = onClick,
        shape = VoltShapes.Card22,
        color = VoltColors.SurfaceElevated,
        border = BorderStroke(1.dp, cardBorderColor),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(42.dp)
                        .clip(VoltShapes.Card14)
                        .background(if (isMoving) VoltColors.Cyan22 else VoltColors.Cyan14),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = VoltIcons.Blinds,
                        contentDescription = null,
                        tint = VoltColors.AccentCyan,
                        modifier = Modifier.size(22.dp)
                    )
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = config.name,
                        style = MaterialTheme.typography.titleMedium,
                        fontSize = 15.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    ShutterCardSubtitle(
                        room = config.room,
                        supportsPosition = config.shutterSupportsPosition,
                        position = state.shutterPosition,
                        moving = state.shutterMoving
                    )
                }
                Spacer(Modifier.width(6.dp))
                LatencyPill(state.connectionState, state.latencyMs)
            }

            if (config.shutterSupportsPosition) {
                ShutterProgressBar(positionPercent = state.shutterPosition)
            }

            Spacer(Modifier.height(14.dp))
            ShutterDockRow(moving = state.shutterMoving, onAction = onAction, compact = true)
        }
    }
}

@Composable
private fun ShutterCardSubtitle(
    room: String,
    supportsPosition: Boolean,
    position: Int,
    moving: ShutterDirection
) {
    if (supportsPosition) {
        Text(
            text = "$room • Ouvert à $position%",
            style = MaterialTheme.typography.bodyMedium,
            fontSize = 12.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        return
    }
    val subtitle = remember(room, moving) {
        val active = moving != ShutterDirection.IDLE
        buildAnnotatedString {
            append(room)
            append(" • ")
            withStyle(
                SpanStyle(
                    color = if (active) VoltColors.AccentCyan else VoltColors.TextSecondary,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal
                )
            ) {
                append(shutterDirectionLabel(moving))
            }
        }
    }
    Text(
        text = subtitle,
        style = MaterialTheme.typography.bodyMedium,
        fontSize = 12.sp,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis
    )
}

@Composable
private fun ShutterProgressBar(positionPercent: Int) {
    val animatedPosState = animateFloatAsState(
        targetValue = positionPercent / 100f,
        animationSpec = ShutterProgressSpec,
        label = "shutterProgress"
    )
    Spacer(Modifier.height(12.dp))
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(6.dp)
            .clip(VoltShapes.Pill)
            .background(VoltColors.Background)
            .drawBehind {
                val frac = animatedPosState.value.coerceIn(0f, 1f)
                if (frac > 0f) {
                    drawRect(
                        brush = VoltBrushes.ShutterProgress,
                        size = size.copy(width = size.width * frac)
                    )
                }
            }
    )
}
