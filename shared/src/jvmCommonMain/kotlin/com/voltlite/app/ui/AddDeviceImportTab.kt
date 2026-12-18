package com.voltlite.app.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import com.voltlite.app.platform.LocalVoltPlatform
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeImporter
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.protocol.TuyaCloudImporter
import com.voltlite.app.protocol.TuyaCloudRegion
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val QR_POLL_INTERVAL_MS = 1_500L
private const val QR_LOGIN_URI_PREFIX = "tuyaSmart--qrLogin?token="

private enum class ImportSource(val label: String) {
    QR_APP("QR Code (App)"),
    TUYA_IOT("Tuya IoT (API)")
}

@Composable
internal fun ImportDeviceTab(
    onImportSmartLifeDevices: suspend (SmartLifeTokenInfo, List<SmartLifeImportedDevice>) -> Unit,
    onImportTuyaCloudDevice: (ImportedTuyaDeviceInfo) -> Unit
) {
    var importSource by remember { mutableStateOf(ImportSource.QR_APP) }

    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        ImportSource.entries.forEach { src ->
            SelectablePill(
                label = src.label,
                selected = importSource == src,
                selectedTextColor = VoltColors.AccentCyan,
                selectedBg = VoltColors.Cyan16,
                selectedBorder = VoltBorders.Cyan,
                verticalPadding = 9.dp,
                onClick = { importSource = src },
                modifier = Modifier.weight(1f)
            )
        }
    }

    if (importSource == ImportSource.QR_APP) {
        SmartLifeQrImportCard(onImportSmartLifeDevices = onImportSmartLifeDevices)
    } else {
        TuyaIotImportCard(onImportTuyaCloudDevice = onImportTuyaCloudDevice)
    }
}

@Composable
private fun SmartLifeQrImportCard(
    onImportSmartLifeDevices: suspend (SmartLifeTokenInfo, List<SmartLifeImportedDevice>) -> Unit
) {
    val platform = LocalVoltPlatform.current
    val scope = rememberCoroutineScope()

    var selectedApp by remember { mutableStateOf(CompanionApp.SMART_LIFE) }
    var userPickedApp by remember { mutableStateOf(false) }
    var userCode by remember { mutableStateOf("") }
    var qrToken by remember { mutableStateOf<String?>(null) }
    var qrContent by remember { mutableStateOf<String?>(null) }
    var qrImageBitmap by remember { mutableStateOf<ImageBitmap?>(null) }
    var isSavingQr by remember { mutableStateOf(false) }
    var isGeneratingQr by remember { mutableStateOf(false) }
    var isImportingDevices by remember { mutableStateOf(false) }
    var statusText by remember { mutableStateOf<String?>(null) }
    var importSucceeded by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        val detected = platform.detectPreferredCompanionApp()
        if (!userPickedApp) selectedApp = detected
    }

    // Automatic login polling while a QR code token is active
    LaunchedEffect(qrToken) {
        val token = qrToken ?: return@LaunchedEffect
        while (true) {
            delay(QR_POLL_INTERVAL_MS)
            val pollRes = SmartLifeImporter.pollLoginResult(token, userCode)
            pollRes.exceptionOrNull()?.let { err -> statusText = "Vérification : ${err.message}" }
            val tokenInfo = pollRes.getOrNull() ?: continue
            qrToken = null
            isImportingDevices = true
            statusText = "Connexion réussie ! Importation de vos appareils…"
            scope.launch {
                SmartLifeImporter.fetchAllDevices(tokenInfo).onSuccess { list ->
                    if (list.isEmpty()) {
                        statusText = "Aucun appareil trouvé sur ce compte Smart Life."
                        isImportingDevices = false
                    } else {
                        importSucceeded = true
                        onImportSmartLifeDevices(tokenInfo, list)
                    }
                }.onFailure { err ->
                    statusText = "Erreur : ${err.message}"
                    isImportingDevices = false
                }
            }
            break
        }
    }

    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(VoltIcons.QrCode2, null, tint = VoltColors.AccentAmber, modifier = Modifier.size(24.dp))
                Spacer(Modifier.width(10.dp))
                Text("Importer depuis ${selectedApp.label}", style = MaterialTheme.typography.titleMedium)
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                CompanionApp.entries.forEach { app ->
                    SelectablePill(
                        label = app.label,
                        selected = selectedApp == app,
                        selectedTextColor = VoltColors.AccentAmber,
                        selectedBg = VoltColors.Amber18,
                        selectedBorder = VoltBorders.Amber,
                        unselectedBg = VoltColors.Background,
                        verticalPadding = 9.dp,
                        onClick = {
                            userPickedApp = true
                            selectedApp = app
                        },
                        modifier = Modifier.weight(1f)
                    )
                }
            }

            Text(
                text = "1. Ouvrez ${selectedApp.label} → Moi → ⚙ Paramètres → Compte et sécurité → Code utilisateur.\n2. Collez votre Code utilisateur ci-dessous et générez le QR Code.",
                fontSize = 12.sp,
                color = VoltColors.TextSecondary
            )

            if (!platform.isDesktop) {
                OutlinedButton(
                    onClick = {
                        if (!platform.openCompanionApp(selectedApp)) {
                            statusText = "L'application ${selectedApp.label} n'est pas détectée sur ce téléphone."
                        }
                    },
                    border = VoltBorders.Default,
                    shape = VoltShapes.Card12,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(VoltIcons.OpenInNew, null, tint = VoltColors.AccentCyan, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(8.dp))
                    Text("Ouvrir ${selectedApp.label}", color = VoltColors.TextPrimary, fontSize = 13.sp)
                }
            }

            VoltTextField(
                value = userCode,
                onValueChange = { userCode = it },
                label = "Code utilisateur ${selectedApp.label}"
            )

            AmberActionButton(
                label = if (isImportingDevices) "Importation en cours…" else "Générer le QR Code",
                loading = isGeneratingQr || isImportingDevices,
                enabled = !isGeneratingQr && !isImportingDevices && userCode.isNotBlank(),
                onClick = {
                    isGeneratingQr = true
                    statusText = null
                    scope.launch {
                        SmartLifeImporter.requestQrToken(userCode)
                            .onSuccess { token ->
                                qrToken = token
                                val content = "$QR_LOGIN_URI_PREFIX$token"
                                qrContent = content
                                qrImageBitmap = platform.generateQrImage(content)
                                statusText = if (platform.isDesktop) {
                                    "Scannez ce QR Code depuis ${selectedApp.label} sur votre téléphone…"
                                } else {
                                    "En attente de validation dans ${selectedApp.label}…"
                                }
                            }
                            .onFailure { err -> statusText = "Erreur : ${err.message}" }
                        isGeneratingQr = false
                    }
                }
            )

            val currentContent = qrContent
            val currentImg = qrImageBitmap
            if (currentContent != null && currentImg != null) {
                QrPreviewSection(
                    imageBitmap = currentImg,
                    appLabel = selectedApp.label,
                    isDesktop = platform.isDesktop,
                    isSaving = isSavingQr,
                    onSaveAndOpen = {
                        if (!isSavingQr) {
                            isSavingQr = true
                            scope.launch {
                                val ok = platform.saveQrAndOpenCompanionApp(currentContent, selectedApp)
                                if (platform.isDesktop) {
                                    statusText = if (ok) "QR enregistré dans ~/Pictures/VoltLite." else "Impossible d'enregistrer le QR."
                                } else if (!ok) {
                                    statusText = "QR enregistré. L'application ${selectedApp.label} n'est pas détectée."
                                }
                                isSavingQr = false
                            }
                        }
                    }
                )
            }

            statusText?.let { status ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (importSucceeded) {
                        Icon(VoltIcons.CheckCircle, null, tint = VoltColors.AccentEmerald, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                    }
                    Text(status, fontSize = 12.sp, color = VoltColors.AccentCyan)
                }
            }
        }
    }
}

@Composable
private fun QrPreviewSection(
    imageBitmap: ImageBitmap,
    appLabel: String,
    isDesktop: Boolean,
    isSaving: Boolean,
    onSaveAndOpen: () -> Unit
) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Surface(
            shape = VoltShapes.Card18,
            color = Color.White,
            modifier = Modifier.padding(vertical = 4.dp)
        ) {
            Image(
                bitmap = imageBitmap,
                contentDescription = "QR Code $appLabel",
                filterQuality = FilterQuality.None,
                modifier = Modifier
                    .size(210.dp)
                    .padding(12.dp)
            )
        }
        Spacer(Modifier.height(10.dp))
        Button(
            onClick = onSaveAndOpen,
            enabled = !isSaving,
            colors = ButtonDefaults.buttonColors(
                containerColor = VoltColors.AccentCyan,
                contentColor = VoltColors.Background
            ),
            shape = VoltShapes.Card12,
            modifier = Modifier.fillMaxWidth()
        ) {
            Text(
                if (isDesktop) "Enregistrer le QR (PNG)" else "Enregistrer le QR et ouvrir $appLabel",
                fontWeight = FontWeight.Bold,
                fontSize = 13.sp
            )
        }
        Spacer(Modifier.height(6.dp))
        Text(
            text = if (isDesktop) {
                "Dans $appLabel sur votre téléphone : appuyez sur « + » → « Scanner » et pointez vers ce QR Code."
            } else {
                "Dans $appLabel : appuyez sur « + » → « Scanner » → icône Galerie → sélectionnez le QR."
            },
            fontSize = 11.sp,
            color = VoltColors.TextSecondary
        )
    }
}

@Composable
private fun TuyaIotImportCard(onImportTuyaCloudDevice: (ImportedTuyaDeviceInfo) -> Unit) {
    val scope = rememberCoroutineScope()
    var region by remember { mutableStateOf(TuyaCloudRegion.EU) }
    var accessId by remember { mutableStateOf("") }
    var accessSecret by remember { mutableStateOf("") }
    var deviceId by remember { mutableStateOf("") }
    var errorMsg by remember { mutableStateOf<String?>(null) }
    var isFetching by remember { mutableStateOf(false) }

    Surface(
        shape = VoltShapes.Card20,
        color = VoltColors.Surface,
        border = VoltBorders.Default,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier.padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("Importer via Tuya IoT Platform", style = MaterialTheme.typography.titleMedium)
            Text(
                text = "Récupère le nom, la catégorie et la Local Key depuis iot.tuya.com.",
                fontSize = 12.sp,
                color = VoltColors.TextSecondary
            )

            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                TuyaCloudRegion.entries.forEach { reg ->
                    SelectablePill(
                        label = reg.name,
                        selected = region == reg,
                        selectedTextColor = VoltColors.AccentCyan,
                        selectedBg = VoltColors.Cyan18,
                        selectedBorder = VoltBorders.Cyan,
                        unselectedBg = VoltColors.Background,
                        shape = VoltShapes.Card10,
                        verticalPadding = 8.dp,
                        onClick = { region = reg },
                        modifier = Modifier.weight(1f)
                    )
                }
            }

            VoltTextField(value = accessId, onValueChange = { accessId = it }, label = "Access ID (Client ID)")
            VoltTextField(value = accessSecret, onValueChange = { accessSecret = it }, label = "Access Secret")
            VoltTextField(value = deviceId, onValueChange = { deviceId = it }, label = "Device ID")

            errorMsg?.let { Text(it, fontSize = 12.sp, color = VoltColors.AccentCoral) }

            AmberActionButton(
                label = "Importer depuis Tuya IoT",
                loading = isFetching,
                enabled = !isFetching && accessId.isNotBlank() && accessSecret.isNotBlank() && deviceId.isNotBlank(),
                onClick = {
                    isFetching = true
                    errorMsg = null
                    scope.launch {
                        TuyaCloudImporter.fetchDeviceInfo(
                            region = region,
                            accessId = accessId.trim(),
                            accessSecret = accessSecret.trim(),
                            deviceId = deviceId.trim()
                        ).onSuccess(onImportTuyaCloudDevice)
                            .onFailure { err -> errorMsg = "Erreur : ${err.message}" }
                        isFetching = false
                    }
                }
            )
        }
    }
}

@Composable
internal fun AmberActionButton(
    label: String,
    loading: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit
) {
    Button(
        onClick = onClick,
        enabled = enabled,
        colors = ButtonDefaults.buttonColors(
            containerColor = VoltColors.AccentAmber,
            contentColor = VoltColors.Background
        ),
        shape = VoltShapes.Card14,
        modifier = Modifier.fillMaxWidth()
    ) {
        if (loading) {
            CircularProgressIndicator(
                modifier = Modifier.size(16.dp),
                strokeWidth = 2.dp,
                color = VoltColors.Background
            )
            Spacer(Modifier.width(8.dp))
        }
        Text(text = label, fontWeight = FontWeight.Bold)
    }
}
