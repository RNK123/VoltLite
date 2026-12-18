package com.voltlite.app.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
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
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.collectAsState
import com.voltlite.app.model.ConnectionState
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceRuntimeState
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.ShutterDirection
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import com.voltlite.app.viewmodel.MainViewModel
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

internal const val SHUTTER_CMD_OPEN = "open"
internal const val SHUTTER_CMD_STOP = "stop"
internal const val SHUTTER_CMD_CLOSE = "close"

private const val COLOR_ANIM_MS = 130
private const val PRESS_SCALE = 0.96f
private const val DEFAULT_PRIMARY_DP = 1

internal val FastColorSpec = tween<Color>(durationMillis = COLOR_ANIM_MS)

internal fun DeviceConfig.primaryDpId(): Int = channels.firstOrNull()?.dpId ?: DEFAULT_PRIMARY_DP

internal fun DeviceType.icon(): ImageVector = when (this) {
    DeviceType.SMART_PLUG -> VoltIcons.Power
    DeviceType.POWER_STRIP -> VoltIcons.Tune
    DeviceType.WALL_SWITCH -> VoltIcons.ToggleOn
    DeviceType.ROLLER_SHUTTER -> VoltIcons.Blinds
}

internal fun shutterDirectionLabel(direction: ShutterDirection, verbose: Boolean = false): String =
    when (direction) {
        ShutterDirection.OPENING -> if (verbose) "Ouverture en cours…" else "Ouverture…"
        ShutterDirection.CLOSING -> if (verbose) "Fermeture en cours…" else "Fermeture…"
        ShutterDirection.IDLE -> "À l'arrêt"
    }

@Composable
internal fun collectDeviceStateAsState(
    runtimeStatesFlow: StateFlow<Map<String, DeviceRuntimeState>>,
    deviceId: String
): State<DeviceRuntimeState> {
    val initial = remember(runtimeStatesFlow, deviceId) {
        runtimeStatesFlow.value[deviceId] ?: MainViewModel.EMPTY_RUNTIME_STATE
    }
    val slice = remember(runtimeStatesFlow, deviceId) {
        runtimeStatesFlow
            .map { it[deviceId] ?: MainViewModel.EMPTY_RUNTIME_STATE }
            .distinctUntilChanged()
    }
    return slice.collectAsState(initial = initial)
}

@Composable
internal fun collectDeviceConfigAsState(
    devicesFlow: StateFlow<List<DeviceConfig>>,
    deviceId: String?
): State<DeviceConfig?> {
    val initial = remember(devicesFlow, deviceId) {
        deviceId?.let { id -> devicesFlow.value.find { it.id == id } }
    }
    val slice = remember(devicesFlow, deviceId) {
        devicesFlow
            .map { list -> deviceId?.let { id -> list.find { it.id == id } } }
            .distinctUntilChanged()
    }
    return slice.collectAsState(initial = initial)
}

@Composable
internal fun HeaderCircleButton(
    icon: ImageVector,
    contentDescription: String,
    containerColor: Color,
    iconTint: Color,
    border: BorderStroke? = VoltBorders.Default,
    badgeColor: Color? = null,
    onClick: () -> Unit
) {
    Surface(
        onClick = onClick,
        shape = CircleShape,
        color = containerColor,
        border = border,
        modifier = Modifier.size(40.dp)
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(
                imageVector = icon,
                contentDescription = contentDescription,
                tint = iconTint,
                modifier = Modifier.size(20.dp)
            )
            if (badgeColor != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 7.dp, end = 7.dp)
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(badgeColor)
                )
            }
        }
    }
}

@Composable
internal fun SelectablePill(
    label: String,
    selected: Boolean,
    selectedTextColor: Color,
    selectedBg: Color,
    selectedBorder: BorderStroke,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    unselectedBg: Color = VoltColors.Surface,
    unselectedTextColor: Color = VoltColors.TextSecondary,
    shape: Shape = VoltShapes.Card12,
    verticalPadding: Dp = 10.dp,
    horizontalPadding: Dp = 4.dp,
    fontSize: TextUnit = 12.sp,
    fontWeight: FontWeight = FontWeight.SemiBold,
    softWrap: Boolean = true
) {
    Surface(
        onClick = onClick,
        shape = shape,
        color = if (selected) selectedBg else unselectedBg,
        border = if (selected) selectedBorder else VoltBorders.Default,
        modifier = modifier
    ) {
        Box(
            modifier = Modifier.padding(vertical = verticalPadding, horizontal = horizontalPadding),
            contentAlignment = Alignment.Center
        ) {
            Text(
                text = label,
                fontSize = fontSize,
                fontWeight = fontWeight,
                color = if (selected) selectedTextColor else unselectedTextColor,
                maxLines = 1,
                softWrap = softWrap,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
internal fun ShutterDockRow(
    moving: ShutterDirection,
    onAction: (String) -> Unit,
    compact: Boolean,
    modifier: Modifier = Modifier
) {
    val onOpen = remember(onAction) { { onAction(SHUTTER_CMD_OPEN) } }
    val onStop = remember(onAction) { { onAction(SHUTTER_CMD_STOP) } }
    val onClose = remember(onAction) { { onAction(SHUTTER_CMD_CLOSE) } }

    val shape = if (compact) VoltShapes.Card16 else VoltShapes.Card18
    val idleBg = if (compact) VoltColors.Bg85 else VoltColors.SurfaceElevated
    val vPad = if (compact) 11.dp else 16.dp
    val iconSize = if (compact) 22.dp else 28.dp
    val fontSize = if (compact) 12.sp else 13.sp
    val haptic = if (compact) HapticFeedbackType.TextHandleMove else HapticFeedbackType.LongPress

    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        InstantShutterButton(
            icon = VoltIcons.KeyboardArrowUp,
            label = "Monter",
            active = moving == ShutterDirection.OPENING,
            onPress = onOpen,
            shape = shape,
            idleBg = idleBg,
            verticalPadding = vPad,
            iconSize = iconSize,
            fontSize = fontSize,
            hapticType = haptic,
            modifier = Modifier.weight(1f)
        )
        InstantShutterButton(
            icon = VoltIcons.Pause,
            label = "Pause",
            active = false,
            onPress = onStop,
            shape = shape,
            idleBg = idleBg,
            verticalPadding = vPad,
            iconSize = iconSize,
            fontSize = fontSize,
            hapticType = haptic,
            modifier = Modifier.weight(1f)
        )
        InstantShutterButton(
            icon = VoltIcons.KeyboardArrowDown,
            label = "Descendre",
            active = moving == ShutterDirection.CLOSING,
            onPress = onClose,
            shape = shape,
            idleBg = idleBg,
            verticalPadding = vPad,
            iconSize = iconSize,
            fontSize = fontSize,
            hapticType = haptic,
            modifier = Modifier.weight(1f)
        )
    }
}

/**
 * Tactile shutter button that dispatches immediately on `ACTION_DOWN` (~0 ms), bypassing
 * the 100 ms `TapIndicationDelay` added by Material `clickable` inside scrollable containers.
 * Consumes pointer events so parent Bento card navigation is never triggered accidentally.
 */
@Composable
private fun InstantShutterButton(
    icon: ImageVector,
    label: String,
    active: Boolean,
    onPress: () -> Unit,
    modifier: Modifier = Modifier,
    shape: Shape = VoltShapes.Card16,
    idleBg: Color = VoltColors.Bg85,
    verticalPadding: Dp = 11.dp,
    iconSize: Dp = 22.dp,
    fontSize: TextUnit = 12.sp,
    hapticType: HapticFeedbackType = HapticFeedbackType.TextHandleMove
) {
    val haptic = LocalHapticFeedback.current
    val currentOnPress by rememberUpdatedState(onPress)
    val currentHaptic by rememberUpdatedState(haptic)
    val interactionSource = remember { MutableInteractionSource() }
    var isPressed by remember { mutableStateOf(false) }

    val highlighted = active || isPressed
    val bgColorState = animateColorAsState(
        targetValue = when {
            isPressed -> VoltColors.Cyan26
            active -> VoltColors.Cyan18
            else -> idleBg
        },
        animationSpec = FastColorSpec,
        label = "shutterBtnBg"
    )
    val borderColor by animateColorAsState(
        targetValue = if (highlighted) VoltColors.AccentCyan else VoltColors.Border,
        animationSpec = FastColorSpec,
        label = "shutterBtnBorder"
    )

    Column(
        modifier = modifier
            .graphicsLayer {
                val scale = if (isPressed) PRESS_SCALE else 1f
                scaleX = scale
                scaleY = scale
            }
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = label
                onClick(label = label) {
                    currentHaptic.performHapticFeedback(hapticType)
                    currentOnPress()
                    true
                }
            }
            .clip(shape)
            .drawBehind { drawRect(bgColorState.value) }
            .border(if (highlighted) 1.5.dp else 1.dp, borderColor, shape)
            .indication(interactionSource, LocalIndication.current)
            .pointerInput(hapticType) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = true)
                    down.consume()
                    isPressed = true
                    currentHaptic.performHapticFeedback(hapticType)
                    currentOnPress()
                    val press = PressInteraction.Press(down.position)
                    interactionSource.tryEmit(press)
                    val up = waitForUpOrCancellation()
                    up?.consume()
                    isPressed = false
                    interactionSource.tryEmit(
                        if (up != null) PressInteraction.Release(press)
                        else PressInteraction.Cancel(press)
                    )
                }
            }
            .padding(vertical = verticalPadding, horizontal = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = if (highlighted) VoltColors.AccentCyan else VoltColors.Cyan90,
            modifier = Modifier.size(iconSize)
        )
        Spacer(Modifier.height(4.dp))
        Text(
            text = label,
            fontSize = fontSize,
            color = if (highlighted) VoltColors.TextPrimary else VoltColors.TextPrimary92,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false
        )
    }
}

@Composable
fun LatencyPill(connectionState: ConnectionState, latencyMs: Int?) {
    val dotColor: Color
    val bgColor: Color
    val border: BorderStroke
    val text: String
    when (connectionState) {
        ConnectionState.CONNECTED -> {
            dotColor = VoltColors.AccentEmerald
            bgColor = VoltColors.Emerald12
            border = VoltBorders.Emerald28
            text = if (latencyMs != null) "LAN $latencyMs ms" else "LAN"
        }
        ConnectionState.CLOUD -> {
            dotColor = VoltColors.AccentCyan
            bgColor = VoltColors.Cyan12
            border = VoltBorders.Cyan28
            text = if (latencyMs != null) "CLOUD $latencyMs ms" else "CLOUD"
        }
        ConnectionState.CONNECTING -> {
            dotColor = VoltColors.AccentAmber
            bgColor = VoltColors.Amber14
            border = VoltBorders.Amber28
            text = "Connexion…"
        }
        ConnectionState.OFFLINE -> {
            dotColor = VoltColors.AccentCoral
            bgColor = VoltColors.Coral12
            border = VoltBorders.Coral28
            text = "Hors ligne"
        }
    }
    Surface(
        shape = VoltShapes.Pill,
        color = bgColor,
        border = border
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(dotColor)
            )
            Spacer(Modifier.width(4.dp))
            Text(
                text = text,
                color = dotColor,
                style = MaterialTheme.typography.labelMedium,
                fontSize = 10.5.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 0.2.sp,
                maxLines = 1,
                softWrap = false
            )
        }
    }
}

@Composable
internal fun VoltTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label, fontSize = 12.sp) },
        singleLine = true,
        shape = VoltShapes.Card14,
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = VoltColors.AccentAmber,
            unfocusedBorderColor = VoltColors.Border,
            focusedTextColor = VoltColors.TextPrimary,
            unfocusedTextColor = VoltColors.TextPrimary,
            focusedLabelColor = VoltColors.AccentAmber,
            unfocusedLabelColor = VoltColors.TextSecondary
        ),
        modifier = Modifier.fillMaxWidth()
    )
}

@Composable
internal fun voltSwitchColors(
    checkedTrackColor: Color = VoltColors.AccentAmber
): SwitchColors = SwitchDefaults.colors(
    checkedThumbColor = VoltColors.Background,
    checkedTrackColor = checkedTrackColor,
    uncheckedThumbColor = VoltColors.TextSecondary,
    uncheckedTrackColor = VoltColors.Background
)
