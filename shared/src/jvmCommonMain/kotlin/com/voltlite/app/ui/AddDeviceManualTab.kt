package com.voltlite.app.ui

import androidx.compose.animation.AnimatedVisibility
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
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.model.TuyaProtocolVersion
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import java.util.UUID

private const val DEFAULT_NEW_ROOM = "Salon"
private const val FALLBACK_ROOM = "Maison"
private const val PRESET_NUMERIC = "123"
private const val PRESET_OPEN = "open"
private const val PRESET_ON_OFF = "onoff"
private const val MAX_STRIP_CHANNELS = 6
private const val MAX_SWITCH_CHANNELS = 4

private val ShutterPresetOptions = listOf(
    PRESET_NUMERIC to "1 / 3 / 2",
    PRESET_OPEN to "open / close",
    PRESET_ON_OFF to "on / off"
)

private val DeviceTypeLabels = listOf(
    DeviceType.SMART_PLUG to "Prise",
    DeviceType.POWER_STRIP to "Multiprise",
    DeviceType.WALL_SWITCH to "Interr.",
    DeviceType.ROLLER_SHUTTER to "Volet"
)

@Stable
internal class ManualFormState(existing: DeviceConfig?) {
    var name by mutableStateOf(existing?.name ?: "")
    var room by mutableStateOf(existing?.room ?: DEFAULT_NEW_ROOM)
    var type by mutableStateOf(existing?.type ?: DeviceType.SMART_PLUG)
    var ip by mutableStateOf(existing?.ip ?: "")
    var deviceId by mutableStateOf(existing?.deviceId ?: "")
    var localKey by mutableStateOf(existing?.localKey ?: "")
    var protocol by mutableStateOf(existing?.protocolVersion ?: TuyaProtocolVersion.V3_3)
    var channelCount by mutableIntStateOf(
        existing?.channels?.size?.coerceIn(1, MAX_STRIP_CHANNELS) ?: 1
    )
    val channelNames = mutableStateListOf<String>().apply {
        val initial = existing?.channels?.map { it.name }.orEmpty()
        if (initial.isNotEmpty()) {
            addAll(initial)
        } else {
            add("Prise 1")
        }
    }
    var shutterPreset by mutableStateOf(
        when {
            existing?.shutterOpenValue == "1" -> PRESET_NUMERIC
            existing?.shutterUseOnOff == true -> PRESET_ON_OFF
            else -> PRESET_OPEN
        }
    )
    var supportsPosition by mutableStateOf(existing?.shutterSupportsPosition ?: false)
    var showHelp by mutableStateOf(false)
    var formError by mutableStateOf<String?>(null)

    fun maxChannelsForType(): Int = when (type) {
        DeviceType.POWER_STRIP -> MAX_STRIP_CHANNELS
        DeviceType.WALL_SWITCH -> MAX_SWITCH_CHANNELS
        else -> 1
    }

    private fun defaultChannelLabel(index: Int): String =
        if (type == DeviceType.WALL_SWITCH) "Canal ${index + 1}" else "Prise ${index + 1}"

    private fun syncChannelNames(targetCount: Int) {
        while (channelNames.size < targetCount) {
            channelNames.add(defaultChannelLabel(channelNames.size))
        }
    }

    fun updateChannelCount(nextCount: Int) {
        val clamped = nextCount.coerceIn(1, maxChannelsForType())
        channelCount = clamped
        syncChannelNames(clamped)
    }

    fun updateChannelName(index: Int, value: String) {
        if (index in channelNames.indices && value.length <= MAX_CHANNEL_NAME_LENGTH) {
            channelNames[index] = value
        }
    }

    fun prefillFromDiscovery(found: DiscoveredTuyaDevice) {
        ip = found.ip
        deviceId = found.gwId
        protocol = TuyaProtocolVersion.fromCode(found.version)
        if (name.isBlank()) name = "Appareil ${found.ip.substringAfterLast('.')}"
    }

    fun selectType(newType: DeviceType) {
        type = newType
        channelCount = when (newType) {
            DeviceType.SMART_PLUG -> 1
            DeviceType.POWER_STRIP -> 4
            DeviceType.WALL_SWITCH -> 2
            DeviceType.ROLLER_SHUTTER -> 0
        }
        if (channelCount > 0) {
            syncChannelNames(channelCount)
        }
    }

    fun buildConfig(existing: DeviceConfig?): DeviceConfig? {
        if (name.isBlank()) {
            formError = "Veuillez saisir un nom d'appareil."
            return null
        }
        if (deviceId.isBlank()) {
            formError = "Le Device ID est requis."
            return null
        }
        formError = null
        val trimmedName = name.trim()
        val resolvedRoom = room.trim().ifBlank { FALLBACK_ROOM }
        val channels = if (type == DeviceType.ROLLER_SHUTTER) {
            emptyList()
        } else {
            val count = channelCount.coerceAtLeast(1)
            (0 until count).map { idx ->
                val customName = channelNames.getOrNull(idx)?.trim().orEmpty()
                    .ifBlank { defaultChannelLabel(idx) }
                val existingCh = existing?.channels?.getOrNull(idx)
                if (existingCh != null) {
                    existingCh.copy(name = customName)
                } else {
                    val dpId = idx + 1
                    ChannelConfig(dpId = dpId, name = customName, commandCode = "switch_$dpId")
                }
            }
        }
        val base = existing ?: DeviceConfig(
            id = UUID.randomUUID().toString(),
            name = trimmedName,
            room = resolvedRoom,
            type = type
        )
        val (openVal, closeVal, stopVal) = when (shutterPreset) {
            PRESET_NUMERIC -> Triple("1", "2", "3")
            PRESET_ON_OFF -> Triple("on", "off", SHUTTER_CMD_STOP)
            else -> Triple(SHUTTER_CMD_OPEN, SHUTTER_CMD_CLOSE, SHUTTER_CMD_STOP)
        }
        return base.copy(
            name = trimmedName,
            room = resolvedRoom,
            type = type,
            ip = ip.trim(),
            deviceId = deviceId.trim(),
            localKey = localKey.trim(),
            protocolVersion = protocol,
            channels = channels,
            shutterUseOnOff = (shutterPreset == PRESET_ON_OFF),
            shutterOpenValue = openVal,
            shutterCloseValue = closeVal,
            shutterStopValue = stopVal,
            shutterSupportsPosition = supportsPosition
        )
    }
}

@Composable
internal fun ScanWifiTab(
    discoveredDevices: List<DiscoveredTuyaDevice>,
    isScanning: Boolean,
    onStartScan: () -> Unit,
    onStopScan: () -> Unit,
    onSelectDiscovered: (DiscoveredTuyaDevice) -> Unit
) {
    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(VoltIcons.Radar, contentDescription = null, tint = VoltColors.AccentCyan, modifier = Modifier.size(22.dp))
                Spacer(Modifier.width(10.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text("Découverte Wi-Fi locale", style = MaterialTheme.typography.titleMedium)
                    Text(
                        text = "Écoute UDP 6666/6667 des appareils Smart Life sur votre réseau.",
                        fontSize = 12.sp,
                        color = VoltColors.TextSecondary
                    )
                }
            }
            Spacer(Modifier.height(14.dp))
            Button(
                onClick = { if (isScanning) onStopScan() else onStartScan() },
                colors = ButtonDefaults.buttonColors(
                    containerColor = if (isScanning) VoltColors.AccentCoral else VoltColors.AccentCyan,
                    contentColor = VoltColors.Background
                ),
                shape = VoltShapes.Card14,
                modifier = Modifier.fillMaxWidth()
            ) {
                if (isScanning) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 2.dp,
                        color = VoltColors.Background
                    )
                    Spacer(Modifier.width(8.dp))
                    Text("Arrêter le scan", fontWeight = FontWeight.Bold)
                } else {
                    Text("Scanner le Wi-Fi maintenant", fontWeight = FontWeight.Bold)
                }
            }
        }
    }

    if (discoveredDevices.isEmpty()) {
        Text(
            text = if (isScanning) "Recherche d'appareils Tuya sur le réseau local…" else "Aucun appareil détecté pour l'instant.",
            fontSize = 13.sp,
            color = VoltColors.TextSecondary
        )
        return
    }

    discoveredDevices.forEach { found ->
        Surface(
            onClick = { onSelectDiscovered(found) },
            shape = VoltShapes.Card16,
            color = VoltColors.SurfaceElevated,
            border = VoltBorders.Cyan40,
            modifier = Modifier.fillMaxWidth()
        ) {
            Row(
                modifier = Modifier.padding(14.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(found.ip, fontWeight = FontWeight.Bold, color = VoltColors.TextPrimary)
                    Text("ID: ${found.gwId} • v${found.version}", fontSize = 12.sp, color = VoltColors.TextSecondary)
                }
                Text("Sélectionner", fontSize = 12.sp, color = VoltColors.AccentCyan, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
internal fun ManualDeviceForm(
    form: ManualFormState,
    existingDevice: DeviceConfig?,
    onSave: (DeviceConfig) -> Unit
) {
    VoltTextField(value = form.name, onValueChange = { form.name = it }, label = "Nom (ex: Prise Salon)")
    VoltTextField(value = form.room, onValueChange = { form.room = it }, label = "Pièce (ex: Salon)")

    Text("Type d'appareil", fontSize = 13.sp, color = VoltColors.TextSecondary)
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        DeviceTypeLabels.forEach { (deviceType, label) ->
            val selected = form.type == deviceType
            Surface(
                onClick = { form.selectType(deviceType) },
                shape = VoltShapes.Card14,
                color = if (selected) VoltColors.Amber16 else VoltColors.Surface,
                border = if (selected) VoltBorders.Amber else VoltBorders.Default,
                modifier = Modifier.weight(1f)
            ) {
                Column(
                    modifier = Modifier.padding(vertical = 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(
                        imageVector = deviceType.icon(),
                        contentDescription = null,
                        tint = if (selected) VoltColors.AccentAmber else VoltColors.TextSecondary,
                        modifier = Modifier.size(20.dp)
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(label, fontSize = 11.sp, color = VoltColors.TextPrimary, maxLines = 1, softWrap = false)
                }
            }
        }
    }

    if (form.type == DeviceType.POWER_STRIP || form.type == DeviceType.WALL_SWITCH) {
        ChannelsConfigCard(form = form)
    }

    VoltTextField(value = form.ip, onValueChange = { form.ip = it }, label = "Adresse IP locale (optionnel — détection auto)")
    VoltTextField(value = form.deviceId, onValueChange = { form.deviceId = it }, label = "Device ID (gwId)")
    VoltTextField(value = form.localKey, onValueChange = { form.localKey = it }, label = "Local Key (optionnel si importé via Smart Life)")

    if (form.type == DeviceType.ROLLER_SHUTTER) {
        Text("Commandes du volet", fontSize = 13.sp, color = VoltColors.TextSecondary)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ShutterPresetOptions.forEach { (presetKey, label) ->
                SelectablePill(
                    label = label,
                    selected = form.shutterPreset == presetKey,
                    selectedTextColor = VoltColors.TextPrimary,
                    selectedBg = VoltColors.Cyan18,
                    selectedBorder = VoltBorders.Cyan,
                    unselectedTextColor = VoltColors.TextPrimary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Normal,
                    onClick = { form.shutterPreset = presetKey },
                    modifier = Modifier.weight(1f)
                )
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text("Supporte le pourcentage (%)", fontSize = 13.sp, color = VoltColors.TextSecondary)
            Switch(checked = form.supportsPosition, onCheckedChange = { form.supportsPosition = it })
        }
    }

    Text("Protocole Tuya", fontSize = 13.sp, color = VoltColors.TextSecondary)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TuyaProtocolVersion.entries.forEach { version ->
            SelectablePill(
                label = "v${version.code}",
                selected = form.protocol == version,
                selectedTextColor = VoltColors.TextPrimary,
                selectedBg = VoltColors.Cyan18,
                selectedBorder = VoltBorders.Cyan,
                unselectedTextColor = VoltColors.TextPrimary,
                fontWeight = FontWeight.Normal,
                softWrap = false,
                onClick = { form.protocol = version },
                modifier = Modifier.weight(1f)
            )
        }
    }

    form.formError?.let { Text(it, color = VoltColors.AccentCoral, fontSize = 12.sp) }

    AmberActionButton(
        label = "Enregistrer",
        onClick = { form.buildConfig(existingDevice)?.let(onSave) }
    )

    Surface(
        onClick = { form.showHelp = !form.showHelp },
        shape = VoltShapes.Card16,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(VoltIcons.HelpOutline, null, tint = VoltColors.AccentCyan, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    text = "Comment obtenir la Local Key ?",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = VoltColors.TextPrimary
                )
            }
            AnimatedVisibility(visible = form.showHelp) {
                Text(
                    text = "Utilisez l'onglet « Importer » (QR Code Smart Life / Tuya Smart) pour importer automatiquement vos appareils et leurs Local Keys sans saisie manuelle.",
                    fontSize = 12.sp,
                    color = VoltColors.TextSecondary,
                    modifier = Modifier.padding(top = 8.dp)
                )
            }
        }
    }
}

@Composable
private fun ChannelsConfigCard(form: ManualFormState) {
    val isStrip = form.type == DeviceType.POWER_STRIP
    val maxCount = form.maxChannelsForType()
    val title = if (isStrip) "Prises de la multiprise" else "Canaux de l'interrupteur"
    val itemPrefix = if (isStrip) "Prise" else "Canal"

    Surface(
        shape = VoltShapes.Card18,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = title,
                        style = MaterialTheme.typography.titleMedium,
                        fontSize = 14.sp
                    )
                    Text(
                        text = "Ajustez le nombre et personnalisez chaque nom",
                        fontSize = 11.5.sp,
                        color = VoltColors.TextSecondary
                    )
                }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    val canDec = form.channelCount > 1
                    val canInc = form.channelCount < maxCount
                    Surface(
                        onClick = { form.updateChannelCount(form.channelCount - 1) },
                        enabled = canDec,
                        shape = CircleShape,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Default,
                        modifier = Modifier.size(34.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = VoltIcons.Remove,
                                contentDescription = "Retirer une prise",
                                tint = if (canDec) VoltColors.TextPrimary else VoltColors.TextSecondary40,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                    }
                    Text(
                        text = "${form.channelCount}",
                        style = MaterialTheme.typography.titleMedium,
                        color = VoltColors.AccentAmber
                    )
                    Surface(
                        onClick = { form.updateChannelCount(form.channelCount + 1) },
                        enabled = canInc,
                        shape = CircleShape,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Default,
                        modifier = Modifier.size(34.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = VoltIcons.Add,
                                contentDescription = "Ajouter une prise",
                                tint = if (canInc) VoltColors.TextPrimary else VoltColors.TextSecondary40,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                    }
                }
            }

            if (isStrip || form.channelCount >= 2) {
                for (idx in 0 until form.channelCount) {
                    val currentValue = form.channelNames.getOrElse(idx) { "$itemPrefix ${idx + 1}" }
                    VoltTextField(
                        value = currentValue,
                        onValueChange = { form.updateChannelName(idx, it) },
                        label = "Nom — $itemPrefix ${idx + 1} (DP ${idx + 1})"
                    )
                }
            }
        }
    }
}
