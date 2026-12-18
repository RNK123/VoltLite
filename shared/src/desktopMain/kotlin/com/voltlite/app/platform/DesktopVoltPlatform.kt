package com.voltlite.app.platform

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.toComposeImageBitmap
import com.voltlite.app.ui.CompanionApp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.awt.Toolkit
import java.awt.datatransfer.StringSelection
import java.awt.image.BufferedImage
import java.io.File
import javax.imageio.ImageIO

class DesktopVoltPlatform : VoltPlatform {

    override val isDesktop: Boolean = true

    private val configDir: File = run {
        val xdg = System.getenv("XDG_CONFIG_HOME")?.takeIf { it.isNotBlank() }
        val base = if (xdg != null) File(xdg) else File(System.getProperty("user.home"), ".config")
        File(base, "VoltLite")
    }

    override val logDir: File = run {
        val xdg = System.getenv("XDG_DATA_HOME")?.takeIf { it.isNotBlank() }
        val base = if (xdg != null) File(xdg) else File(System.getProperty("user.home"), ".local/share")
        File(base, "VoltLite")
    }

    override val store: KeyValueStore = FileKeyValueStore(File(configDir, "prefs.json"))

    override fun setLowLatencyWifiWanted(wanted: Boolean) = Unit
    override fun markWifiLockReleased() = Unit
    override fun applyWifiLockState() = Unit
    override fun acquireMulticastLock(): AutoCloseable = AutoCloseable {}

    override fun copyToClipboard(label: String, text: String) {
        runCatching {
            Toolkit.getDefaultToolkit().systemClipboard.setContents(StringSelection(text), null)
        }
    }

    override suspend fun generateQrImage(content: String, sizePx: Int): ImageBitmap =
        withContext(Dispatchers.Default) {
            val pixels = VoltPlatform.encodeQrPixelsArgb(content, sizePx)
            val buffered = BufferedImage(sizePx, sizePx, BufferedImage.TYPE_INT_ARGB)
            buffered.setRGB(0, 0, sizePx, sizePx, pixels, 0, sizePx)
            buffered.toComposeImageBitmap()
        }

    override suspend fun detectPreferredCompanionApp(): CompanionApp = CompanionApp.SMART_LIFE

    override fun openCompanionApp(app: CompanionApp): Boolean = false

    override suspend fun saveQrAndOpenCompanionApp(content: String, app: CompanionApp): Boolean =
        withContext(Dispatchers.IO) {
            runCatching {
                val pixels = VoltPlatform.encodeQrPixelsArgb(content, VoltPlatform.DEFAULT_QR_SIZE_PX)
                val buffered = BufferedImage(
                    VoltPlatform.DEFAULT_QR_SIZE_PX,
                    VoltPlatform.DEFAULT_QR_SIZE_PX,
                    BufferedImage.TYPE_INT_ARGB
                )
                buffered.setRGB(
                    0, 0,
                    VoltPlatform.DEFAULT_QR_SIZE_PX, VoltPlatform.DEFAULT_QR_SIZE_PX,
                    pixels, 0, VoltPlatform.DEFAULT_QR_SIZE_PX
                )
                val outDir = File(System.getProperty("user.home"), "Pictures/VoltLite").apply { mkdirs() }
                val outFile = File(outDir, "voltlite_qr_${System.currentTimeMillis()}.png")
                ImageIO.write(buffered, "PNG", outFile)
                true
            }.getOrDefault(false)
        }
}

private class FileKeyValueStore(private val file: File) : KeyValueStore {
    private val lock = Any()
    private val json = Json { prettyPrint = true; ignoreUnknownKeys = true }
    private var entries: MutableMap<String, String>? = null

    private fun loadLocked(): MutableMap<String, String> {
        entries?.let { return it }
        val loaded = if (file.exists()) {
            runCatching {
                json.decodeFromString<Map<String, String>>(file.readText()).toMutableMap()
            }.getOrElse { LinkedHashMap() }
        } else {
            LinkedHashMap()
        }
        entries = loaded
        return loaded
    }

    private fun saveLocked(map: Map<String, String>) {
        runCatching {
            file.parentFile?.mkdirs()
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(json.encodeToString(map))
            if (!tmp.renameTo(file)) {
                file.writeText(json.encodeToString(map))
                tmp.delete()
            }
        }
    }

    override fun getString(key: String): String? = synchronized(lock) { loadLocked()[key] }

    override fun putString(key: String, value: String) = synchronized(lock) {
        val map = loadLocked()
        map[key] = value
        saveLocked(map)
    }

    override fun remove(key: String) = synchronized(lock) {
        val map = loadLocked()
        if (map.remove(key) != null) saveLocked(map)
    }

    override fun getBoolean(key: String, default: Boolean): Boolean = synchronized(lock) {
        loadLocked()[key]?.toBooleanStrictOrNull() ?: default
    }

    override fun putBoolean(key: String, value: Boolean) = putString(key, value.toString())
}
