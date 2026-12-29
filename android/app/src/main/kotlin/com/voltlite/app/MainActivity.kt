package com.voltlite.app

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterActivity() {

    private val prefs: SharedPreferences by lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
        applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val wifiLockGuard = Any()
    @Volatile
    private var isDestroyed = false
    private var wifiLock: WifiManager.WifiLock? = null
    private val multicastLocks = ConcurrentHashMap<Int, WifiManager.MulticastLock>()
    private val nextLockId = AtomicInteger(1)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler(::handleMethodCall)
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAppVersion" -> result.success(readAppVersion())
            "getDirs" -> result.success(
                mapOf(
                    "filesDir" to applicationContext.filesDir.absolutePath,
                    "cacheDir" to applicationContext.cacheDir.absolutePath
                )
            )
            "prefsGetAll" -> {
                val out = HashMap<String, Any>()
                for ((k, v) in prefs.all) {
                    if (v != null) out[k] = v
                }
                result.success(out)
            }
            "prefsPutString" -> {
                val key = call.argument<String>("key")
                val value = call.argument<String>("value")
                if (key != null && value != null) {
                    prefs.edit().putString(key, value).apply()
                }
                result.success(true)
            }
            "prefsPutBool" -> {
                val key = call.argument<String>("key")
                val value = call.argument<Boolean>("value")
                if (key != null && value != null) {
                    prefs.edit().putBoolean(key, value).apply()
                }
                result.success(true)
            }
            "prefsRemove" -> {
                val key = call.argument<String>("key")
                if (key != null) {
                    prefs.edit().remove(key).apply()
                }
                result.success(true)
            }
            "setLowLatencyWifiWanted" -> {
                val wanted = call.argument<Boolean>("wanted") ?: false
                ioExecutor.execute { applyWifiLock(wanted) }
                result.success(true)
            }
            "acquireMulticastLock" -> {
                val id = nextLockId.getAndIncrement()
                runCatching {
                    val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                    val lock = wm?.createMulticastLock("VoltLiteTuyaDiscovery")?.apply {
                        setReferenceCounted(true)
                        acquire()
                    }
                    if (lock != null) multicastLocks[id] = lock
                }
                result.success(id)
            }
            "releaseMulticastLock" -> {
                val id = call.argument<Int>("id")
                if (id != null) {
                    multicastLocks.remove(id)?.let { lock ->
                        runCatching { if (lock.isHeld) lock.release() }
                    }
                }
                result.success(true)
            }
            "detectPreferredCompanionApp" -> {
                val pkg = if (isPackageInstalled(PKG_SMART_LIFE)) {
                    PKG_SMART_LIFE
                } else if (isPackageInstalled(PKG_TUYA_SMART)) {
                    PKG_TUYA_SMART
                } else {
                    PKG_SMART_LIFE
                }
                result.success(pkg)
            }
            "openCompanionApp" -> {
                val pkg = call.argument<String>("packageName") ?: PKG_SMART_LIFE
                result.success(openPackage(pkg))
            }
            "saveQrPngAndOpenCompanionApp" -> {
                val pngBytes = call.argument<ByteArray>("pngBytes")
                val pkg = call.argument<String>("packageName") ?: PKG_SMART_LIFE
                if (pngBytes != null && pngBytes.isNotEmpty()) {
                    ioExecutor.execute {
                        val saved = savePngToGallery(pngBytes)
                        runOnUiThread {
                            result.success(saved && openPackage(pkg))
                        }
                    }
                } else {
                    result.success(false)
                }
            }
            "openUrl" -> {
                val url = call.argument<String>("url").orEmpty()
                val ok = runCatching {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    applicationContext.startActivity(intent)
                    true
                }.getOrDefault(false)
                result.success(ok)
            }
            "installApk" -> {
                val path = call.argument<String>("path").orEmpty()
                val releaseTag = call.argument<String>("releaseTag").orEmpty()
                handleInstallApk(path, releaseTag, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun readAppVersion(): String = runCatching {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            applicationContext.packageManager.getPackageInfo(
                applicationContext.packageName,
                PackageManager.PackageInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            applicationContext.packageManager.getPackageInfo(applicationContext.packageName, 0)
        }
        info.versionName?.takeIf { it.isNotBlank() } ?: "2.0.0"
    }.getOrDefault("2.0.0")

    private fun isPackageInstalled(packageName: String): Boolean =
        applicationContext.packageManager.getLaunchIntentForPackage(packageName) != null

    private fun openPackage(packageName: String): Boolean = runCatching {
        val intent = applicationContext.packageManager.getLaunchIntentForPackage(packageName) ?: return false
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        applicationContext.startActivity(intent)
        true
    }.getOrDefault(false)

    private fun savePngToGallery(pngBytes: ByteArray): Boolean {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "voltlite_qr_${System.currentTimeMillis()}.png")
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/VoltLite")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = applicationContext.contentResolver
        var uri: Uri? = null
        return try {
            uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: return false
            resolver.openOutputStream(uri)?.use { out ->
                out.write(pngBytes)
                out.flush()
            } ?: run {
                runCatching { resolver.delete(uri, null, null) }
                return false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val updateValues = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                if (resolver.update(uri, updateValues, null, null) <= 0) {
                    runCatching { resolver.delete(uri, null, null) }
                    return false
                }
            }
            true
        } catch (_: Exception) {
            if (uri != null) {
                runCatching { resolver.delete(uri, null, null) }
            }
            false
        }
    }

    private fun handleInstallApk(path: String, releaseTag: String, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.exists()) {
            result.error("NOT_FOUND", "Fichier APK introuvable.", null)
            return
        }
        if (!applicationContext.packageManager.canRequestPackageInstalls()) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${applicationContext.packageName}")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            runCatching { applicationContext.startActivity(settingsIntent) }
            result.error(
                "PERMISSION_REQUIRED",
                "Autorisez l'installation d'applications inconnues pour VoltLite dans les paramètres Android, puis appuyez de nouveau sur « Installer ».",
                null
            )
            return
        }
        runCatching {
            val uri = FileProvider.getUriForFile(
                applicationContext,
                "${applicationContext.packageName}.fileprovider",
                file
            )
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            applicationContext.startActivity(installIntent)
            result.success("Installateur Android ouvert pour VoltLite $releaseTag.")
        }.onFailure { err ->
            result.error("INSTALL_FAILED", err.message ?: "Échec de l'installation.", null)
        }
    }

    private fun applyWifiLock(wanted: Boolean) {
        synchronized(wifiLockGuard) {
            if (wanted && isDestroyed) return
            runCatching {
                if (wanted) {
                    if (wifiLock == null) {
                        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                        } else {
                            @Suppress("DEPRECATION")
                            WifiManager.WIFI_MODE_FULL_HIGH_PERF
                        }
                        wifiLock = wm?.createWifiLock(mode, "VoltLiteLowLatency")?.apply {
                            setReferenceCounted(false)
                        }
                    }
                    if (wifiLock?.isHeld == false) wifiLock?.acquire()
                } else {
                    if (wifiLock?.isHeld == true) wifiLock?.release()
                    wifiLock = null
                }
            }
        }
    }

    override fun onDestroy() {
        isDestroyed = true
        ioExecutor.shutdownNow()
        applyWifiLock(false)
        for (lock in multicastLocks.values) {
            runCatching { if (lock.isHeld) lock.release() }
        }
        multicastLocks.clear()
        super.onDestroy()
    }

    private companion object {
        const val CHANNEL_NAME = "com.voltlite.app/platform"
        const val PREFS_NAME = "voltlite_prefs"
        const val PKG_SMART_LIFE = "com.tuya.smartlife"
        const val PKG_TUYA_SMART = "com.tuya.smart"
    }
}
