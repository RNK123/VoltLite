package com.voltlite.app.platform

import java.awt.Toolkit
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

/**
 * Resolves the effective Linux desktop UI scale factor when Java AWT runs under XWayland
 * or X11 without picking up fractional Wayland/KDE DPI settings (e.g. `Xft.dpi: 148` -> 1.54x).
 */
object DesktopDisplayScale {
    const val PREF_USER_ZOOM_KEY = "desktop_ui_zoom_v1"
    const val MIN_SYSTEM_SCALE = 1.0f
    const val MAX_SYSTEM_SCALE = 2.5f
    const val MIN_USER_ZOOM = 0.8f
    const val MAX_USER_ZOOM = 1.6f
    const val ZOOM_STEP = 0.1f

    private const val BASE_DPI = 96f
    private const val AWT_ALREADY_SCALED_THRESHOLD = 1.05f
    private const val XRDB_TIMEOUT_MS = 150L
    private val XFT_DPI_REGEX = Regex("""(?im)^\s*Xft\.dpi\s*:\s*([0-9]+(?:\.[0-9]+)?)\s*$""")
    private val FAST_ZOOM_JSON_REGEX = Regex(""""desktop_ui_zoom_v1"\s*:\s*"([0-9]+(?:\.[0-9]+)?)"""")

    fun detectSystemScale(
        awtDensity: Float = 1.0f,
        envProvider: (String) -> String? = System::getenv,
        xrdbOutputProvider: () -> String? = ::queryXrdb,
        gnomeXftDpiProvider: () -> Int? = ::readGnomeXftDpi
    ): Float {
        // Explicit override always wins.
        parseScale(envProvider("VOLTLITE_SCALE"), 0.75f, 3.0f)?.let { return it }

        // If AWT/Compose already applied HiDPI scaling, don't double-scale.
        if (awtDensity > AWT_ALREADY_SCALED_THRESHOLD) return 1.0f

        parseScale(envProvider("QT_SCALE_FACTOR"), 1.05f, MAX_SYSTEM_SCALE)?.let { return it }
        parseScale(envProvider("GDK_SCALE"), 1.05f, MAX_SYSTEM_SCALE)?.let { return it }

        parseXftDpi(xrdbOutputProvider())?.let { dpi ->
            val factor = (dpi / BASE_DPI).coerceIn(MIN_SYSTEM_SCALE, MAX_SYSTEM_SCALE)
            if (factor > AWT_ALREADY_SCALED_THRESHOLD) return roundToTwoDecimals(factor)
        }

        gnomeXftDpiProvider()?.let { raw ->
            if (raw > 0) {
                val dpi = raw / 1024f
                val factor = (dpi / BASE_DPI).coerceIn(MIN_SYSTEM_SCALE, MAX_SYSTEM_SCALE)
                if (factor > AWT_ALREADY_SCALED_THRESHOLD) return roundToTwoDecimals(factor)
            }
        }

        return 1.0f
    }

    fun loadUserZoom(store: KeyValueStore): Float =
        store.getString(PREF_USER_ZOOM_KEY)
            ?.toFloatOrNull()
            ?.coerceIn(MIN_USER_ZOOM, MAX_USER_ZOOM)
            ?.let(::roundToTwoDecimals)
            ?: 1.0f

    /**
     * Reads the persisted desktop zoom directly from `prefs.json` without initializing
     * `kotlinx.serialization.json.Json` on the cold-start main thread (<0.3 ms).
     */
    fun peekUserZoomFast(prefsFile: File): Float {
        if (!prefsFile.isFile) return 1.0f
        val text = runCatching { prefsFile.readText() }.getOrNull() ?: return 1.0f
        val match = FAST_ZOOM_JSON_REGEX.find(text) ?: return 1.0f
        val raw = match.groupValues[1].toFloatOrNull() ?: return 1.0f
        return roundToTwoDecimals(raw.coerceIn(MIN_USER_ZOOM, MAX_USER_ZOOM))
    }

    fun saveUserZoom(store: KeyValueStore, zoom: Float): Float {
        val clamped = roundToTwoDecimals(zoom.coerceIn(MIN_USER_ZOOM, MAX_USER_ZOOM))
        store.putString(PREF_USER_ZOOM_KEY, clamped.toString())
        return clamped
    }

    internal fun parseXftDpi(xrdbOutput: String?): Float? {
        if (xrdbOutput.isNullOrBlank()) return null
        val match = XFT_DPI_REGEX.find(xrdbOutput) ?: return null
        val dpi = match.groupValues[1].toFloatOrNull() ?: return null
        return dpi.takeIf { it in 72f..480f }
    }

    private fun parseScale(raw: String?, min: Float, max: Float): Float? {
        val v = raw?.trim()?.toFloatOrNull() ?: return null
        return if (v in min..max) roundToTwoDecimals(v) else null
    }

    private fun roundToTwoDecimals(value: Float): Float =
        (value * 100f).roundToInt() / 100f

    private fun queryXrdb(): String? = runCatching {
        val proc = ProcessBuilder("xrdb", "-query")
            .redirectErrorStream(false)
            .start()
        if (!proc.waitFor(XRDB_TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
            proc.destroyForcibly()
            return null
        }
        if (proc.exitValue() != 0) return null
        proc.inputStream.bufferedReader().use { it.readText() }
    }.getOrNull()

    private fun readGnomeXftDpi(): Int? = runCatching {
        Toolkit.getDefaultToolkit().getDesktopProperty("gnome.Xft/DPI") as? Int
    }.getOrNull()
}
