package com.voltlite.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.platform.LocalVoltPlatform
import com.voltlite.app.protocol.PhoneSyncClientState
import com.voltlite.app.protocol.PhoneSyncPeer
import com.voltlite.app.protocol.PhoneSyncSession
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes

internal const val MAX_CHANNEL_NAME_LENGTH = 24

private val ChannelNameSuggestionsRow1 = listOf("TV", "PC", "Lampe", "Chargeur")
private val ChannelNameSuggestionsRow2 = listOf("Box", "Écran", "Console", "Audio")

@Composable
internal fun RenameChannelDialog(
    currentName: String,
    channelDpId: Int,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit
) {
    var name by remember(currentName, channelDpId) { mutableStateOf(currentName) }
    val trimmed = name.trim()
    val isValid = trimmed.isNotEmpty() && trimmed.length <= MAX_CHANNEL_NAME_LENGTH
    val submit = {
        if (isValid) {
            onConfirm(trimmed)
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = VoltColors.Surface,
        shape = VoltShapes.Card22,
        title = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    imageVector = VoltIcons.Edit,
                    contentDescription = null,
                    tint = VoltColors.AccentAmber,
                    modifier = Modifier.size(20.dp)
                )
                Spacer(Modifier.width(10.dp))
                Column {
                    Text(
                        text = "Renommer la prise",
                        color = VoltColors.TextPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 17.sp
                    )
                    Text(
                        text = "Canal DP $channelDpId",
                        color = VoltColors.TextSecondary,
                        fontSize = 12.sp
                    )
                }
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { next ->
                        if (next.length <= MAX_CHANNEL_NAME_LENGTH) {
                            name = next
                        }
                    },
                    label = { Text("Nom de la prise", fontSize = 12.sp) },
                    placeholder = { Text("Ex : TV, Lampe, PC…", fontSize = 13.sp, color = VoltColors.TextSecondary70) },
                    singleLine = true,
                    isError = name.isNotEmpty() && !isValid,
                    supportingText = {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Text(
                                text = if (trimmed.isEmpty()) "Nom requis" else "Appuyez sur Entrée pour valider",
                                fontSize = 11.sp,
                                color = if (trimmed.isEmpty()) VoltColors.AccentCoral else VoltColors.TextSecondary70
                            )
                            Text(
                                text = "${name.length}/$MAX_CHANNEL_NAME_LENGTH",
                                fontSize = 11.sp,
                                color = VoltColors.TextSecondary70
                            )
                        }
                    },
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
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

                Text(
                    text = "Suggestions rapides",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    color = VoltColors.TextSecondary
                )

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SuggestionChipRow(
                        suggestions = ChannelNameSuggestionsRow1,
                        selectedName = trimmed,
                        onSelect = { name = it }
                    )
                    SuggestionChipRow(
                        suggestions = ChannelNameSuggestionsRow2,
                        selectedName = trimmed,
                        onSelect = { name = it }
                    )
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Annuler", color = VoltColors.TextSecondary)
            }
        },
        confirmButton = {
            TextButton(
                onClick = submit,
                enabled = isValid
            ) {
                Text(
                    text = "Enregistrer",
                    color = if (isValid) VoltColors.AccentAmber else VoltColors.TextSecondary40,
                    fontWeight = FontWeight.Bold
                )
            }
        }
    )
}

@Composable
private fun SuggestionChipRow(
    suggestions: List<String>,
    selectedName: String,
    onSelect: (String) -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        suggestions.forEach { label ->
            val selected = selectedName.equals(label, ignoreCase = true)
            SelectablePill(
                label = label,
                selected = selected,
                selectedTextColor = VoltColors.AccentAmber,
                selectedBg = VoltColors.Amber18,
                selectedBorder = VoltBorders.Amber50,
                unselectedBg = VoltColors.SurfaceElevated,
                unselectedTextColor = VoltColors.TextPrimary92,
                shape = VoltShapes.Pill,
                verticalPadding = 7.dp,
                horizontalPadding = 4.dp,
                fontSize = 11.5.sp,
                softWrap = false,
                onClick = { onSelect(label) },
                modifier = Modifier.weight(1f)
            )
        }
    }
}

@Composable
internal fun PrivacyDialog(
    localOnlyMode: Boolean,
    hasCloudToken: Boolean,
    onToggleLocalOnly: (Boolean) -> Unit,
    onClearCloudToken: () -> Unit,
    onRescanLan: () -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = VoltColors.Surface,
        title = {
            Text(
                text = "Confidentialité & Mode Local",
                color = VoltColors.TextPrimary,
                fontWeight = FontWeight.Bold
            )
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Column(modifier = Modifier.weight(1f).padding(end = 12.dp)) {
                        Text(
                            text = "Mode 100 % Local (Zéro Cloud)",
                            color = VoltColors.TextPrimary,
                            fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = "Coupe tout appel aux serveurs Tuya / Smart Life. Contrôle uniquement sur votre Wi-Fi local (TCP 6668).",
                            color = VoltColors.TextSecondary,
                            fontSize = 12.sp
                        )
                    }
                    Switch(
                        checked = localOnlyMode,
                        onCheckedChange = onToggleLocalOnly,
                        colors = voltSwitchColors(checkedTrackColor = VoltColors.AccentEmerald)
                    )
                }

                if (hasCloudToken) {
                    OutlinedButton(
                        onClick = onClearCloudToken,
                        modifier = Modifier.fillMaxWidth(),
                        border = VoltBorders.Coral60,
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.AccentCoral)
                    ) {
                        Text("Supprimer le jeton Cloud", fontSize = 13.sp)
                    }
                } else {
                    Text(
                        text = "Aucun jeton Cloud enregistré",
                        color = VoltColors.AccentEmerald,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium
                    )
                }

                OutlinedButton(
                    onClick = {
                        onRescanLan()
                        onDismiss()
                    },
                    modifier = Modifier.fillMaxWidth(),
                    border = VoltBorders.Default,
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.TextPrimary)
                ) {
                    Text("Vérifier les IP locales (LAN)", fontSize = 13.sp)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text("Fermer", color = VoltColors.AccentAmber)
            }
        }
    )
}

@Composable
internal fun SyncDialog(
    hasDevices: Boolean,
    syncSession: PhoneSyncSession?,
    syncError: String? = null,
    onStartPhoneSync: () -> Unit,
    onStopPhoneSync: () -> Unit,
    onExportJson: () -> String,
    clientState: PhoneSyncClientState = PhoneSyncClientState.Idle,
    onDiscoverPhones: () -> Unit = {},
    onProbePhone: (String) -> Unit = {},
    onSyncFromPhone: (PhoneSyncPeer) -> Unit = {},
    onImportJson: (String) -> Unit = {},
    onResetClient: () -> Unit = {},
    onDismiss: () -> Unit
) {
    val platform = LocalVoltPlatform.current
    if (platform.isDesktop) {
        DesktopSyncDialog(
            hasDevices = hasDevices,
            clientState = clientState,
            onDiscoverPhones = onDiscoverPhones,
            onProbePhone = onProbePhone,
            onSyncFromPhone = onSyncFromPhone,
            onImportJson = onImportJson,
            onExportJson = onExportJson,
            onResetClient = onResetClient,
            onDismiss = onDismiss
        )
        return
    }
    if (hasDevices) {
        DisposableEffect(Unit) {
            onStartPhoneSync()
            onDispose { onStopPhoneSync() }
        }
    }
    var copiedMsg by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = VoltColors.Surface,
        titleContentColor = VoltColors.TextPrimary,
        textContentColor = VoltColors.TextSecondary,
        title = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    imageVector = VoltIcons.Sync,
                    contentDescription = null,
                    tint = VoltColors.AccentAmber,
                    modifier = Modifier.size(22.dp)
                )
                Spacer(Modifier.width(10.dp))
                Text("Synchro VoltLite PC", fontWeight = FontWeight.Bold, fontSize = 18.sp)
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                SyncStatusBanner(
                    hasDevices = hasDevices,
                    syncSession = syncSession,
                    syncError = syncError,
                    onRetry = onStartPhoneSync
                )
                if (hasDevices) {
                    OutlinedButton(
                        onClick = {
                            platform.copyToClipboard("VoltLite Config", onExportJson())
                            copiedMsg = true
                        },
                        modifier = Modifier.fillMaxWidth(),
                        border = VoltBorders.Default,
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.TextPrimary)
                    ) {
                        Text("Copier la config (JSON)", fontSize = 12.sp)
                    }
                    if (copiedMsg) {
                        Text("Config JSON copiée !", fontSize = 11.sp, color = VoltColors.AccentCyan)
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text("Fermer", color = VoltColors.AccentAmber)
            }
        }
    )
}

@Composable
private fun SyncStatusBanner(
    hasDevices: Boolean,
    syncSession: PhoneSyncSession?,
    syncError: String?,
    onRetry: () -> Unit
) {
    when {
        !hasDevices -> Text(
            text = "Ajoutez d'abord au moins un appareil sur votre téléphone avant de synchroniser.",
            fontSize = 13.sp,
            color = VoltColors.TextSecondary
        )
        syncSession?.synced == true -> Surface(
            shape = VoltShapes.Card14,
            color = VoltColors.Emerald14,
            border = VoltBorders.Emerald50,
            modifier = Modifier.fillMaxWidth()
        ) {
            Text(
                text = "Synchronisé avec VoltLite PC !",
                modifier = Modifier.padding(14.dp),
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
                color = VoltColors.AccentEmerald
            )
        }
        syncSession != null -> Surface(
            shape = VoltShapes.Card14,
            color = VoltColors.SurfaceElevated,
            border = VoltBorders.Amber50,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(
                modifier = Modifier.padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text(
                    text = "Prêt pour VoltLite PC",
                    fontSize = 14.sp,
                    fontWeight = FontWeight.Bold,
                    color = VoltColors.AccentAmber
                )
                Text(
                    text = "Ouvrez VoltLite sur votre PC puis Menu ⋮ → « Synchro Téléphone » : la détection est automatique (aucun code à taper).",
                    fontSize = 12.sp,
                    color = VoltColors.TextSecondary
                )
                Text(
                    text = "Wi-Fi local : ${syncSession.ip}:${syncSession.port}",
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = VoltColors.TextPrimary92
                )
            }
        }
        syncError != null -> Surface(
            shape = VoltShapes.Card14,
            color = VoltColors.SurfaceElevated,
            border = VoltBorders.Coral60,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(
                modifier = Modifier.padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text(
                    text = syncError,
                    fontSize = 12.5.sp,
                    color = VoltColors.AccentCoral
                )
                OutlinedButton(
                    onClick = onRetry,
                    modifier = Modifier.fillMaxWidth(),
                    border = VoltBorders.Amber50,
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.AccentAmber)
                ) {
                    Text("Réessayer", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        else -> Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            CircularProgressIndicator(
                modifier = Modifier.size(16.dp),
                strokeWidth = 2.dp,
                color = VoltColors.AccentAmber
            )
            Text(
                text = "Démarrage du serveur Wi-Fi local…",
                fontSize = 13.sp,
                color = VoltColors.TextSecondary
            )
        }
    }
}

@Composable
private fun DesktopSyncDialog(
    hasDevices: Boolean,
    clientState: PhoneSyncClientState,
    onDiscoverPhones: () -> Unit,
    onProbePhone: (String) -> Unit,
    onSyncFromPhone: (PhoneSyncPeer) -> Unit,
    onImportJson: (String) -> Unit,
    onExportJson: () -> String,
    onResetClient: () -> Unit,
    onDismiss: () -> Unit
) {
    val platform = LocalVoltPlatform.current
    var manualAddress by remember { mutableStateOf("") }
    var showJsonImport by remember { mutableStateOf(false) }
    var jsonInput by remember { mutableStateOf("") }
    var copiedMsg by remember { mutableStateOf(false) }

    DisposableEffect(Unit) {
        onDiscoverPhones()
        onDispose { onResetClient() }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = VoltColors.Surface,
        shape = VoltShapes.Card22,
        titleContentColor = VoltColors.TextPrimary,
        textContentColor = VoltColors.TextSecondary,
        title = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    imageVector = VoltIcons.Sync,
                    contentDescription = null,
                    tint = VoltColors.AccentAmber,
                    modifier = Modifier.size(22.dp)
                )
                Spacer(Modifier.width(10.dp))
                Text("Synchro Téléphone", fontWeight = FontWeight.Bold, fontSize = 18.sp)
            }
        },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    text = "Sur votre téléphone, ouvrez VoltLite → Menu ⋮ → Synchro Téléphone (même réseau Wi-Fi, sans VPN bloquant le LAN).",
                    fontSize = 12.5.sp,
                    color = VoltColors.TextSecondary
                )

                when (clientState) {
                    PhoneSyncClientState.Idle,
                    PhoneSyncClientState.Searching -> Surface(
                        shape = VoltShapes.Card14,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Default,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(18.dp),
                                strokeWidth = 2.dp,
                                color = VoltColors.AccentAmber
                            )
                            Text(
                                text = "Recherche du téléphone sur le Wi-Fi local…",
                                fontSize = 13.sp,
                                color = VoltColors.TextPrimary
                            )
                        }
                    }

                    is PhoneSyncClientState.Found -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        clientState.peers.forEach { peer ->
                            Surface(
                                shape = VoltShapes.Card14,
                                color = VoltColors.SurfaceElevated,
                                border = VoltBorders.Amber50,
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Column(
                                    modifier = Modifier.padding(14.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp)
                                ) {
                                    Text(
                                        text = "Téléphone détecté (${peer.ip}:${peer.port})",
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = VoltColors.AccentAmber
                                    )
                                    val preview = if (peer.names.isEmpty()) {
                                        "${peer.deviceCount} appareil(s)"
                                    } else {
                                        "${peer.deviceCount} appareil(s) : ${peer.names.take(4).joinToString(", ")}" +
                                            if (peer.names.size > 4) "…" else ""
                                    }
                                    Text(
                                        text = preview,
                                        fontSize = 12.sp,
                                        color = VoltColors.TextSecondary
                                    )
                                    Button(
                                        onClick = { onSyncFromPhone(peer) },
                                        modifier = Modifier.fillMaxWidth(),
                                        colors = ButtonDefaults.buttonColors(
                                            containerColor = VoltColors.AccentAmber,
                                            contentColor = VoltColors.Background
                                        ),
                                        shape = VoltShapes.Card12
                                    ) {
                                        Text(
                                            text = "Importer (${peer.deviceCount})",
                                            fontWeight = FontWeight.Bold,
                                            fontSize = 13.sp
                                        )
                                    }
                                }
                            }
                        }
                    }

                    is PhoneSyncClientState.Syncing -> Surface(
                        shape = VoltShapes.Card14,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Amber50,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(18.dp),
                                strokeWidth = 2.dp,
                                color = VoltColors.AccentAmber
                            )
                            Text(
                                text = "Importation depuis ${clientState.peer.ip}…",
                                fontSize = 13.sp,
                                color = VoltColors.TextPrimary
                            )
                        }
                    }

                    is PhoneSyncClientState.Synced -> Surface(
                        shape = VoltShapes.Card14,
                        color = VoltColors.Emerald14,
                        border = VoltBorders.Emerald50,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        val plural = if (clientState.importedCount > 1) "s" else ""
                        Text(
                            text = "${clientState.importedCount} appareil$plural synchronisé$plural avec succès !",
                            modifier = Modifier.padding(14.dp),
                            fontSize = 13.5.sp,
                            fontWeight = FontWeight.Bold,
                            color = VoltColors.AccentEmerald
                        )
                    }

                    PhoneSyncClientState.NotFound -> Surface(
                        shape = VoltShapes.Card14,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Default,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Column(
                            modifier = Modifier.padding(12.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            Text(
                                text = "Aucun téléphone détecté automatiquement",
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = VoltColors.TextPrimary
                            )
                            Text(
                                text = "Vérifiez que la fenêtre Synchro est ouverte sur le téléphone (même Wi-Fi, VPN désactivé ou accès LAN autorisé), ou saisissez l'adresse IP:port affichée dessus.",
                                fontSize = 12.sp,
                                color = VoltColors.TextSecondary
                            )
                        }
                    }

                    is PhoneSyncClientState.Error -> Surface(
                        shape = VoltShapes.Card14,
                        color = VoltColors.SurfaceElevated,
                        border = VoltBorders.Coral60,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            text = clientState.message,
                            modifier = Modifier.padding(12.dp),
                            fontSize = 12.5.sp,
                            color = VoltColors.AccentCoral
                        )
                    }
                }

                if (clientState !is PhoneSyncClientState.Searching && clientState !is PhoneSyncClientState.Syncing) {
                    OutlinedButton(
                        onClick = onDiscoverPhones,
                        modifier = Modifier.fillMaxWidth(),
                        border = VoltBorders.Default,
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.TextPrimary)
                    ) {
                        Text("Relancer la recherche Wi-Fi", fontSize = 12.5.sp)
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        OutlinedTextField(
                            value = manualAddress,
                            onValueChange = { manualAddress = it },
                            label = { Text("IP:port du téléphone", fontSize = 11.5.sp) },
                            placeholder = { Text("192.168.1.42:47832", fontSize = 12.sp, color = VoltColors.TextSecondary70) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                            keyboardActions = KeyboardActions(
                                onDone = { if (manualAddress.isNotBlank()) onProbePhone(manualAddress) }
                            ),
                            shape = VoltShapes.Card12,
                            colors = OutlinedTextFieldDefaults.colors(
                                focusedBorderColor = VoltColors.AccentAmber,
                                unfocusedBorderColor = VoltColors.Border,
                                focusedTextColor = VoltColors.TextPrimary,
                                unfocusedTextColor = VoltColors.TextPrimary,
                                focusedLabelColor = VoltColors.AccentAmber,
                                unfocusedLabelColor = VoltColors.TextSecondary
                            ),
                            modifier = Modifier.weight(1f)
                        )
                        OutlinedButton(
                            onClick = { if (manualAddress.isNotBlank()) onProbePhone(manualAddress) },
                            enabled = manualAddress.isNotBlank(),
                            border = VoltBorders.Amber50,
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.AccentAmber)
                        ) {
                            Text("OK", fontSize = 12.5.sp, fontWeight = FontWeight.Bold)
                        }
                    }

                    TextButton(
                        onClick = { showJsonImport = !showJsonImport },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            text = if (showJsonImport) "Masquer l'import JSON manuel" else "Ou coller la config JSON…",
                            fontSize = 12.sp,
                            color = VoltColors.TextSecondary
                        )
                    }

                    if (showJsonImport) {
                        OutlinedTextField(
                            value = jsonInput,
                            onValueChange = { jsonInput = it },
                            label = { Text("JSON copié depuis le téléphone", fontSize = 11.5.sp) },
                            minLines = 2,
                            maxLines = 4,
                            shape = VoltShapes.Card12,
                            colors = OutlinedTextFieldDefaults.colors(
                                focusedBorderColor = VoltColors.AccentAmber,
                                unfocusedBorderColor = VoltColors.Border,
                                focusedTextColor = VoltColors.TextPrimary,
                                unfocusedTextColor = VoltColors.TextPrimary
                            ),
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedButton(
                            onClick = { if (jsonInput.isNotBlank()) onImportJson(jsonInput) },
                            enabled = jsonInput.isNotBlank(),
                            modifier = Modifier.fillMaxWidth(),
                            border = VoltBorders.Amber50,
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.AccentAmber)
                        ) {
                            Text("Importer le JSON", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }

                    if (hasDevices) {
                        OutlinedButton(
                            onClick = {
                                platform.copyToClipboard("VoltLite Config", onExportJson())
                                copiedMsg = true
                            },
                            modifier = Modifier.fillMaxWidth(),
                            border = VoltBorders.Default,
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = VoltColors.TextSecondary)
                        ) {
                            Text(
                                text = if (copiedMsg) "Config JSON copiée !" else "Copier la config PC (JSON)",
                                fontSize = 12.sp
                            )
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) {
                Text("Fermer", color = VoltColors.AccentAmber)
            }
        }
    )
}
