package com.voltlite.app.ui

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.LruCache
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

enum class CompanionApp(val label: String, val packageName: String) {
    SMART_LIFE("Smart Life", "com.tuya.smartlife"),
    TUYA_SMART("Tuya Smart", "com.tuya.smart")
}

object QrCodeHelper {

    private const val DEFAULT_QR_SIZE_PX = 512
    private const val QR_CACHE_CAPACITY = 4
    private const val QR_MARGIN_MODULES = 2
    private const val PNG_QUALITY = 100

    private val qrHints = mapOf(EncodeHintType.MARGIN to QR_MARGIN_MODULES)
    private val bitmapCache = LruCache<String, Bitmap>(QR_CACHE_CAPACITY)

    /**
     * Generates (or returns a cached) black-on-white QR code bitmap off the main thread.
     * Uses RGB_565 (half the memory of ARGB_8888) since QR codes are opaque 1-bit matrices.
     */
    suspend fun generateQrBitmap(content: String, sizePx: Int = DEFAULT_QR_SIZE_PX): Bitmap =
        withContext(Dispatchers.Default) {
            val cacheKey = "$sizePx:$content"
            bitmapCache.get(cacheKey)?.takeIf { !it.isRecycled }?.let { return@withContext it }

            val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx, qrHints)
            val pixels = IntArray(sizePx * sizePx)
            for (y in 0 until sizePx) {
                val offset = y * sizePx
                for (x in 0 until sizePx) {
                    pixels[offset + x] = if (matrix[x, y]) Color.BLACK else Color.WHITE
                }
            }
            val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.RGB_565).apply {
                setPixels(pixels, 0, sizePx, 0, 0, sizePx, sizePx)
            }
            bitmapCache.put(cacheKey, bitmap)
            bitmap
        }

    fun isAppInstalled(context: Context, app: CompanionApp): Boolean =
        context.packageManager.getLaunchIntentForPackage(app.packageName) != null

    suspend fun detectPreferredApp(context: Context): CompanionApp = withContext(Dispatchers.IO) {
        val appCtx = context.applicationContext
        CompanionApp.entries.firstOrNull { isAppInstalled(appCtx, it) } ?: CompanionApp.SMART_LIFE
    }

    fun openCompanionApp(context: Context, app: CompanionApp): Boolean {
        val intent = context.packageManager.getLaunchIntentForPackage(app.packageName) ?: return false
        context.startActivity(intent)
        return true
    }

    suspend fun saveQrToGalleryAndOpen(context: Context, bitmap: Bitmap, app: CompanionApp): Boolean {
        withContext(Dispatchers.IO) {
            runCatching {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, "voltlite_qr_${System.currentTimeMillis()}.png")
                    put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/VoltLite")
                    }
                }
                val resolver = context.applicationContext.contentResolver
                resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)?.let { uri ->
                    resolver.openOutputStream(uri)?.use { out ->
                        bitmap.compress(Bitmap.CompressFormat.PNG, PNG_QUALITY, out)
                    }
                }
            }
        }
        return withContext(Dispatchers.Main.immediate) {
            openCompanionApp(context, app)
        }
    }
}
