package com.voltlite.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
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
import kotlin.math.roundToInt

private val ShutterProgressSpec = spring<Float>(stiffness = Spring.StiffnessMediumLow)

/**
 * Draws animated background & 1dp rounded border strictly in the Draw phase so state color
 * transitions run at 60/120 fps with zero card recompositions and zero BorderStroke allocations.
 */
@Composable
private fun AnimatedBentoSurface(
    onClick: () -> Unit,
    shape: Shape,
    cornerRadiusDp: Dp,
    bgColorState: State<Color>,
    borderColorState: State<Color>,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit
) {
    Surface(
        onClick = onClick,
        shape = shape,
        color = Color.Transparent,
        modifier = modifier
            .clip(shape)
            .drawBehind { drawRect(bgColorState.value) }
            .drawWithContent {
                drawContent()
                val strokePx = 1.dp.toPx()
                val half = strokePx * 0.5f
                val radiusPx = cornerRadiusDp.toPx()
                drawRoundRect(
                    color = borderColorState.value,
                    topLeft = Offset(half, half),
                    size = Size(size.width - strokePx, size.height - strokePx),
                    cornerRadius = CornerRadius(radiusPx, radiusPx),
                    style = Stroke(width = strokePx)
                )
            },
        content = content
    )
}

@Composable
internal fun DeviceBentoSlot(
    device: DeviceConfig,
    runtimeStatesFlow: StateFlow<Map<String, DeviceRuntimeState>>,
    deviceStateFlowProvider: ((String) -> StateFlow<DeviceRuntimeState>)? = null,
    onOpenDevice: (String) -> Unit,
    onToggleChannel: (String, Int) -> Unit,
    onControlShutter: (String, String) -> Unit,
    onToggleAllChannels: (String, Boolean) -> Unit = { _, _ -> },
    onRequestRenameChannel: (String, ChannelConfig) -> Unit = { _, _ -> }
) {
    val haptic = LocalHapticFeedback.current
    val state by if (deviceStateFlowProvider != null) {
        remember(deviceStateFlowProvider, device.id) {
            deviceStateFlowProvider(device.id)
        }.collectAsState()
    } else {
        collectDeviceStateAsState(runtimeStatesFlow, device.id)
    }
    val openClick = remember(onOpenDevice, device.id) { { onOpenDevice(device.id) } }

    when {
        device.type == DeviceType.POWER_STRIP ||
            (device.type == DeviceType.WALL_SWITCH && device.channels.size >= 2) -> {
            val toggleCh = remember(onToggleChannel, haptic, device.id) {
                { dpId: Int ->
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onToggleChannel(device.id, dpId)
                }
            }
            val toggleAll = remember(onToggleAllChannels, haptic, device.id) {
                { turnOn: Boolean ->
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onToggleAllChannels(device.id, turnOn)
                }
            }
            val renameCh = remember(onRequestRenameChannel, haptic, device.id) {
                { ch: ChannelConfig ->
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    onRequestRenameChannel(device.id, ch)
                }
            }
            PowerStripBentoCard(
                config = device,
                state = state,
                onClick = openClick,
                onToggleChannel = toggleCh,
                onToggleAll = toggleAll,
                onRenameChannel = renameCh
            )
        }

        device.type == DeviceType.ROLLER_SHUTTER -> {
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
    val bgColorState = animateColorAsState(
        targetValue = if (isOn) VoltColors.SurfaceElevated else VoltColors.Surface,
        animationSpec = FastColorSpec,
        label = "cardBg"
    )
    val borderColorState = animateColorAsState(
        targetValue = if (isOn) VoltColors.BorderActive else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "cardBorder"
    )

    AnimatedBentoSurface(
        onClick = onClick,
        shape = VoltShapes.Card20,
        cornerRadiusDp = 20.dp,
        bgColorState = bgColorState,
        borderColorState = borderColorState,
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
                        .clip(VoltShapes.Card12)
                        .background(if (isOn) VoltColors.Amber18 else VoltColors.Bg70),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = config.type.icon(),
                        contentDescription = null,
                        tint = if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary,
                        modifier = Modifier.size(21.dp)
                    )
                }

                Surface(
                    onClick = onQuickToggle,
                    shape = CircleShape,
                    color = if (isOn) VoltColors.AccentAmber else VoltColors.Background,
                    border = if (isOn) VoltBorders.Amber65 else VoltBorders.Default,
                    modifier = Modifier.size(44.dp)
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(
                            imageVector = VoltIcons.PowerSettingsNew,
                            contentDescription = if (isOn) "Éteindre" else "Allumer",
                            tint = if (isOn) VoltColors.Background else VoltColors.TextSecondary,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                }
            }

            Spacer(Modifier.height(14.dp))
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
                    DeviceType.SMART_PLUG -> if (isOn) "${state.power.watts.roundToInt()} W" else "Veille"
                    DeviceType.WALL_SWITCH -> if (isOn) "Allumé" else "Éteint"
                    else -> if (isOn) "Allumé" else "Éteint"
                }
                Text(
                    text = metricText,
                    style = MaterialTheme.typography.labelLarge,
                    fontSize = 12.sp,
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
    onToggleChannel: (Int) -> Unit,
    onToggleAll: (Boolean) -> Unit,
    onRenameChannel: (ChannelConfig) -> Unit
) {
    val isOn = state.isAnyOn
    val bgColorState = animateColorAsState(
        targetValue = if (isOn) VoltColors.SurfaceElevated else VoltColors.Surface,
        animationSpec = FastColorSpec,
        label = "stripBg"
    )
    val borderColorState = animateColorAsState(
        targetValue = if (isOn) VoltColors.BorderEmeraldActive else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "stripBorder"
    )
    val masterBgState = animateColorAsState(
        targetValue = if (isOn) VoltColors.AccentEmerald else VoltColors.Background,
        animationSpec = FastColorSpec,
        label = "masterBtnBg"
    )
    val handleMasterToggle = remember(onToggleAll, isOn) { { onToggleAll(!isOn) } }

    val unitLabel = if (config.type == DeviceType.WALL_SWITCH) "canaux actifs" else "prises actives"
    val wattsSuffix = if (isOn && state.power.watts >= 0.5) {
        " • ${state.power.watts.roundToInt()} W"
    } else {
        ""
    }
    val channelsPerRow = when {
        config.channels.size <= 3 -> config.channels.size.coerceAtLeast(1)
        config.channels.size == 4 -> 2
        else -> 3
    }
    val channelRows = remember(config.channels, channelsPerRow) {
        config.channels.chunked(channelsPerRow)
    }

    AnimatedBentoSurface(
        onClick = onClick,
        shape = VoltShapes.Card20,
        cornerRadiusDp = 20.dp,
        bgColorState = bgColorState,
        borderColorState = borderColorState,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(VoltShapes.Card12)
                        .background(if (isOn) VoltColors.Emerald18 else VoltColors.Bg70),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = config.type.icon(),
                        contentDescription = null,
                        tint = if (isOn) VoltColors.AccentEmerald else VoltColors.TextSecondary,
                        modifier = Modifier.size(21.dp)
                    )
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = config.name,
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "${config.room} • ${state.activeCount}/${config.channels.size} $unitLabel$wattsSuffix",
                        style = MaterialTheme.typography.labelMedium,
                        fontSize = 12.sp,
                        color = if (isOn) VoltColors.TextPrimary92 else VoltColors.TextSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Spacer(Modifier.width(8.dp))
                LatencyPill(state.connectionState, state.latencyMs)
                Spacer(Modifier.width(8.dp))

                // Master power toggle button (>= 44dp touch target, independent of card click)
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(CircleShape)
                        .background(if (isOn) VoltColors.Emerald18 else VoltColors.Bg70),
                    contentAlignment = Alignment.Center
                ) {
                    Surface(
                        onClick = handleMasterToggle,
                        shape = CircleShape,
                        color = Color.Transparent,
                        border = if (isOn) VoltBorders.Emerald65 else VoltBorders.Default,
                        modifier = Modifier
                            .size(44.dp)
                            .clip(CircleShape)
                            .drawBehind { drawCircle(masterBgState.value) }
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = VoltIcons.PowerSettingsNew,
                                contentDescription = if (isOn) "Tout éteindre" else "Tout allumer",
                                tint = if (isOn) VoltColors.Background else VoltColors.TextSecondary,
                                modifier = Modifier.size(22.dp)
                            )
                        }
                    }
                }
            }

            if (channelRows.isNotEmpty()) {
                Spacer(Modifier.height(12.dp))
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    channelRows.forEach { rowChannels ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            rowChannels.forEach { ch ->
                                ChannelTile(
                                    channel = ch,
                                    isOn = state.channelStates[ch.dpId] == true,
                                    horizontalLayout = channelsPerRow <= 2,
                                    onToggle = onToggleChannel,
                                    onLongPress = onRenameChannel,
                                    modifier = Modifier.weight(1f)
                                )
                            }
                            repeat(channelsPerRow - rowChannels.size) {
                                Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ChannelTile(
    channel: ChannelConfig,
    isOn: Boolean,
    horizontalLayout: Boolean,
    onToggle: (Int) -> Unit,
    onLongPress: (ChannelConfig) -> Unit,
    modifier: Modifier = Modifier
) {
    val onClick = remember(onToggle, channel.dpId) { { onToggle(channel.dpId) } }
    val handleLongClick = remember(onLongPress, channel) { { onLongPress(channel) } }
    val tileBgState = animateColorAsState(
        targetValue = if (isOn) VoltColors.Amber18 else VoltColors.Background,
        animationSpec = FastColorSpec,
        label = "chTileBg"
    )
    val tileBorder = if (isOn) VoltBorders.Amber65 else VoltBorders.Default

    Surface(
        shape = VoltShapes.Card14,
        color = Color.Transparent,
        border = tileBorder,
        modifier = modifier
            .clip(VoltShapes.Card14)
            .drawBehind { drawRect(tileBgState.value) }
    ) {
        if (horizontalLayout) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(VoltShapes.Card14)
                    .combinedClickable(
                        onClick = onClick,
                        onLongClick = handleLongClick,
                        onLongClickLabel = "Renommer ${channel.name}"
                    )
                    .padding(horizontal = 12.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary40)
                )
                Spacer(Modifier.width(8.dp))
                Text(
                    text = channel.name,
                    fontSize = 12.5.sp,
                    fontWeight = if (isOn) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (isOn) VoltColors.TextPrimary else VoltColors.TextSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(VoltShapes.Card14)
                    .combinedClickable(
                        onClick = onClick,
                        onLongClick = handleLongClick,
                        onLongClickLabel = "Renommer ${channel.name}"
                    )
                    .padding(horizontal = 8.dp, vertical = 10.dp),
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
                    fontSize = 11.5.sp,
                    fontWeight = if (isOn) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (isOn) VoltColors.TextPrimary else VoltColors.TextSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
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
    val cardBgState = remember { androidx.compose.runtime.mutableStateOf(VoltColors.SurfaceElevated) }
    val cardBorderState = animateColorAsState(
        targetValue = if (isMoving) VoltColors.Cyan45 else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "shutterCardBorder"
    )

    AnimatedBentoSurface(
        onClick = onClick,
        shape = VoltShapes.Card20,
        cornerRadiusDp = 20.dp,
        bgColorState = cardBgState,
        borderColorState = cardBorderState,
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
