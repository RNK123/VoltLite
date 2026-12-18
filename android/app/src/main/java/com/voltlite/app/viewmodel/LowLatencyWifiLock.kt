package com.voltlite.app.viewmodel

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * Thread-safe manager for Android's low-latency [WifiManager.WifiLock], keeping
 * `getSystemService` and binder IPC off the main thread during Activity transitions.
 */
internal class LowLatencyWifiLock(
    private val appContext: Context,
    private val scope: CoroutineScope
) {
    private val guard = Any()
    private var lock: WifiManager.WifiLock? = null

    @Volatile
    private var wanted: Boolean = false

    fun setWanted(acquire: Boolean) {
        wanted = acquire
        scope.launch(Dispatchers.IO) { applyState() }
    }

    fun markReleased() {
        wanted = false
    }

    fun applyState() {
        synchronized(guard) {
            runCatching {
                if (wanted) {
                    if (lock == null) {
                        val wm = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                        } else {
                            @Suppress("DEPRECATION")
                            WifiManager.WIFI_MODE_FULL_HIGH_PERF
                        }
                        lock = wm?.createWifiLock(mode, LOCK_TAG)?.apply {
                            setReferenceCounted(false)
                        }
                    }
                    if (lock?.isHeld == false) {
                        lock?.acquire()
                    }
                } else {
                    if (lock?.isHeld == true) {
                        lock?.release()
                    }
                    lock = null
                }
            }
        }
    }

    private companion object {
        const val LOCK_TAG = "VoltLiteLowLatency"
    }
}
