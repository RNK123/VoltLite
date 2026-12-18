package com.voltlite.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.update.AppReleaseInfo
import com.voltlite.app.update.UpdateState
import java.util.Locale

private val DialogShape = RoundedCornerShape(24.dp)
private val BoxShape = RoundedCornerShape(14.dp)
private val ButtonShape = RoundedCornerShape(12.dp)
private val PillShape = RoundedCornerShape(50)

@Composable
fun UpdateDialog(
    state: UpdateState,
    currentVersion: String,
    onDownload: (AppReleaseInfo) -> Unit,
    onInstall: () -> Unit,
    onSkipVersion: (String) -> Unit,
    onOpenGitHub: (AppReleaseInfo) -> Unit,
    onSaveGitHubToken: (String) -> Unit = {},
    onRetry: () -> Unit,
    onDismiss: () -> Unit,
) {
    if (state is UpdateState.Idle) return

    val release: AppReleaseInfo? = when (state) {
        is UpdateState.Available -> state.release
        is UpdateState.Downloading -> state.release
        is UpdateState.Verifying -> state.release
        is UpdateState.ReadyToInstall -> state.release
        is UpdateState.Error -> state.release
        else -> null
    }

    val title = when (state) {
        is UpdateState.Checking -> "Recherche de mise à jour"
        is UpdateState.UpToDate -> "VoltLite est à jour"
        is UpdateState.Available -> "Mise à jour disponible"
        is UpdateState.Downloading -> "Téléchargement…"
        is UpdateState.Verifying -> "Vérification…"
        is UpdateState.ReadyToInstall -> "Prêt à installer"
        is UpdateState.Installed -> "Mise à jour"
        is UpdateState.Error -> "Erreur de mise à jour"
        else -> "Mise à jour"
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(
            modifier = Modifier
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = DialogShape,
            color = VoltColors.Surface,
            border = BorderStroke(1.dp, VoltColors.Border),
            tonalElevation = 0.dp,
            shadowElevation = 0.dp,
        ) {
            Column(modifier = Modifier.fillMaxWidth().padding(22.dp)) {
                Text(
                    text = title,
                    color = VoltColors.TextPrimary,
                    fontSize = 19.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                if (release != null) {
                    Spacer(Modifier.height(10.dp))
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .clip(PillShape)
                                .background(VoltColors.Amber14)
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                        ) {
                            Text(
                                text = "v$currentVersion → v${release.version}",
                                color = VoltColors.AccentAmber,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        if (release.asset != null && release.asset.sizeBytes > 0L) {
                            Text(
                                text = formatMegabytes(release.asset.sizeBytes),
                                color = VoltColors.TextSecondary,
                                fontSize = 12.sp,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(14.dp))
                HorizontalDivider(color = VoltColors.Border)
                Spacer(Modifier.height(14.dp))

                when (state) {
                    is UpdateState.Checking -> {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            modifier = Modifier.padding(vertical = 8.dp),
                        ) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(22.dp),
                                color = VoltColors.AccentAmber,
                                strokeWidth = 2.5.dp,
                            )
                            Text(
                                text = "Recherche de mise à jour…",
                                color = VoltColors.TextSecondary,
                                fontSize = 14.sp,
                            )
                        }
                    }

                    is UpdateState.UpToDate -> {
                        InfoBanner(
                            text = "Vous utilisez déjà la dernière version disponible (v$currentVersion).",
                            background = VoltColors.Emerald14,
                            textColor = VoltColors.AccentEmerald,
                        )
                        Spacer(Modifier.height(16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End,
                        ) {
                            Button(
                                onClick = onDismiss,
                                shape = ButtonShape,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = VoltColors.AccentAmber,
                                    contentColor = VoltColors.Background,
                                ),
                            ) {
                                Text("Fermer", fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }

                    is UpdateState.Available -> {
                        ReleaseNotesBox(notes = state.release.releaseNotes)
                        if (state.release.asset == null) {
                            Spacer(Modifier.height(12.dp))
                            InfoBanner(
                                text = "Aucun fichier compatible trouvé pour cette plateforme.",
                                background = VoltColors.Amber14,
                                textColor = VoltColors.AccentAmber,
                            )
                        }
                        Spacer(Modifier.height(18.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            TextButton(onClick = { onSkipVersion(state.release.version) }) {
                                Text("Ignorer cette version", color = VoltColors.TextSecondary, fontSize = 13.sp)
                            }
                            Spacer(Modifier.width(4.dp))
                            TextButton(onClick = onDismiss) {
                                Text("Plus tard", color = VoltColors.TextSecondary, fontSize = 13.sp)
                            }
                        }
                        Spacer(Modifier.height(8.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            OutlinedButton(
                                onClick = { onOpenGitHub(state.release) },
                                modifier = Modifier.weight(1f),
                                shape = ButtonShape,
                                border = BorderStroke(1.dp, VoltColors.Border),
                            ) {
                                Text("Ouvrir sur GitHub", color = VoltColors.TextPrimary, fontSize = 13.sp)
                            }
                            if (state.release.asset != null) {
                                Button(
                                    onClick = { onDownload(state.release) },
                                    modifier = Modifier.weight(1f),
                                    shape = ButtonShape,
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = VoltColors.AccentAmber,
                                        contentColor = VoltColors.Background,
                                    ),
                                ) {
                                    Text("Télécharger", fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                                }
                            }
                        }
                    }

                    is UpdateState.Downloading -> {
                        val clamped = state.progress.coerceIn(0f, 1f)
                        val percent = (clamped * 100f).toInt()
                        LinearProgressIndicator(
                            progress = { clamped },
                            modifier = Modifier.fillMaxWidth().height(8.dp).clip(PillShape),
                            color = VoltColors.AccentAmber,
                            trackColor = VoltColors.SurfaceElevated,
                        )
                        Spacer(Modifier.height(10.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = "$percent %",
                                color = VoltColors.TextPrimary,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                            )
                            Text(
                                text = if (state.totalBytes > 0L) {
                                    "${formatMegabytes(state.downloadedBytes)} / ${formatMegabytes(state.totalBytes)}"
                                } else {
                                    formatMegabytes(state.downloadedBytes)
                                },
                                color = VoltColors.TextSecondary,
                                fontSize = 13.sp,
                            )
                        }
                        Spacer(Modifier.height(16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End,
                        ) {
                            TextButton(onClick = onDismiss) {
                                Text("Annuler", color = VoltColors.TextSecondary)
                            }
                        }
                    }

                    is UpdateState.Verifying -> {
                        LinearProgressIndicator(
                            modifier = Modifier.fillMaxWidth().height(8.dp).clip(PillShape),
                            color = VoltColors.AccentCyan,
                            trackColor = VoltColors.SurfaceElevated,
                        )
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = "Vérification de l'intégrité SHA-256…",
                            color = VoltColors.TextSecondary,
                            fontSize = 13.sp,
                        )
                    }

                    is UpdateState.ReadyToInstall -> {
                        InfoBanner(
                            text = "Téléchargement vérifié. Prêt pour l'installation de VoltLite v${state.release.version}.",
                            background = VoltColors.Emerald14,
                            textColor = VoltColors.AccentEmerald,
                        )
                        if (!state.statusNote.isNullOrBlank()) {
                            Spacer(Modifier.height(10.dp))
                            InfoBanner(
                                text = state.statusNote,
                                background = VoltColors.Amber14,
                                textColor = VoltColors.AccentAmber,
                            )
                        }
                        Spacer(Modifier.height(18.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            OutlinedButton(
                                onClick = onDismiss,
                                modifier = Modifier.weight(1f),
                                shape = ButtonShape,
                                border = BorderStroke(1.dp, VoltColors.Border),
                            ) {
                                Text("Plus tard", color = VoltColors.TextPrimary)
                            }
                            Button(
                                onClick = onInstall,
                                modifier = Modifier.weight(1f),
                                shape = ButtonShape,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = VoltColors.AccentEmerald,
                                    contentColor = VoltColors.Background,
                                ),
                            ) {
                                Text("Installer", fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }

                    is UpdateState.Installed -> {
                        InfoBanner(
                            text = state.message,
                            background = VoltColors.Emerald14,
                            textColor = VoltColors.AccentEmerald,
                        )
                        Spacer(Modifier.height(16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End,
                        ) {
                            Button(
                                onClick = onDismiss,
                                shape = ButtonShape,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = VoltColors.AccentAmber,
                                    contentColor = VoltColors.Background,
                                ),
                            ) {
                                Text("Fermer", fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }

                    is UpdateState.Error -> {
                        var tokenInput by remember { mutableStateOf("") }
                        InfoBanner(
                            text = state.message,
                            background = VoltColors.Coral14,
                            textColor = VoltColors.AccentCoral,
                        )
                        if (state.requiresAuth) {
                            Spacer(Modifier.height(12.dp))
                            OutlinedTextField(
                                value = tokenInput,
                                onValueChange = { tokenInput = it },
                                label = { Text("Jeton GitHub (ghp_… ou github_pat_…)", fontSize = 11.5.sp) },
                                singleLine = true,
                                visualTransformation = PasswordVisualTransformation(),
                                shape = ButtonShape,
                                colors = OutlinedTextFieldDefaults.colors(
                                    focusedBorderColor = VoltColors.AccentAmber,
                                    unfocusedBorderColor = VoltColors.Border,
                                    focusedTextColor = VoltColors.TextPrimary,
                                    unfocusedTextColor = VoltColors.TextPrimary,
                                    focusedLabelColor = VoltColors.AccentAmber,
                                    unfocusedLabelColor = VoltColors.TextSecondary,
                                ),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        Spacer(Modifier.height(16.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                        ) {
                            TextButton(onClick = onDismiss) {
                                Text("Fermer", color = VoltColors.TextSecondary)
                            }
                            if (state.release != null) {
                                OutlinedButton(
                                    onClick = { onOpenGitHub(state.release) },
                                    shape = ButtonShape,
                                    border = BorderStroke(1.dp, VoltColors.Border),
                                ) {
                                    Text("Ouvrir sur GitHub", color = VoltColors.TextPrimary, fontSize = 13.sp)
                                }
                            }
                            Button(
                                onClick = {
                                    if (state.requiresAuth && tokenInput.isNotBlank()) {
                                        onSaveGitHubToken(tokenInput)
                                    } else {
                                        onRetry()
                                    }
                                },
                                shape = ButtonShape,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = VoltColors.AccentAmber,
                                    contentColor = VoltColors.Background,
                                ),
                            ) {
                                Text(
                                    text = if (state.requiresAuth && tokenInput.isNotBlank()) "Valider" else "Réessayer",
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }
                    }

                    else -> Unit
                }
            }
        }
    }
}

@Composable
private fun ReleaseNotesBox(notes: String) {
    val content = notes.trim().ifEmpty { "Aucune note de version fournie." }
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 220.dp)
            .clip(BoxShape)
            .background(VoltColors.SurfaceElevated)
            .padding(14.dp)
            .verticalScroll(rememberScrollState()),
    ) {
        Text(
            text = content,
            color = VoltColors.TextSecondary,
            fontSize = 13.sp,
            lineHeight = 19.sp,
        )
    }
}

@Composable
private fun InfoBanner(
    text: String,
    background: androidx.compose.ui.graphics.Color,
    textColor: androidx.compose.ui.graphics.Color,
) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(BoxShape)
            .background(background)
            .padding(14.dp),
    ) {
        Text(
            text = text,
            color = textColor,
            fontSize = 13.sp,
            lineHeight = 19.sp,
        )
    }
}

private fun formatMegabytes(bytes: Long): String {
    val mb = bytes.toDouble() / (1024.0 * 1024.0)
    return String.format(Locale.FRANCE, "%.1f Mo", mb)
}
