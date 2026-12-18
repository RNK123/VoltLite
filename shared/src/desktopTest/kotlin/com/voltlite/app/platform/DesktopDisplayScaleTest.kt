package com.voltlite.app.platform

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DesktopDisplayScaleTest {

    private class InMemoryKeyValueStore : KeyValueStore {
        private val strings = mutableMapOf<String, String>()
        private val booleans = mutableMapOf<String, Boolean>()

        override fun getString(key: String): String? = strings[key]

        override fun putString(key: String, value: String) {
            strings[key] = value
        }

        override fun remove(key: String) {
            strings.remove(key)
            booleans.remove(key)
        }

        override fun getBoolean(key: String, default: Boolean): Boolean =
            booleans[key] ?: default

        override fun putBoolean(key: String, value: Boolean) {
            booleans[key] = value
        }
    }

    private fun envOf(vararg entries: Pair<String, String>): (String) -> String? {
        val map = entries.toMap()
        return { key -> map[key] }
    }

    private val emptyEnv: (String) -> String? = { null }

    // --- parseXftDpi ---

    @Test
    fun parseXftDpi_parsesTabSeparatedValue() {
        val dpi = DesktopDisplayScale.parseXftDpi("Xft.dpi:\t148\n")
        assertEquals(148f, dpi!!, 0.001f)
    }

    @Test
    fun parseXftDpi_parsesFractionalValue() {
        val dpi = DesktopDisplayScale.parseXftDpi("Xft.dpi: 144.5")
        assertEquals(144.5f, dpi!!, 0.001f)
    }

    @Test
    fun parseXftDpi_returnsNullForMissingOrBlank() {
        assertNull(DesktopDisplayScale.parseXftDpi(null))
        assertNull(DesktopDisplayScale.parseXftDpi(""))
        assertNull(DesktopDisplayScale.parseXftDpi("   \n\t  "))
        assertNull(DesktopDisplayScale.parseXftDpi("Xft.antialias: 1\nXft.hinting: 1\n"))
    }

    @Test
    fun parseXftDpi_rejectsOutOfRangeDpi() {
        assertNull(DesktopDisplayScale.parseXftDpi("Xft.dpi: 10"))
        assertNull(DesktopDisplayScale.parseXftDpi("Xft.dpi: 999"))
    }

    // --- detectSystemScale ---

    @Test
    fun detectSystemScale_envOverrideWinsEvenWhenAwtAlreadyScaled() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.5f,
            envProvider = envOf("VOLTLITE_SCALE" to "1.25", "QT_SCALE_FACTOR" to "2.0"),
            xrdbOutputProvider = { "Xft.dpi: 148\n" },
            gnomeXftDpiProvider = { 144 * 1024 }
        )
        assertEquals(1.25f, scale, 0.001f)
    }

    @Test
    fun detectSystemScale_returnsNeutralWhenAwtDensityAlreadyScaled() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.5f,
            envProvider = emptyEnv,
            xrdbOutputProvider = { "Xft.dpi: 148\n" },
            gnomeXftDpiProvider = { 144 * 1024 }
        )
        assertEquals(1.0f, scale, 0.001f)
    }

    @Test
    fun detectSystemScale_respectsQtScaleFactor() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.0f,
            envProvider = envOf("QT_SCALE_FACTOR" to "1.5"),
            xrdbOutputProvider = { null },
            gnomeXftDpiProvider = { null }
        )
        assertEquals(1.5f, scale, 0.001f)
    }

    @Test
    fun detectSystemScale_respectsGdkScale() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.0f,
            envProvider = envOf("GDK_SCALE" to "2"),
            xrdbOutputProvider = { null },
            gnomeXftDpiProvider = { null }
        )
        assertEquals(2.0f, scale, 0.001f)
    }

    @Test
    fun detectSystemScale_derivesScaleFromXftDpiInXrdbOutput() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.0f,
            envProvider = emptyEnv,
            xrdbOutputProvider = { "Xft.dpi:\t148\n" },
            gnomeXftDpiProvider = { null }
        )
        assertEquals(1.54f, scale, 0.001f)
    }

    @Test
    fun detectSystemScale_derivesScaleFromGnomeXftDpiProperty() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.0f,
            envProvider = emptyEnv,
            xrdbOutputProvider = { null },
            gnomeXftDpiProvider = { 144 * 1024 }
        )
        assertEquals(1.5f, scale, 0.001f)
    }

    @Test
    fun detectSystemScale_fallsBackToNeutralWhenNothingSet() {
        val scale = DesktopDisplayScale.detectSystemScale(
            awtDensity = 1.0f,
            envProvider = emptyEnv,
            xrdbOutputProvider = { null },
            gnomeXftDpiProvider = { null }
        )
        assertEquals(1.0f, scale, 0.001f)
    }

    // --- loadUserZoom / saveUserZoom ---

    @Test
    fun loadUserZoom_defaultsToOne() {
        val store = InMemoryKeyValueStore()
        assertEquals(1.0f, DesktopDisplayScale.loadUserZoom(store), 0.001f)
    }

    @Test
    fun saveUserZoom_persistsAndReloadsValue() {
        val store = InMemoryKeyValueStore()
        val saved = DesktopDisplayScale.saveUserZoom(store, 1.2f)
        assertEquals(1.2f, saved, 0.001f)
        assertEquals(1.2f, DesktopDisplayScale.loadUserZoom(store), 0.001f)
    }

    @Test
    fun saveUserZoom_clampsBelowMinimum() {
        val store = InMemoryKeyValueStore()
        val saved = DesktopDisplayScale.saveUserZoom(store, 0.5f)
        assertEquals(0.8f, saved, 0.001f)
        assertEquals(0.8f, DesktopDisplayScale.loadUserZoom(store), 0.001f)
    }

    @Test
    fun saveUserZoom_clampsAboveMaximum() {
        val store = InMemoryKeyValueStore()
        val saved = DesktopDisplayScale.saveUserZoom(store, 2.0f)
        assertEquals(1.6f, saved, 0.001f)
        assertEquals(1.6f, DesktopDisplayScale.loadUserZoom(store), 0.001f)
    }

    @Test
    fun loadUserZoom_clampsStoredOutOfRangeValue() {
        val store = InMemoryKeyValueStore()
        store.putString(DesktopDisplayScale.PREF_USER_ZOOM_KEY, "2.5")
        assertEquals(1.6f, DesktopDisplayScale.loadUserZoom(store), 0.001f)
    }

    @Test
    fun peekUserZoomFast_readsZoomWithoutJsonParserAndClamps() {
        val tempDir = java.nio.file.Files.createTempDirectory("voltlite-zoom-test").toFile()
        try {
            val missing = java.io.File(tempDir, "missing.json")
            assertEquals(1.0f, DesktopDisplayScale.peekUserZoomFast(missing), 0.001f)

            val prefs = java.io.File(tempDir, "prefs.json")
            prefs.writeText("""{"other":"x","desktop_ui_zoom_v1":"1.3","flag":"true"}""")
            assertEquals(1.3f, DesktopDisplayScale.peekUserZoomFast(prefs), 0.001f)

            prefs.writeText("""{"desktop_ui_zoom_v1": "9.9"}""")
            assertEquals(1.6f, DesktopDisplayScale.peekUserZoomFast(prefs), 0.001f)
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
