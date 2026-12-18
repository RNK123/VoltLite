package com.voltlite.desktop

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.WindowPosition
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import com.voltlite.app.VoltLiteApp
import com.voltlite.app.VoltScreen
import com.voltlite.app.platform.DesktopDisplayScale
import com.voltlite.app.platform.DesktopVoltPlatform
import com.voltlite.app.platform.LocalVoltPlatform
import com.voltlite.app.ui.theme.VoltLiteTheme
import com.voltlite.app.util.DiagnosticLog
import com.voltlite.app.viewmodel.MainViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import java.awt.GraphicsEnvironment

private const val BASE_WINDOW_WIDTH_DP = 960f
private const val BASE_WINDOW_HEIGHT_DP = 720f

fun main() {
    var exitCallback: (() -> Unit)? = null
    val platform = DesktopVoltPlatform(onRestartRequested = { exitCallback?.invoke() })
    DiagnosticLog.install(platform.logDir)
    // Fast regex peek avoids initializing kotlinx.serialization before the window opens.
    val initialUserZoom = DesktopDisplayScale.peekUserZoomFast(platform.prefsFile)
    val detectedScale = DesktopDisplayScale.detectSystemScale()
    val initialWindowSize = computeInitialWindowSize(detectedScale * initialUserZoom)

    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val viewModel = MainViewModel(platform, appScope)

    application {
        val windowState = rememberWindowState(
            size = initialWindowSize,
            position = WindowPosition.Aligned(Alignment.Center)
        )
        var currentScreen by remember { mutableStateOf<VoltScreen>(VoltScreen.Home) }
        var userZoom by remember { mutableStateOf(initialUserZoom) }

        val shutdownAndExit = remember {
            {
                viewModel.close()
                appScope.cancel()
                exitApplication()
            }
        }
        exitCallback = shutdownAndExit

        DisposableEffect(Unit) {
            onDispose {
                exitCallback = null
                viewModel.close()
                appScope.cancel()
            }
        }

        Window(
            onCloseRequest = shutdownAndExit,
            state = windowState,
            title = "VoltLite",
            onPreviewKeyEvent = { event ->
                if (event.type != KeyEventType.KeyDown) return@Window false
                when {
                    event.key == Key.Escape && currentScreen !is VoltScreen.Home -> {
                        currentScreen = VoltScreen.Home
                        true
                    }
                    event.isCtrlPressed && (event.key == Key.Equals || event.key == Key.Plus || event.key == Key.NumPadAdd) -> {
                        userZoom = DesktopDisplayScale.saveUserZoom(platform.store, userZoom + DesktopDisplayScale.ZOOM_STEP)
                        true
                    }
                    event.isCtrlPressed && (event.key == Key.Minus || event.key == Key.NumPadSubtract) -> {
                        userZoom = DesktopDisplayScale.saveUserZoom(platform.store, userZoom - DesktopDisplayScale.ZOOM_STEP)
                        true
                    }
                    event.isCtrlPressed && (event.key == Key.Zero || event.key == Key.NumPad0) -> {
                        userZoom = DesktopDisplayScale.saveUserZoom(platform.store, 1.0f)
                        true
                    }
                    else -> false
                }
            }
        ) {
            val baseDensity = LocalDensity.current
            val systemScale = remember(baseDensity.density) {
                if (baseDensity.density > 1.05f) 1.0f else detectedScale
            }
            val effectiveDensity = remember(baseDensity, systemScale, userZoom) {
                Density(
                    density = baseDensity.density * systemScale * userZoom,
                    fontScale = baseDensity.fontScale
                )
            }

            CompositionLocalProvider(
                LocalVoltPlatform provides platform,
                LocalDensity provides effectiveDensity
            ) {
                VoltLiteTheme {
                    VoltLiteApp(
                        viewModel = viewModel,
                        currentScreen = currentScreen,
                        onScreenChange = { currentScreen = it }
                    )
                }
            }
        }
    }
}

private fun computeInitialWindowSize(scale: Float): DpSize {
    val safeScale = scale.coerceIn(1.0f, 2.5f)
    val bounds = runCatching {
        GraphicsEnvironment.getLocalGraphicsEnvironment().maximumWindowBounds
    }.getOrNull()
    val desiredW = BASE_WINDOW_WIDTH_DP * safeScale
    val desiredH = BASE_WINDOW_HEIGHT_DP * safeScale
    val width = if (bounds != null && bounds.width > 0) {
        minOf(desiredW, bounds.width * 0.88f)
    } else {
        desiredW
    }
    val height = if (bounds != null && bounds.height > 0) {
        minOf(desiredH, bounds.height * 0.88f)
    } else {
        desiredH
    }
    return DpSize(width.dp, height.dp)
}
