package com.voltlite.app.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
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
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.protocol.PairedDeviceResult
import com.voltlite.app.protocol.PairingMode
import com.voltlite.app.protocol.PairingPhase
import com.voltlite.app.protocol.PairingState
import com.voltlite.app.protocol.SmartLifeHome
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.coroutines.launch

private const val AP_BLINK_DURATION_MS = 1_500
private const val EZ_BLINK_DURATION_MS = 300

@Composable
internal fun SmartLifeAccountCard(
    smartLifeToken: SmartLifeTokenInfo?,
    homes: List<SmartLifeHome>,
    selectedHomeId: Long?,
    isLoadingHomes: Boolean,
    onSelectHome: (Long) -> Unit,
    onNeedSmartLifeLogin: () -> Unit,
    showManualToken: Boolean,
    onToggleManualToken: () -> Unit,
    manualToken: String,
    onManualTokenChange: (String) -> Unit
) {
    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = if (smartLifeToken != null) VoltBorders.Emerald28 else VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            if (smartLifeToken != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Surface(
                        shape = VoltShapes.Pill,
                        color = VoltColors.Emerald14,
                        border = VoltBorders.Emerald50
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Icon(
                                imageVector = VoltIcons.CheckCircle,
                                contentDescription = null,
                                tint = VoltColors.AccentEmerald,
                                modifier = Modifier.size(16.dp)
                            )
                            Text(
                                text = "Compte Smart Life connecté",
                                color = VoltColors.AccentEmerald,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                    }
                    if (isLoadingHomes) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp,
                            color = VoltColors.AccentEmerald
                        )
                    }
                }

                if (homes.size > 1) {
                    Text(
                        text = "Foyer cible",
                        fontSize = 12.sp,
                        color = VoltColors.TextSecondary,
                        fontWeight = FontWeight.Medium
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        homes.take(3).forEach { home ->
                            SelectablePill(
                                label = home.name,
                                selected = selectedHomeId == home.homeId,
                                selectedTextColor = VoltColors.AccentEmerald,
                                selectedBg = VoltColors.Emerald14,
                                selectedBorder = VoltBorders.Emerald50,
                                verticalPadding = 8.dp,
                                onClick = { onSelectHome(home.homeId) },
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                } else if (homes.size == 1) {
                    Text(
                        text = "Foyer : ${homes.first().name}",
                        fontSize = 12.sp,
                        color = VoltColors.TextSecondary
                    )
                }
            } else {
                Text(
                    text = "Compte Smart Life requis pour récupérer automatiquement la clé locale (localKey).",
                    style = MaterialTheme.typography.bodyMedium,
                    color = VoltColors.TextSecondary
                )
                Button(
                    onClick = onNeedSmartLifeLogin,
                    shape = VoltShapes.Card12,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = VoltColors.AccentCyan,
                        contentColor = VoltColors.Background
                    ),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(VoltIcons.QrCode2, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Connecter Smart Life (QR)", fontWeight = FontWeight.SemiBold)
                }
            }

            Surface(
                onClick = onToggleManualToken,
                shape = VoltShapes.Card12,
                color = VoltColors.SurfaceElevated,
                border = VoltBorders.Default,
                modifier = Modifier.fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Text(
                        text = "Jeton manuel / Mode local",
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = VoltColors.TextSecondary
                    )
                    Icon(
                        imageVector = if (showManualToken) VoltIcons.KeyboardArrowUp else VoltIcons.KeyboardArrowDown,
                        contentDescription = null,
                        tint = VoltColors.TextSecondary,
                        modifier = Modifier.size(18.dp)
                    )
                }
            }

            AnimatedVisibility(visible = showManualToken) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    VoltTextField(
                        value = manualToken,
                        onValueChange = onManualTokenChange,
                        label = "Jeton composite Tuya (ex: EUxxxxxxxxxxxx)"
                    )
                    Text(
                        text = "Optionnel : remplace la génération automatique de jeton Smart Life.",
                        fontSize = 11.5.sp,
                        color = VoltColors.TextSecondary
                    )
                }
            }
        }
    }
}

@Composable
internal fun BlinkGuideCard(
    mode: PairingMode,
    liveApGateway: String?
) {
    val transition = rememberInfiniteTransition(label = "ledBlink")
    val blinkAlpha by transition.animateFloat(
        initialValue = 0.15f,
        targetValue = 1.0f,
        animationSpec = infiniteRepeatable(
            animation = tween(
                durationMillis = if (mode == PairingMode.AP) AP_BLINK_DURATION_MS else EZ_BLINK_DURATION_MS
            ),
            repeatMode = RepeatMode.Reverse
        ),
        label = "ledAlpha"
    )
    val accent = if (mode == PairingMode.AP) VoltColors.AccentAmber else VoltColors.AccentCyan

    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(14.dp)
                        .clip(CircleShape)
                        .alpha(blinkAlpha)
                        .background(accent)
                )
                Text(
                    text = if (mode == PairingMode.AP) {
                        "Guide Mode AP — Clignotement lent"
                    } else {
                        "Guide Mode EZ — Clignotement rapide"
                    },
                    style = MaterialTheme.typography.titleMedium
                )
            }

            if (mode == PairingMode.AP) {
                GuideStepLine(1, "Maintenez le bouton de l'appareil 5 à 10 s jusqu'au clignotement lent (1 fois / 2 s).")
                GuideStepLine(2, "Connectez ce téléphone/PC au réseau Wi-Fi « SmartLife-XXXX » ou « SL-XXXX ».")
                GuideStepLine(3, "Revenez ici et appuyez sur « Envoyer la configuration Wi-Fi ».")

                val detected = liveApGateway != null
                Surface(
                    shape = VoltShapes.Card12,
                    color = if (detected) VoltColors.Emerald14 else VoltColors.SurfaceElevated,
                    border = if (detected) VoltBorders.Emerald50 else VoltBorders.Default,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(if (detected) VoltColors.AccentEmerald else VoltColors.TextSecondary)
                        )
                        Text(
                            text = if (detected) {
                                "Point d'accès SmartLife-XXXX détecté ($liveApGateway)"
                            } else {
                                "En attente de connexion au point d'accès SmartLife-XXXX…"
                            },
                            fontSize = 12.sp,
                            fontWeight = if (detected) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (detected) VoltColors.AccentEmerald else VoltColors.TextSecondary
                        )
                    }
                }
            } else {
                GuideStepLine(1, "Assurez-vous que cet appareil est connecté au Wi-Fi 2,4 GHz cible.")
                GuideStepLine(2, "Maintenez le bouton de l'appareil 5 à 10 s jusqu'au clignotement rapide (2 fois / s).")
                GuideStepLine(3, "Appuyez sur « Lancer l'appairage EZ » et restez proche de l'appareil.")
            }
        }
    }
}

@Composable
private fun GuideStepLine(number: Int, text: String) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top
    ) {
        Surface(
            shape = CircleShape,
            color = VoltColors.SurfaceElevated,
            border = VoltBorders.Default,
            modifier = Modifier.size(22.dp)
        ) {
            Box(contentAlignment = Alignment.Center) {
                Text(
                    text = number.toString(),
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    color = VoltColors.TextPrimary
                )
            }
        }
        Text(
            text = text,
            style = MaterialTheme.typography.bodyMedium,
            color = VoltColors.TextSecondary,
            modifier = Modifier.weight(1f)
        )
    }
}

@Composable
internal fun PairingProgressCard(
    state: PairingState,
    isRunning: Boolean,
    onCancel: () -> Unit,
    onRetry: () -> Unit
) {
    val activeStepIndex = when (state.phase) {
        PairingPhase.PREPARING_TOKEN -> 0
        PairingPhase.WAITING_FOR_HOTSPOT,
        PairingPhase.SENDING_WIFI -> 1
        PairingPhase.WAITING_FOR_ACTIVATION -> 2
        PairingPhase.SUCCESS -> 3
        else -> -1
    }
    val stepLabels = listOf("Jeton", "Envoi Wi-Fi", "Activation", "Détection LAN")

    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = if (state.phase == PairingPhase.ERROR) VoltBorders.Coral60 else VoltBorders.Cyan28,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                stepLabels.forEachIndexed { idx, label ->
                    val done = activeStepIndex > idx
                    val active = activeStepIndex == idx
                    val color = when {
                        done -> VoltColors.AccentEmerald
                        active -> VoltColors.AccentCyan
                        else -> VoltColors.TextSecondary
                    }
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(10.dp)
                                .clip(CircleShape)
                                .background(color)
                        )
                        Text(
                            text = label,
                            fontSize = 10.5.sp,
                            fontWeight = if (active || done) FontWeight.SemiBold else FontWeight.Normal,
                            color = color
                        )
                    }
                }
            }

            if (state.phase == PairingPhase.ERROR) {
                Surface(
                    shape = VoltShapes.Card12,
                    color = VoltColors.Coral14,
                    border = VoltBorders.Coral28,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(
                        text = state.errorMessage ?: "Une erreur est survenue lors de l'appairage.",
                        fontSize = 12.5.sp,
                        color = VoltColors.AccentCoral,
                        modifier = Modifier.padding(12.dp)
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    OutlinedButton(
                        onClick = onCancel,
                        shape = VoltShapes.Card12,
                        modifier = Modifier.weight(1f)
                    ) {
                        Text("Fermer", color = VoltColors.TextSecondary)
                    }
                    Button(
                        onClick = onRetry,
                        shape = VoltShapes.Card12,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = VoltColors.AccentAmber,
                            contentColor = VoltColors.Background
                        ),
                        modifier = Modifier.weight(1f)
                    ) {
                        Icon(VoltIcons.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("Réessayer", fontWeight = FontWeight.SemiBold)
                    }
                }
            } else {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    if (isRunning) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(18.dp),
                            strokeWidth = 2.dp,
                            color = VoltColors.AccentCyan
                        )
                    }
                    Text(
                        text = state.statusMessage.ifBlank { "Appairage en cours…" },
                        style = MaterialTheme.typography.bodyMedium,
                        color = VoltColors.TextPrimary,
                        modifier = Modifier.weight(1f)
                    )
                }
                if (state.apAckReceived) {
                    Text(
                        text = "Accusé de réception UDP reçu de l'appareil.",
                        fontSize = 12.sp,
                        color = VoltColors.AccentEmerald
                    )
                }
                OutlinedButton(
                    onClick = onCancel,
                    shape = VoltShapes.Card12,
                    border = VoltBorders.Coral28,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("Annuler", color = VoltColors.AccentCoral, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
internal fun PostPairingConfigCard(
    result: PairedDeviceResult,
    smartLifeToken: SmartLifeTokenInfo?,
    onPairedSmartLifeDevice: suspend (SmartLifeTokenInfo, SmartLifeImportedDevice, String, String, DeviceType, List<ChannelConfig>) -> Unit,
    onPairedLocalDevice: (DiscoveredTuyaDevice, String, String, DeviceType, List<ChannelConfig>) -> Unit,
    onPairAnother: () -> Unit
) {
    val scope = rememberCoroutineScope()
    var name by remember(result) { mutableStateOf(result.displayName) }
    var room by remember(result) { mutableStateOf(result.suggestedRoom) }
    var selectedType by remember(result) { mutableStateOf(result.suggestedType) }
    var channels by remember(result) {
        mutableStateOf(normalizeChannelsForType(result.suggestedType, result.channels))
    }
    var isSaving by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }

    val typeOptions = remember {
        listOf(
            DeviceType.SMART_PLUG to "Prise",
            DeviceType.POWER_STRIP to "Multiprise",
            DeviceType.WALL_SWITCH to "Interrupteur",
            DeviceType.ROLLER_SHUTTER to "Volet"
        )
    }

    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Emerald50,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(
                    imageVector = VoltIcons.CheckCircle,
                    contentDescription = null,
                    tint = VoltColors.AccentEmerald,
                    modifier = Modifier.size(22.dp)
                )
                Column {
                    Text(
                        text = "Appareil appairé avec succès !",
                        style = MaterialTheme.typography.titleMedium,
                        color = VoltColors.AccentEmerald
                    )
                    val meta = buildList {
                        if (result.deviceId.isNotBlank()) add("ID : ${result.deviceId.take(12)}…")
                        if (result.ip.isNotBlank()) add("IP : ${result.ip}")
                        if (result.localKey.isNotBlank()) add("Clé locale OK")
                    }.joinToString(" • ")
                    if (meta.isNotEmpty()) {
                        Text(text = meta, fontSize = 11.5.sp, color = VoltColors.TextSecondary)
                    }
                }
            }

            VoltTextField(
                value = name,
                onValueChange = { name = it },
                label = "Nom de l'appareil"
            )
            VoltTextField(
                value = room,
                onValueChange = { room = it },
                label = "Pièce"
            )

            Text(
                text = "Type d'appareil",
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = VoltColors.TextSecondary
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                typeOptions.forEach { (type, label) ->
                    SelectablePill(
                        label = label,
                        selected = selectedType == type,
                        selectedTextColor = VoltColors.AccentAmber,
                        selectedBg = VoltColors.Amber18,
                        selectedBorder = VoltBorders.Amber,
                        verticalPadding = 8.dp,
                        fontSize = 11.sp,
                        onClick = {
                            selectedType = type
                            channels = normalizeChannelsForType(type, channels)
                        },
                        modifier = Modifier.weight(1f)
                    )
                }
            }

            if (selectedType != DeviceType.ROLLER_SHUTTER &&
                (selectedType == DeviceType.POWER_STRIP || channels.size > 1)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "Noms des prises / canaux",
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        color = VoltColors.TextSecondary
                    )
                    TextButton(
                        onClick = {
                            val nextDp = (channels.maxOfOrNull { it.dpId } ?: 0) + 1
                            channels = channels + ChannelConfig(
                                dpId = nextDp,
                                name = "Prise $nextDp",
                                commandCode = "switch_$nextDp"
                            )
                        }
                    ) {
                        Icon(VoltIcons.Add, contentDescription = null, modifier = Modifier.size(16.dp), tint = VoltColors.AccentAmber)
                        Spacer(Modifier.width(4.dp))
                        Text("Ajouter une prise", fontSize = 11.5.sp, color = VoltColors.AccentAmber)
                    }
                }

                channels.forEachIndexed { index, ch ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Box(modifier = Modifier.weight(1f)) {
                            VoltTextField(
                                value = ch.name,
                                onValueChange = { updated ->
                                    channels = channels.toMutableList().apply {
                                        this[index] = ch.copy(name = updated)
                                    }
                                },
                                label = "Prise ${index + 1} (DP ${ch.dpId})"
                            )
                        }
                        if (channels.size > 1) {
                            IconButton(
                                onClick = {
                                    channels = channels.toMutableList().apply { removeAt(index) }
                                }
                            ) {
                                Icon(
                                    imageVector = VoltIcons.Delete,
                                    contentDescription = "Supprimer le canal",
                                    tint = VoltColors.TextSecondary,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                    }
                }
            }

            if (saveError != null) {
                Text(
                    text = saveError.orEmpty(),
                    fontSize = 12.sp,
                    color = VoltColors.AccentCoral
                )
            }

            Button(
                onClick = {
                    val cleanName = name.trim().ifEmpty { result.displayName }
                    val cleanRoom = room.trim().ifEmpty { "Maison" }
                    val finalChannels = if (selectedType == DeviceType.ROLLER_SHUTTER) {
                        emptyList()
                    } else {
                        channels.mapIndexed { idx, ch ->
                            ch.copy(name = ch.name.trim().ifEmpty { "Prise ${idx + 1}" })
                        }
                    }
                    val slDev = result.smartLifeDevice
                    val lanDev = result.discoveredDevice

                    if (smartLifeToken != null && slDev != null) {
                        isSaving = true
                        saveError = null
                        scope.launch {
                            runCatching {
                                onPairedSmartLifeDevice(
                                    smartLifeToken,
                                    slDev,
                                    cleanName,
                                    cleanRoom,
                                    selectedType,
                                    finalChannels
                                )
                            }.onFailure { err ->
                                saveError = err.message ?: "Erreur lors de l'ajout de l'appareil."
                                isSaving = false
                            }
                        }
                    } else if (lanDev != null) {
                        onPairedLocalDevice(lanDev, cleanName, cleanRoom, selectedType, finalChannels)
                    } else {
                        saveError = "Données de l'appareil incomplètes."
                    }
                },
                enabled = !isSaving,
                shape = VoltShapes.Card14,
                colors = ButtonDefaults.buttonColors(
                    containerColor = VoltColors.AccentEmerald,
                    contentColor = VoltColors.Background
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(50.dp)
            ) {
                if (isSaving) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp,
                        color = VoltColors.Background
                    )
                    Spacer(Modifier.width(8.dp))
                }
                Text("Ajouter à VoltLite", fontWeight = FontWeight.Bold)
            }

            TextButton(
                onClick = onPairAnother,
                enabled = !isSaving,
                modifier = Modifier.align(Alignment.CenterHorizontally)
            ) {
                Text("Appairer un autre appareil", fontSize = 12.sp, color = VoltColors.TextSecondary)
            }
        }
    }
}

private fun normalizeChannelsForType(
    type: DeviceType,
    current: List<ChannelConfig>
): List<ChannelConfig> = when (type) {
    DeviceType.ROLLER_SHUTTER -> emptyList()
    DeviceType.SMART_PLUG -> listOf(
        current.firstOrNull() ?: ChannelConfig(dpId = 1, name = "Principal", commandCode = "switch_1")
    )
    DeviceType.WALL_SWITCH -> current.ifEmpty {
        listOf(ChannelConfig(dpId = 1, name = "Principal", commandCode = "switch_1"))
    }
    DeviceType.POWER_STRIP -> if (current.size >= 2) {
        current
    } else {
        (1..4).map { idx ->
            ChannelConfig(dpId = idx, name = "Prise $idx", commandCode = "switch_$idx")
        }
    }
}
