package com.voltlite.app.platform

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.LruCache
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.voltlite.app.ui.CompanionApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

class AndroidVoltPlatform(
    context: Context,
    scope: CoroutineScope
) : VoltPlatform {

    private val appContext: Context = context.applicationContext

    private val prefs: SharedPreferences by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    private val wifiLock = LowLatencyWifiLock(appContext, scope)
    private val bitmapCache = LruCache<String, Bitmap>(QR_CACHE_CAPACITY)

    override val isDesktop: Boolean = false

    override val logDir: File
        get() = appContext.filesDir

    override val store: KeyValueStore = object : KeyValueStore {
        override fun getString(key: String): String? = prefs.getString(key, null)
        override fun putString(key: String, value: String) = prefs.edit().putString(key, value).apply()
        override fun remove(key: String) = prefs.edit().remove(key).apply()
        override fun getBoolean(key: String, default: Boolean): Boolean = prefs.getBoolean(key, default)
        override fun putBoolean(key: String, value: Boolean) = prefs.edit().putBoolean(key, value).apply()
    }

    override fun setLowLatencyWifiWanted(wanted: Boolean) = wifiLock.setWanted(wanted)

    override fun markWifiLockReleased() = wifiLock.markReleased()

    override fun applyWifiLockState() = wifiLock.applyState()

    override fun acquireMulticastLock(): AutoCloseable {
        val wm = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val lock = wm?.createMulticastLock("VoltLiteTuyaDiscovery")?.apply {
            setReferenceCounted(true)
            runCatching { acquire() }
        }
        return AutoCloseable {
            runCatching {
                if (lock?.isHeld == true) lock.release()
            }
        }
    }

    override fun copyToClipboard(label: String, text: String) {
        val cm = appContext.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        cm.setPrimaryClip(ClipData.newPlainText(label, text))
    }

    private suspend fun getOrCreateBitmap(content: String, sizePx: Int): Bitmap =
        withContext(Dispatchers.Default) {
            val cacheKey = "$sizePx:$content"
            bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return@withContext it }
            val pixels = VoltPlatform.encodeQrPixelsArgb(content, sizePx)
            val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.RGB_565).apply {
                setPixels(pixels, 0, sizePx, 0, 0, sizePx, sizePx)
            }
            bitmapCache.put(cacheKey, bitmap)
            bitmap
        }

    override suspend fun generateQrImage(content: String, sizePx: Int): ImageBitmap =
        getOrCreateBitmap(content, sizePx).asImageBitmap()

    override suspend fun detectPreferredCompanionApp(): CompanionApp = withContext(Dispatchers.IO) {
        CompanionApp.entries.firstOrNull { isAppInstalled(it) } ?: CompanionApp.SMART_LIFE
    }

    private fun isAppInstalled(app: CompanionApp): Boolean =
        appContext.packageManager.getLaunchIntentForPackage(app.packageName) != null

    override fun openCompanionApp(app: CompanionApp): Boolean {
        val intent = appContext.packageManager.getLaunchIntentForPackage(app.packageName) ?: return false
        intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
        appContext.startActivity(intent)
        return true
    }

    override suspend fun saveQrAndOpenCompanionApp(content: String, app: CompanionApp): Boolean {
        val bitmap = getOrCreateBitmap(content, VoltPlatform.DEFAULT_QR_SIZE_PX)
        withContext(Dispatchers.IO) {
            runCatching {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, "voltlite_qr_${System.currentTimeMillis()}.png")
                    put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/VoltLite")
                    }
                }
                val resolver = appContext.contentResolver
                resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)?.let { uri ->
                    resolver.openOutputStream(uri)?.use { out ->
                        bitmap.compress(Bitmap.CompressFormat.PNG, PNG_QUALITY, out)
                    }
                }
            }
        }
        return withContext(Dispatchers.Main.immediate) {
            openCompanionApp(app)
        }
    }

    private companion object {
        const val PREFS_NAME = "voltlite_prefs"
        const val QR_CACHE_CAPACITY = 4
        const val PNG_QUALITY = 100
    }
}
