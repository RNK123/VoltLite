package com.voltlite.app.viewmodel

import androidx.compose.ui.graphics.ImageBitmap
import com.voltlite.app.data.DeviceRepository
import com.voltlite.app.model.ChannelConfig
import com.voltlite.app.model.DeviceConfig
import com.voltlite.app.model.DeviceType
import com.voltlite.app.platform.KeyValueStore
import com.voltlite.app.platform.VoltPlatform
import com.voltlite.app.ui.CompanionApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.concurrent.ConcurrentHashMap

class MainViewModelChannelTest {

    private class FakeKeyValueStore : KeyValueStore {
        private val strings = ConcurrentHashMap<String, String>()
        private val booleans = ConcurrentHashMap<String, Boolean>()

        override fun getString(key: String): String? = strings[key]
        override fun putString(key: String, value: String) { strings[key] = value }
        override fun remove(key: String) {
            strings.remove(key)
            booleans.remove(key)
        }
        override fun getBoolean(key: String, default: Boolean): Boolean = booleans[key] ?: default
        override fun putBoolean(key: String, value: Boolean) { booleans[key] = value }
    }

    private class FakeVoltPlatform(
        override val store: KeyValueStore = FakeKeyValueStore()
    ) : VoltPlatform {
        private val tempDir = Files.createTempDirectory("voltlite-vm-test").toFile().apply { deleteOnExit() }
        override val isDesktop: Boolean = true
        override val appVersion: String = "1.3.0"
        override val logDir: File = File(tempDir, "logs")
        override val updateCacheDir: File = File(tempDir, "updates")
        override fun setLowLatencyWifiWanted(wanted: Boolean) = Unit
        override fun markWifiLockReleased() = Unit
        override fun applyWifiLockState() = Unit
        override fun acquireMulticastLock(): AutoCloseable = AutoCloseable {}
        override fun copyToClipboard(label: String, text: String) = Unit
        override suspend fun generateQrImage(content: String, sizePx: Int): ImageBitmap? = null
        override suspend fun detectPreferredCompanionApp(): CompanionApp = CompanionApp.SMART_LIFE
        override fun openCompanionApp(app: CompanionApp): Boolean = false
        override suspend fun saveQrAndOpenCompanionApp(content: String, app: CompanionApp): Boolean = false
        override suspend fun installDownloadedUpdate(file: File, releaseTag: String): Result<String> = Result.success("ok")
        override fun openUrl(url: String): Boolean = false
    }

    @Test
    fun renameChannel_trimsAndCapsAt24CharsAndPersists() {
        val store = FakeKeyValueStore()
        val platform = FakeVoltPlatform(store)
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val vm = MainViewModel(platform, scope)
        try {
            Thread.sleep(80)
            val device = DeviceConfig(
                id = "strip-1",
                name = "Multiprise Salon",
                room = "Salon",
                type = DeviceType.POWER_STRIP,
                deviceId = "strip-1",
                channels = listOf(
                    ChannelConfig(dpId = 1, name = "Canal 1"),
                    ChannelConfig(dpId = 2, name = "Canal 2")
                )
            )
            vm.addOrUpdateDevice(device)
            val rawInput = "   TV Salon Ultra Long Name Beyond Limit   "
            val expected = rawInput.trim().take(24)

            vm.renameChannel("strip-1", 1, rawInput)

            val updated = vm.devices.value.first { it.id == "strip-1" }
            assertEquals(expected, updated.channels.first { it.dpId == 1 }.name)
            assertEquals("Canal 2", updated.channels.first { it.dpId == 2 }.name)

            Thread.sleep(200)
            val persisted = DeviceRepository(store).loadDevices().first { it.id == "strip-1" }
            assertEquals(expected, persisted.channels.first { it.dpId == 1 }.name)
            assertEquals("Canal 2", persisted.channels.first { it.dpId == 2 }.name)
        } finally {
            vm.close()
            scope.cancel()
        }
    }

    @Test
    fun renameChannel_ignoresBlankNameAndUnknownDeviceOrDp() {
        val platform = FakeVoltPlatform()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val vm = MainViewModel(platform, scope)
        try {
            Thread.sleep(80)
            val device = DeviceConfig(
                id = "strip-2",
                name = "Bureau",
                room = "Bureau",
                type = DeviceType.POWER_STRIP,
                deviceId = "strip-2",
                channels = listOf(ChannelConfig(dpId = 1, name = "PC"))
            )
            vm.addOrUpdateDevice(device)

            vm.renameChannel("strip-2", 1, "   ")
            vm.renameChannel("unknown-id", 1, "TV")
            vm.renameChannel("strip-2", 99, "TV")

            val unchanged = vm.devices.value.first { it.id == "strip-2" }
            assertEquals("PC", unchanged.channels.first { it.dpId == 1 }.name)
        } finally {
            vm.close()
            scope.cancel()
        }
    }

    @Test
    fun mergeImportedDevice_preservesCustomChannelNamesOnReimport() {
        val existing = DeviceConfig(
            id = "dev-1",
            name = "Multiprise",
            room = "Salon",
            type = DeviceType.POWER_STRIP,
            deviceId = "dev-1",
            channels = listOf(
                ChannelConfig(dpId = 1, name = "TV"),
                ChannelConfig(dpId = 2, name = "Console")
            )
        )
        val rawChannels = listOf(
            ChannelConfig(dpId = 1, name = "Canal 1"),
            ChannelConfig(dpId = 2, name = "Principal"),
            ChannelConfig(dpId = 3, name = "Canal 3")
        )

        val merged = MainViewModel.mergeImportedDevice(
            existing = existing,
            id = "dev-1",
            name = "Multiprise",
            defaultRoom = "Maison",
            category = "pc",
            rawChannels = rawChannels,
            localKey = "1234567890abcdef",
            lanIp = "192.168.1.42"
        )

        assertEquals("TV", merged.channels.first { it.dpId == 1 }.name)
        assertEquals("Console", merged.channels.first { it.dpId == 2 }.name)
        assertEquals("Canal 3", merged.channels.first { it.dpId == 3 }.name)
    }

    @Test
    fun mergeImportedDevice_updatesGenericChannelNameWhenImportProvidesRealName() {
        val existing = DeviceConfig(
            id = "dev-2",
            name = "Prise",
            room = "Chambre",
            type = DeviceType.SMART_PLUG,
            deviceId = "dev-2",
            channels = listOf(ChannelConfig(dpId = 1, name = "Canal 1"))
        )

        val merged = MainViewModel.mergeImportedDevice(
            existing = existing,
            id = "dev-2",
            name = "Prise",
            defaultRoom = "Maison",
            category = "cz",
            rawChannels = listOf(ChannelConfig(dpId = 1, name = "Lampe Salon")),
            localKey = "1234567890abcdef",
            lanIp = "192.168.1.43"
        )

        assertEquals("Lampe Salon", merged.channels.first { it.dpId == 1 }.name)
    }

    @Test
    fun isGenericChannelName_detectsDefaultNames() {
        assertTrue(MainViewModel.isGenericChannelName(""))
        assertTrue(MainViewModel.isGenericChannelName("Principal"))
        assertTrue(MainViewModel.isGenericChannelName("Canal 1"))
        assertTrue(MainViewModel.isGenericChannelName("Prise 2"))
        assertTrue(MainViewModel.isGenericChannelName("Switch 3"))
        assertFalse(MainViewModel.isGenericChannelName("TV"))
        assertFalse(MainViewModel.isGenericChannelName("Lampe Salon"))
    }

    @Test
    fun deviceStateFlow_isolatesAndReflectsOptimisticToggle() {
        val platform = FakeVoltPlatform()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val vm = MainViewModel(platform, scope)
        try {
            Thread.sleep(60)
            val device = DeviceConfig(
                id = "plug-fast",
                name = "Prise Bureau",
                room = "Bureau",
                type = DeviceType.SMART_PLUG,
                deviceId = "plug-fast",
                channels = listOf(ChannelConfig(dpId = 1, name = "Principal"))
            )
            vm.addOrUpdateDevice(device)
            val perDeviceFlow = vm.deviceStateFlow("plug-fast")
            assertFalse(perDeviceFlow.value.isAnyOn)

            vm.toggleChannel("plug-fast", 1)
            assertTrue(perDeviceFlow.value.channelStates[1] == true)
            assertTrue(perDeviceFlow.value.isAnyOn)
        } finally {
            vm.close()
            scope.cancel()
        }
    }
}
