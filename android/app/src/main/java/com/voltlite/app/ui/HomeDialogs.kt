package com.voltlite.app.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.protocol.PhoneSyncSession
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes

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
    onStartPhoneSync: () -> Unit,
    onStopPhoneSync: () -> Unit,
    onExportJson: () -> String,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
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
                SyncStatusBanner(hasDevices = hasDevices, syncSession = syncSession)
                if (hasDevices) {
                    OutlinedButton(
                        onClick = {
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("VoltLite Config", onExportJson()))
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
private fun SyncStatusBanner(hasDevices: Boolean, syncSession: PhoneSyncSession?) {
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
                    text = "Ouvrez VoltLite sur votre PC et cliquez sur « Synchro Mobile » : la détection est automatique (aucun code à taper).",
                    fontSize = 12.sp,
                    color = VoltColors.TextSecondary
                )
                Text(
                    text = "Wi-Fi local : ${syncSession.ip}:${syncSession.port}",
                    fontSize = 11.sp,
                    color = VoltColors.TextSecondary75
                )
            }
        }
        else -> Text(
            text = "Démarrage du serveur Wi-Fi local…",
            fontSize = 13.sp,
            color = VoltColors.TextSecondary
        )
    }
}
