package com.voltlite.app.platform

import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.ImageBitmap
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.voltlite.app.ui.CompanionApp
import java.io.File

interface KeyValueStore {
    fun getString(key: String): String?
    fun putString(key: String, value: String)
    fun remove(key: String)
    fun getBoolean(key: String, default: Boolean): Boolean
    fun putBoolean(key: String, value: Boolean)
}

interface VoltPlatform {
    val isDesktop: Boolean
    val appVersion: String
    val store: KeyValueStore
    val logDir: File
    val updateCacheDir: File
    fun setLowLatencyWifiWanted(wanted: Boolean)
    fun markWifiLockReleased()
    fun applyWifiLockState()
    fun acquireMulticastLock(): AutoCloseable
    fun copyToClipboard(label: String, text: String)
    suspend fun generateQrImage(content: String, sizePx: Int = DEFAULT_QR_SIZE_PX): ImageBitmap?
    suspend fun detectPreferredCompanionApp(): CompanionApp
    fun openCompanionApp(app: CompanionApp): Boolean
    suspend fun saveQrAndOpenCompanionApp(content: String, app: CompanionApp): Boolean
    suspend fun installDownloadedUpdate(file: File, releaseTag: String): Result<String>
    fun openUrl(url: String): Boolean
    fun resolveGitHubToken(): String? = null

    companion object {
        const val DEFAULT_QR_SIZE_PX = 512
        private const val QR_MARGIN_MODULES = 2
        private val qrHints = mapOf(EncodeHintType.MARGIN to QR_MARGIN_MODULES)

        fun encodeQrPixelsArgb(content: String, sizePx: Int): IntArray {
            val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx, qrHints)
            val pixels = IntArray(sizePx * sizePx)
            val black = 0xFF000000.toInt()
            val white = 0xFFFFFFFF.toInt()
            for (y in 0 until sizePx) {
                val offset = y * sizePx
                for (x in 0 until sizePx) {
                    pixels[offset + x] = if (matrix[x, y]) black else white
                }
            }
            return pixels
        }
    }
}

val LocalVoltPlatform = staticCompositionLocalOf<VoltPlatform> {
    error("LocalVoltPlatform not provided")
}
