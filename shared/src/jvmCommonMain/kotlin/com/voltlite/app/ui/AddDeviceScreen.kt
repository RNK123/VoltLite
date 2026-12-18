package com.voltlite.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DiscoveredTuyaDevice
import com.voltlite.app.protocol.ImportedTuyaDeviceInfo
import com.voltlite.app.protocol.SmartLifeImportedDevice
import com.voltlite.app.protocol.SmartLifeTokenInfo
import com.voltlite.app.ui.theme.VoltBorders
import com.voltlite.app.ui.theme.VoltColors
import com.voltlite.app.ui.theme.VoltShapes

private enum class AddTab(val label: String) {
    PAIR("Appairer"),
    IMPORT("Importer"),
    SCAN("Scan LAN"),
    MANUAL("Manuel")
}

@Composable
fun AddDeviceScreen(
    existingDevice: DeviceConfig?,
    discoveredDevices: List<DiscoveredTuyaDevice>,
    isScanning: Boolean,
    onStartScan: () -> Unit,
    onStopScan: () -> Unit,
    onImportSmartLifeDevices: suspend (SmartLifeTokenInfo, List<SmartLifeImportedDevice>) -> Unit,
    onImportTuyaCloudDevice: (ImportedTuyaDeviceInfo) -> Unit,
    onSave: (DeviceConfig) -> Unit,
    onBack: () -> Unit,
    pairTabContent: (@Composable (onSwitchToImport: () -> Unit) -> Unit)? = null
) {
    val availableTabs = remember(pairTabContent != null) {
        if (pairTabContent != null) {
            listOf(AddTab.PAIR, AddTab.IMPORT, AddTab.SCAN, AddTab.MANUAL)
        } else {
            listOf(AddTab.IMPORT, AddTab.SCAN, AddTab.MANUAL)
        }
    }
    var selectedTab by remember(existingDevice?.id, pairTabContent != null) {
        mutableStateOf(
            when {
                existingDevice != null -> AddTab.MANUAL
                pairTabContent != null -> AddTab.PAIR
                else -> AddTab.IMPORT
            }
        )
    }
    val formState = remember(existingDevice?.id) { ManualFormState(existingDevice) }

    DisposableEffect(Unit) {
        onDispose { onStopScan() }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(VoltColors.Background)
            .statusBarsPadding()
            .navigationBarsPadding()
            .imePadding()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(VoltIcons.ArrowBack, contentDescription = "Retour", tint = VoltColors.TextPrimary)
            }
            Text(
                text = if (existingDevice == null) "Ajouter un appareil" else "Modifier l'appareil",
                style = MaterialTheme.typography.titleLarge
            )
        }

        Box(
            modifier = Modifier.fillMaxSize(),
            contentAlignment = Alignment.TopCenter
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .widthIn(max = 680.dp)
            ) {
                if (existingDevice == null) {
                    Surface(
                        shape = VoltShapes.Card16,
                        color = VoltColors.Surface,
                        border = VoltBorders.Default,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 20.dp)
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(4.dp),
                            horizontalArrangement = Arrangement.spacedBy(4.dp)
                        ) {
                            availableTabs.forEach { tab ->
                                SelectablePill(
                                    label = tab.label,
                                    selected = selectedTab == tab,
                                    selectedTextColor = VoltColors.AccentAmber,
                                    selectedBg = VoltColors.Amber18,
                                    selectedBorder = VoltBorders.Amber50,
                                    unselectedBg = VoltColors.Surface,
                                    unselectedTextColor = VoltColors.TextSecondary,
                                    shape = VoltShapes.Card12,
                                    verticalPadding = 9.dp,
                                    horizontalPadding = 4.dp,
                                    fontSize = 11.5.sp,
                                    softWrap = false,
                                    onClick = { selectedTab = tab },
                                    modifier = Modifier.weight(1f)
                                )
                            }
                        }
                    }
                }

                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp, vertical = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    when (selectedTab) {
                        AddTab.PAIR -> pairTabContent?.invoke { selectedTab = AddTab.IMPORT }

                        AddTab.IMPORT -> ImportDeviceTab(
                            onImportSmartLifeDevices = onImportSmartLifeDevices,
                            onImportTuyaCloudDevice = onImportTuyaCloudDevice
                        )

                        AddTab.SCAN -> ScanWifiTab(
                            discoveredDevices = discoveredDevices,
                            isScanning = isScanning,
                            onStartScan = onStartScan,
                            onStopScan = onStopScan,
                            onSelectDiscovered = { found ->
                                formState.prefillFromDiscovery(found)
                                onStopScan()
                                selectedTab = AddTab.MANUAL
                            }
                        )

                        AddTab.MANUAL -> ManualDeviceForm(
                            form = formState,
                            existingDevice = existingDevice,
                            onSave = onSave
                        )
                    }
                }
            }
        }
    }
}
