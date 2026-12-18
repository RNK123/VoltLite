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
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.platform.LocalVoltPlatform
import com.voltlite.app.protocol.PairingMode
import com.voltlite.app.protocol.PairingPhase
import com.voltlite.app.protocol.PairingState
import com.voltlite.app.protocol.ProvisioningRequest
import com.voltlite.app.protocol.SmartLifeHome
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeImporter
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.protocol.TuyaWifiProvisioner
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private const val AP_HOTSPOT_POLL_MS = 2_000L

@Composable
fun AddDevicePairTab(
    smartLifeToken: SmartLifeTokenInfo?,
    existingDeviceIds: Set<String>,
    onNeedSmartLifeLogin: () -> Unit,
    onPairedSmartLifeDevice: suspend (SmartLifeTokenInfo, SmartLifeImportedDevice, String, String, DeviceType, List<ChannelConfig>) -> Unit,
    onPairedLocalDevice: (DiscoveredTuyaDevice, String, String, DeviceType, List<ChannelConfig>) -> Unit,
    modifier: Modifier = Modifier
) {
    val platform = LocalVoltPlatform.current
    val scope = rememberCoroutineScope()

    var mode by remember { mutableStateOf(PairingMode.AP) }
    var homes by remember { mutableStateOf<List<SmartLifeHome>>(emptyList()) }
    var selectedHomeId by remember { mutableStateOf<Long?>(null) }
    var isLoadingHomes by remember { mutableStateOf(false) }

    var showManualToken by remember { mutableStateOf(false) }
    var manualToken by remember { mutableStateOf("") }

    var ssid by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var showPassword by remember { mutableStateOf(false) }

    var liveApGateway by remember { mutableStateOf<String?>(null) }
    var pairingState by remember { mutableStateOf(PairingState(mode = PairingMode.AP)) }
    var pairingJob by remember { mutableStateOf<Job?>(null) }

    val isRunning = pairingState.phase != PairingPhase.IDLE &&
        pairingState.phase != PairingPhase.SUCCESS &&
        pairingState.phase != PairingPhase.ERROR

    DisposableEffect(Unit) {
        onDispose {
            pairingJob?.cancel()
            pairingJob = null
        }
    }

    LaunchedEffect(Unit) {
        if (ssid.isBlank()) {
            val hint = withContext(Dispatchers.IO) { TuyaWifiProvisioner.detectCurrentSsidHint() }
            if (!hint.isNullOrBlank() && ssid.isBlank()) {
                ssid = hint
            }
        }
    }

    LaunchedEffect(smartLifeToken) {
        if (smartLifeToken == null) {
            homes = emptyList()
            selectedHomeId = null
            return@LaunchedEffect
        }
        isLoadingHomes = true
        val fetched = runCatching { SmartLifeImporter.fetchHomes(smartLifeToken) }.getOrDefault(emptyList())
        homes = fetched
        if (selectedHomeId == null || fetched.none { it.homeId == selectedHomeId }) {
            selectedHomeId = fetched.firstOrNull()?.homeId
        }
        isLoadingHomes = false
    }

    LaunchedEffect(mode, isRunning) {
        if (mode != PairingMode.AP) {
            liveApGateway = null
            return@LaunchedEffect
        }
        while (true) {
            liveApGateway = withContext(Dispatchers.IO) {
                TuyaWifiProvisioner.detectDeviceApGateway()
            }
            delay(AP_HOTSPOT_POLL_MS)
        }
    }

    fun startProvisioning() {
        pairingJob?.cancel()
        val request = ProvisioningRequest(
            mode = mode,
            ssid = ssid.trim(),
            password = password,
            smartLifeToken = smartLifeToken,
            homeId = selectedHomeId,
            manualToken = manualToken.trim().takeIf { it.isNotEmpty() },
            existingDeviceIds = existingDeviceIds
        )
        pairingJob = scope.launch {
            try {
                TuyaWifiProvisioner.provision(
                    request = request,
                    acquireMulticastLock = { platform.acquireMulticastLock() }
                ).collect { state ->
                    pairingState = state
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (e: Exception) {
                pairingState = PairingState(
                    mode = mode,
                    phase = PairingPhase.ERROR,
                    errorMessage = e.message ?: "Une erreur inattendue est survenue lors de l'appairage."
                )
            }
        }
    }

    fun cancelProvisioning() {
        pairingJob?.cancel()
        pairingJob = null
        pairingState = PairingState(mode = mode, phase = PairingPhase.IDLE)
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        val pairedResult = pairingState.result
        if (pairingState.phase == PairingPhase.SUCCESS && pairedResult != null) {
            PostPairingConfigCard(
                result = pairedResult,
                smartLifeToken = smartLifeToken,
                onPairedSmartLifeDevice = onPairedSmartLifeDevice,
                onPairedLocalDevice = onPairedLocalDevice,
                onPairAnother = { cancelProvisioning() }
            )
            return@Column
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            SelectablePill(
                label = "Mode AP (Recommandé)",
                selected = mode == PairingMode.AP,
                selectedTextColor = VoltColors.AccentAmber,
                selectedBg = VoltColors.Amber18,
                selectedBorder = VoltBorders.Amber,
                verticalPadding = 10.dp,
                onClick = { if (!isRunning) mode = PairingMode.AP },
                modifier = Modifier.weight(1f)
            )
            SelectablePill(
                label = "Mode EZ (Rapide)",
                selected = mode == PairingMode.EZ,
                selectedTextColor = VoltColors.AccentCyan,
                selectedBg = VoltColors.Cyan16,
                selectedBorder = VoltBorders.Cyan,
                verticalPadding = 10.dp,
                onClick = { if (!isRunning) mode = PairingMode.EZ },
                modifier = Modifier.weight(1f)
            )
        }

        SmartLifeAccountCard(
            smartLifeToken = smartLifeToken,
            homes = homes,
            selectedHomeId = selectedHomeId,
            isLoadingHomes = isLoadingHomes,
            onSelectHome = { selectedHomeId = it },
            onNeedSmartLifeLogin = onNeedSmartLifeLogin,
            showManualToken = showManualToken,
            onToggleManualToken = { showManualToken = !showManualToken },
            manualToken = manualToken,
            onManualTokenChange = { manualToken = it }
        )

        WifiCredentialsCard(
            ssid = ssid,
            onSsidChange = { ssid = it },
            password = password,
            onPasswordChange = { password = it },
            showPassword = showPassword,
            onToggleShowPassword = { showPassword = !showPassword }
        )

        BlinkGuideCard(
            mode = mode,
            liveApGateway = liveApGateway
        )

        if (pairingState.phase != PairingPhase.IDLE) {
            PairingProgressCard(
                state = pairingState,
                isRunning = isRunning,
                onCancel = { cancelProvisioning() },
                onRetry = { startProvisioning() }
            )
        }

        val canStart = !isRunning &&
            ssid.isNotBlank() &&
            (smartLifeToken != null || manualToken.isNotBlank())

        Button(
            onClick = { startProvisioning() },
            enabled = canStart,
            shape = VoltShapes.Card14,
            colors = ButtonDefaults.buttonColors(
                containerColor = if (mode == PairingMode.AP) VoltColors.AccentAmber else VoltColors.AccentCyan,
                contentColor = VoltColors.Background
            ),
            modifier = Modifier
                .fillMaxWidth()
                .height(50.dp)
        ) {
            Icon(VoltIcons.Radar, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                text = if (mode == PairingMode.AP) {
                    "Envoyer la configuration Wi-Fi"
                } else {
                    "Lancer l'appairage EZ"
                },
                fontWeight = FontWeight.Bold
            )
        }
    }
}

@Composable
private fun WifiCredentialsCard(
    ssid: String,
    onSsidChange: (String) -> Unit,
    password: String,
    onPasswordChange: (String) -> Unit,
    showPassword: Boolean,
    onToggleShowPassword: () -> Unit
) {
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
            Text(
                text = "Réseau Wi-Fi 2,4 GHz",
                style = MaterialTheme.typography.titleMedium
            )
            VoltTextField(
                value = ssid,
                onValueChange = onSsidChange,
                label = "Nom du réseau Wi-Fi (SSID)"
            )
            OutlinedTextField(
                value = password,
                onValueChange = onPasswordChange,
                label = { Text("Mot de passe Wi-Fi", fontSize = 12.sp) },
                singleLine = true,
                visualTransformation = if (showPassword) VisualTransformation.None else PasswordVisualTransformation(),
                trailingIcon = {
                    TextButton(onClick = onToggleShowPassword) {
                        Text(
                            text = if (showPassword) "Masquer" else "Afficher",
                            fontSize = 11.5.sp,
                            color = VoltColors.AccentAmber
                        )
                    }
                },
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
            Surface(
                shape = VoltShapes.Card12,
                color = VoltColors.Amber14,
                border = VoltBorders.Amber28,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(
                    text = "Utilisez impérativement un réseau Wi-Fi 2,4 GHz. Les bandes 5 GHz ne sont pas compatibles avec les modules Tuya.",
                    fontSize = 12.sp,
                    color = VoltColors.AccentAmber,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                )
            }
        }
    }
}
