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
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.ShutterDirection
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import java.util.Locale

private const val POWER_SCALE_ON = 1.04f
private const val POWER_SCALE_OFF = 0.98f
private const val SHUTTER_RATIO_OPENING = 0.78f
private const val SHUTTER_RATIO_CLOSING = 0.15f
private const val SHUTTER_RATIO_IDLE = 0.45f
private const val SECONDS_PER_HOUR = 3600
private const val SECONDS_PER_MINUTE = 60

private val CountdownPresets = listOf(
    "15m" to 900,
    "30m" to 1800,
    "1h" to 3600,
    "2h" to 7200,
    "Off" to 0
)
private val ShutterPositionPresets = listOf(0, 25, 50, 75, 100)
private val PowerBounceSpec = spring<Float>(dampingRatio = Spring.DampingRatioMediumBouncy)
private val ShutterCanvasSpec = spring<Float>(stiffness = Spring.StiffnessLow)

@Composable
internal fun SmartPlugDetailContent(
    state: DeviceRuntimeState,
    onToggle: () -> Unit,
    onSetCountdown: (Int) -> Unit
) {
    val haptic = LocalHapticFeedback.current
    val isOn = state.isAnyOn
    val scaleState = animateFloatAsState(
        targetValue = if (isOn) POWER_SCALE_ON else POWER_SCALE_OFF,
        animationSpec = PowerBounceSpec,
        label = "powerScale"
    )
    val glowColor by animateColorAsState(
        targetValue = if (isOn) VoltColors.AccentAmber else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "powerGlow"
    )
    val handleToggle = remember(haptic, onToggle) {
        {
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            onToggle()
        }
    }

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 12.dp),
        contentAlignment = Alignment.Center
    ) {
        Surface(
            onClick = handleToggle,
            shape = CircleShape,
            color = if (isOn) VoltColors.Amber14 else VoltColors.Surface,
            border = BorderStroke(2.dp, glowColor),
            modifier = Modifier
                .size(164.dp)
                .graphicsLayer {
                    val s = scaleState.value
                    scaleX = s
                    scaleY = s
                }
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center
            ) {
                val tint = if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary
                Icon(
                    imageVector = VoltIcons.PowerSettingsNew,
                    contentDescription = "Allumer / Éteindre",
                    tint = tint,
                    modifier = Modifier.size(54.dp)
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    text = if (isOn) "ALLUMÉ" else "ÉTEINT",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    color = tint
                )
            }
        }
    }

    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        TelemetryCard(
            label = "Puissance",
            value = String.format(Locale.US, "%.1f W", state.power.watts),
            accent = VoltColors.AccentAmber,
            modifier = Modifier.weight(1f)
        )
        TelemetryCard(
            label = "Tension",
            value = String.format(Locale.US, "%.0f V", state.power.voltage),
            accent = VoltColors.AccentCyan,
            modifier = Modifier.weight(1f)
        )
        TelemetryCard(
            label = "Courant",
            value = "${state.power.currentMa} mA",
            accent = VoltColors.AccentEmerald,
            modifier = Modifier.weight(1f)
        )
    }

    if (state.power.historyWatts.size >= 2) {
        Surface(
            shape = VoltShapes.Card20,
            color = VoltColors.Surface,
            border = VoltBorders.Default,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp)) {
                Text("Consommation en direct", style = MaterialTheme.typography.titleMedium, fontSize = 14.sp)
                Spacer(Modifier.height(12.dp))
                WattageSparkline(
                    points = state.power.historyWatts,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(72.dp)
                )
            }
        }
    }

    CountdownCard(
        remainingSeconds = state.countdownSeconds[1] ?: 0,
        onSetCountdown = onSetCountdown
    )
}

@Composable
private fun CountdownCard(remainingSeconds: Int, onSetCountdown: (Int) -> Unit) {
    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(VoltIcons.Timer, contentDescription = null, tint = VoltColors.AccentCyan, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "Minuterie d'arrêt",
                    style = MaterialTheme.typography.titleMedium,
                    fontSize = 14.sp,
                    modifier = Modifier.weight(1f)
                )
                if (remainingSeconds > 0) {
                    val h = remainingSeconds / SECONDS_PER_HOUR
                    val m = (remainingSeconds % SECONDS_PER_HOUR) / SECONDS_PER_MINUTE
                    val s = remainingSeconds % SECONDS_PER_MINUTE
                    Text(
                        text = String.format(Locale.US, "%02d:%02d:%02d", h, m, s),
                        style = MaterialTheme.typography.labelLarge,
                        color = VoltColors.AccentCyan,
                        fontWeight = FontWeight.Bold,
                        fontSize = 14.sp
                    )
                }
            }
            Spacer(Modifier.height(12.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                CountdownPresets.forEach { (label, sec) ->
                    val onClick = remember(onSetCountdown, sec) { { onSetCountdown(sec) } }
                    SelectablePill(
                        label = label,
                        selected = false,
                        selectedTextColor = VoltColors.TextPrimary,
                        selectedBg = VoltColors.SurfaceElevated,
                        selectedBorder = VoltBorders.Default,
                        unselectedBg = VoltColors.SurfaceElevated,
                        unselectedTextColor = if (sec == 0) VoltColors.AccentCoral else VoltColors.TextPrimary,
                        onClick = onClick,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }
    }
}

@Composable
private fun TelemetryCard(
    label: String,
    value: String,
    accent: Color,
    modifier: Modifier = Modifier
) {
    Surface(
        shape = VoltShapes.Card18,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = modifier
    ) {
        Column(modifier = Modifier.padding(14.dp)) {
            Text(text = label, fontSize = 11.sp, color = VoltColors.TextSecondary)
            Spacer(Modifier.height(4.dp))
            Text(
                text = value,
                style = MaterialTheme.typography.titleMedium,
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
                color = accent
            )
        }
    }
}

@Composable
internal fun MultiChannelDetailContent(
    config: DeviceConfig,
    state: DeviceRuntimeState,
    onToggleChannel: (Int) -> Unit,
    onToggleAll: (Boolean) -> Unit,
    onRenameChannel: (Int, String) -> Unit = { _, _ -> }
) {
    val haptic = LocalHapticFeedback.current
    var renamingChannel by remember { mutableStateOf<ChannelConfig?>(null) }
    val isAnyOn = state.isAnyOn
    val unitLabel = if (config.type == DeviceType.WALL_SWITCH) "canaux actifs" else "prises actives"

    val allOnClick = remember(haptic, onToggleAll) {
        {
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            onToggleAll(true)
        }
    }
    val allOffClick = remember(haptic, onToggleAll) {
        {
            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
            onToggleAll(false)
        }
    }

    // Hero power status card
    Surface(
        shape = VoltShapes.Card20,
        color = if (isAnyOn) VoltColors.SurfaceElevated else VoltColors.Surface,
        border = if (isAnyOn) VoltBorders.EmeraldActive else VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(44.dp)
                        .clip(VoltShapes.Card14)
                        .background(if (isAnyOn) VoltColors.Emerald18 else VoltColors.Bg70),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = config.type.icon(),
                        contentDescription = null,
                        tint = if (isAnyOn) VoltColors.AccentEmerald else VoltColors.TextSecondary,
                        modifier = Modifier.size(22.dp)
                    )
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "${state.activeCount} / ${config.channels.size} $unitLabel",
                        style = MaterialTheme.typography.titleMedium,
                        color = VoltColors.TextPrimary
                    )
                    Text(
                        text = if (isAnyOn) "Alimentation active" else "Toutes les sorties sont éteintes",
                        fontSize = 12.sp,
                        color = if (isAnyOn) VoltColors.AccentEmerald else VoltColors.TextSecondary
                    )
                }
                if (state.power.watts >= 0.5) {
                    Surface(
                        shape = VoltShapes.Pill,
                        color = VoltColors.Amber14,
                        border = VoltBorders.Amber28
                    ) {
                        Text(
                            text = String.format(Locale.US, "%.0f W", state.power.watts),
                            style = MaterialTheme.typography.labelLarge,
                            color = VoltColors.AccentAmber,
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                SelectablePill(
                    label = "Tout allumer",
                    selected = !isAnyOn,
                    selectedTextColor = VoltColors.AccentEmerald,
                    selectedBg = VoltColors.Emerald18,
                    selectedBorder = VoltBorders.Emerald50,
                    unselectedBg = VoltColors.Background,
                    unselectedTextColor = VoltColors.TextPrimary,
                    shape = VoltShapes.Card14,
                    verticalPadding = 12.dp,
                    fontSize = 13.5.sp,
                    onClick = allOnClick,
                    modifier = Modifier.weight(1f)
                )
                SelectablePill(
                    label = "Tout éteindre",
                    selected = isAnyOn,
                    selectedTextColor = VoltColors.AccentCoral,
                    selectedBg = VoltColors.Coral14,
                    selectedBorder = VoltBorders.Coral60,
                    unselectedBg = VoltColors.Background,
                    unselectedTextColor = VoltColors.TextSecondary,
                    shape = VoltShapes.Card14,
                    verticalPadding = 12.dp,
                    fontSize = 13.5.sp,
                    onClick = allOffClick,
                    modifier = Modifier.weight(1f)
                )
            }
        }
    }

    val switchColors = voltSwitchColors()
    config.channels.forEach { ch ->
        val isOn = state.channelStates[ch.dpId] == true
        val toggle = remember(haptic, onToggleChannel, ch.dpId) {
            {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                onToggleChannel(ch.dpId)
            }
        }
        Surface(
            onClick = toggle,
            shape = VoltShapes.Card18,
            color = if (isOn) VoltColors.SurfaceElevated else VoltColors.Surface,
            border = if (isOn) VoltBorders.Active else VoltBorders.Default,
            modifier = Modifier.fillMaxWidth()
        ) {
            Row(
                modifier = Modifier.padding(start = 16.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(10.dp)
                        .clip(CircleShape)
                        .background(if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary40)
                )
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = ch.name,
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "Canal DP ${ch.dpId} • ${if (isOn) "Allumé" else "Éteint"}",
                        fontSize = 12.sp,
                        color = if (isOn) VoltColors.AccentAmber else VoltColors.TextSecondary
                    )
                }
                IconButton(onClick = { renamingChannel = ch }) {
                    Icon(
                        imageVector = VoltIcons.Edit,
                        contentDescription = "Renommer ${ch.name}",
                        tint = VoltColors.TextSecondary,
                        modifier = Modifier.size(18.dp)
                    )
                }
                Switch(checked = isOn, onCheckedChange = { toggle() }, colors = switchColors)
            }
        }
    }

    renamingChannel?.let { ch ->
        RenameChannelDialog(
            currentName = ch.name,
            channelDpId = ch.dpId,
            onConfirm = { newName ->
                onRenameChannel(ch.dpId, newName)
                renamingChannel = null
            },
            onDismiss = { renamingChannel = null }
        )
    }
}

@Composable
internal fun RollerShutterDetailContent(
    supportsPosition: Boolean,
    state: DeviceRuntimeState,
    onControl: (String) -> Unit,
    onSetPosition: (Int) -> Unit
) {
    val targetRatio = if (supportsPosition) {
        state.shutterPosition / 100f
    } else {
        when (state.shutterMoving) {
            ShutterDirection.OPENING -> SHUTTER_RATIO_OPENING
            ShutterDirection.CLOSING -> SHUTTER_RATIO_CLOSING
            ShutterDirection.IDLE -> SHUTTER_RATIO_IDLE
        }
    }
    val openRatioState = animateFloatAsState(
        targetValue = targetRatio,
        animationSpec = ShutterCanvasSpec,
        label = "shutterCanvas"
    )

    Surface(
        shape = VoltShapes.Card24,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            ShutterWindowCanvas(
                openRatioProvider = { openRatioState.value },
                modifier = Modifier.size(width = 180.dp, height = 160.dp)
            )
            Spacer(Modifier.height(14.dp))
            val statusText = if (supportsPosition) {
                "${state.shutterPosition}% ouvert"
            } else {
                shutterDirectionLabel(state.shutterMoving, verbose = true)
            }
            Text(
                text = statusText,
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                color = VoltColors.AccentCyan
            )
        }
    }

    if (supportsPosition) {
        ShutterPositionCard(position = state.shutterPosition, onSetPosition = onSetPosition)
    }

    ShutterDockRow(moving = state.shutterMoving, onAction = onControl, compact = false)
}

@Composable
private fun ShutterPositionCard(position: Int, onSetPosition: (Int) -> Unit) {
    var sliderPosition by remember(position) { mutableFloatStateOf(position.toFloat()) }
    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Slider(
                value = sliderPosition,
                onValueChange = { sliderPosition = it },
                onValueChangeFinished = { onSetPosition(sliderPosition.toInt()) },
                valueRange = 0f..100f,
                colors = SliderDefaults.colors(
                    thumbColor = VoltColors.AccentCyan,
                    activeTrackColor = VoltColors.AccentCyan,
                    inactiveTrackColor = VoltColors.Background
                )
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                ShutterPositionPresets.forEach { pct ->
                    SelectablePill(
                        label = "$pct%",
                        selected = false,
                        selectedTextColor = VoltColors.TextPrimary,
                        selectedBg = VoltColors.SurfaceElevated,
                        selectedBorder = VoltBorders.Default,
                        unselectedBg = VoltColors.SurfaceElevated,
                        unselectedTextColor = VoltColors.TextPrimary,
                        shape = VoltShapes.Card10,
                        verticalPadding = 8.dp,
                        fontWeight = FontWeight.Normal,
                        onClick = {
                            sliderPosition = pct.toFloat()
                            onSetPosition(pct)
                        },
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }
    }
}
