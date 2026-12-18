package com.voltlite.app.platform

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.toComposeImageBitmap
import com.voltlite.app.ui.CompanionApp
import com.voltlite.app.update.AppUpdateManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.awt.Desktop
import java.awt.Toolkit
import java.awt.datatransfer.StringSelection
import java.awt.image.BufferedImage
import java.io.File
import java.net.URI
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.TimeUnit
import java.util.jar.JarFile
import javax.imageio.ImageIO

class DesktopVoltPlatform(
    private val onRestartRequested: () -> Unit = {}
) : VoltPlatform {

    override val isDesktop: Boolean = true

    override val appVersion: String by lazy {
        System.getProperty("voltlite.version")?.trim()?.takeIf { it.isNotEmpty() }
            ?: DesktopVoltPlatform::class.java.classLoader
                ?.getResourceAsStream("voltlite-version.txt")
                ?.bufferedReader()
                ?.use { it.readText().trim() }
                ?.takeIf { it.isNotEmpty() }
            ?: DesktopVoltPlatform::class.java.`package`?.implementationVersion
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
            ?: "1.0.0"
    }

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

    override val updateCacheDir: File
        get() {
            val xdg = System.getenv("XDG_CACHE_HOME")?.takeIf { it.isNotBlank() }
            val base = if (xdg != null) File(xdg) else File(System.getProperty("user.home"), ".cache")
            return File(base, "VoltLite/updates").apply { mkdirs() }
        }

    val prefsFile: File = File(configDir, "prefs.json")

    override val store: KeyValueStore = FileKeyValueStore(prefsFile)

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

    override suspend fun installDownloadedUpdate(file: File, releaseTag: String): Result<String> =
        withContext(Dispatchers.IO) {
            runCatching {
                if (!file.exists()) {
                    error("Archive de mise à jour introuvable.")
                }
                val safeTag = releaseTag.replace(Regex("[^A-Za-z0-9._-]"), "_")
                val extractedJar = File(updateCacheDir, "voltlite-$safeTag.jar")
                val extracted = AppUpdateManager.extractFromTarGz(file, extractedJar) { entryName ->
                    val normalized = entryName.trimStart('.', '/')
                    normalized.endsWith("/voltlite.jar") || normalized == "voltlite.jar"
                }
                if (!extracted || !extractedJar.exists()) {
                    error("Impossible de trouver voltlite.jar dans l'archive téléchargée.")
                }

                val runningJar = runCatching {
                    DesktopVoltPlatform::class.java.protectionDomain?.codeSource?.location?.toURI()?.let(::File)
                }.getOrNull()?.takeIf { it.isFile && it.name.endsWith(".jar", ignoreCase = true) }

                val isUberJar = runningJar != null && runCatching {
                    JarFile(runningJar).use { jar ->
                        jar.manifest?.mainAttributes?.getValue("Main-Class") == "com.voltlite.desktop.MainKt"
                    }
                }.getOrDefault(false)

                if (isUberJar && runningJar != null && runningJar.canWrite() && runningJar.parentFile?.canWrite() == true) {
                    val stagedJar = File(runningJar.parentFile, "${runningJar.name}.new")
                    extractedJar.copyTo(stagedJar, overwrite = true)
                    try {
                        Files.move(
                            stagedJar.toPath(),
                            runningJar.toPath(),
                            StandardCopyOption.ATOMIC_MOVE,
                            StandardCopyOption.REPLACE_EXISTING
                        )
                    } catch (_: Exception) {
                        Files.move(
                            stagedJar.toPath(),
                            runningJar.toPath(),
                            StandardCopyOption.REPLACE_EXISTING
                        )
                    }
                    extractedJar.delete()
                    file.delete()
                    val cacheRoot = updateCacheDir.parentFile
                    val cdsFile = File(cacheRoot, "voltlite.jsa")
                    // Invalidate stale AppCDS archive before spawning the updated JAR.
                    runCatching { if (cdsFile.exists()) cdsFile.delete() }
                    val javaBin = File(System.getProperty("java.home"), "bin/java").absolutePath
                    val nextVersion = AppUpdateManager.stripVersionPrefix(releaseTag)
                    val launched = runCatching {
                        ProcessBuilder(
                            javaBin,
                            "-Dvoltlite.version=$nextVersion",
                            "-Xms16m",
                            "-Xmx192m",
                            "-XX:MinHeapFreeRatio=10",
                            "-XX:MaxHeapFreeRatio=30",
                            "-XX:TieredStopAtLevel=1",
                            "-XX:+UseSerialGC",
                            "-XX:+AutoCreateSharedArchive",
                            "-XX:SharedArchiveFile=${cdsFile.absolutePath}",
                            "--enable-native-access=ALL-UNNAMED",
                            "-jar",
                            runningJar.absolutePath
                        )
                            .redirectInput(ProcessBuilder.Redirect.DISCARD)
                            .redirectOutput(ProcessBuilder.Redirect.DISCARD)
                            .redirectError(ProcessBuilder.Redirect.DISCARD)
                            .start()
                        true
                    }.getOrDefault(false)
                    if (launched) {
                        onRestartRequested()
                    }
                    "Mise à jour $releaseTag installée. VoltLite redémarre…"
                } else {
                    val targetPath = if (isUberJar && runningJar != null) {
                        runningJar.absolutePath
                    } else {
                        "/usr/lib/voltlite/voltlite.jar"
                    }
                    val installCmd = "sudo cp ${shellSingleQuote(extractedJar.absolutePath)} ${shellSingleQuote(targetPath)}"
                    copyToClipboard("Commande de mise à jour VoltLite", installCmd)
                    "Archive extraite dans ${extractedJar.absolutePath}.\n" +
                        "Le dossier cible nécessite les droits administrateur ou un lancement depuis l'archive autonome. La commande suivante a été copiée dans le presse-papiers :\n$installCmd\n" +
                        "Puis redémarrez VoltLite."
                }
            }
        }

    override fun openUrl(url: String): Boolean {
        val desktopOpened = runCatching {
            if (Desktop.isDesktopSupported() && Desktop.getDesktop().isSupported(Desktop.Action.BROWSE)) {
                Desktop.getDesktop().browse(URI(url))
                true
            } else {
                false
            }
        }.getOrDefault(false)
        if (desktopOpened) return true
        return runCatching {
            ProcessBuilder("xdg-open", url).start()
            true
        }.getOrDefault(false)
    }

    @Volatile
    private var ghTokenResolved = false
    @Volatile
    private var cachedGhToken: String? = null

    override fun resolveGitHubToken(): String? {
        for (envName in GITHUB_TOKEN_ENV_KEYS) {
            System.getenv(envName)?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        if (ghTokenResolved) return cachedGhToken
        synchronized(this) {
            if (ghTokenResolved) return cachedGhToken
            cachedGhToken = runCatching {
                val proc = ProcessBuilder("gh", "auth", "token")
                    .redirectError(ProcessBuilder.Redirect.DISCARD)
                    .start()
                if (!proc.waitFor(GH_CLI_TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
                    proc.destroyForcibly()
                    return@runCatching null
                }
                if (proc.exitValue() != 0) return@runCatching null
                proc.inputStream.bufferedReader().use { it.readText().trim() }.takeIf { it.isNotEmpty() }
            }.getOrNull()
            ghTokenResolved = true
            return cachedGhToken
        }
    }

    private fun shellSingleQuote(path: String): String =
        "'${path.replace("'", "'\\''")}'"

    private companion object {
        val GITHUB_TOKEN_ENV_KEYS = arrayOf("VOLTLITE_GITHUB_TOKEN", "GITHUB_TOKEN", "GH_TOKEN")
        const val GH_CLI_TIMEOUT_MS = 1_500L
    }
}

private class FileKeyValueStore(private val file: File) : KeyValueStore {
    private val lock = Any()
    private val json by lazy { Json { prettyPrint = false; ignoreUnknownKeys = true } }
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
            val encoded = json.encodeToString(map)
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(encoded)
            if (!tmp.renameTo(file)) {
                file.writeText(encoded)
                tmp.delete()
            }
        }
    }

    override fun getString(key: String): String? = synchronized(lock) { loadLocked()[key] }

    override fun putString(key: String, value: String) {
        synchronized(lock) {
            val map = loadLocked()
            if (map[key] == value) return
            map[key] = value
            saveLocked(map)
        }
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
