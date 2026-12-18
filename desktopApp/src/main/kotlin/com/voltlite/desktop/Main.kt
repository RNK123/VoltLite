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
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.WindowPosition
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import com.voltlite.app.VoltLiteApp
import com.voltlite.app.VoltScreen
import com.voltlite.app.platform.DesktopVoltPlatform
import com.voltlite.app.platform.LocalVoltPlatform
import com.voltlite.app.ui.theme.VoltLiteTheme
import com.voltlite.app.util.DiagnosticLog
import com.voltlite.app.viewmodel.MainViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel

fun main() {
    val platform = DesktopVoltPlatform()
    DiagnosticLog.install(platform.logDir)
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val viewModel = MainViewModel(platform, appScope)

    application {
        val windowState = rememberWindowState(
            size = DpSize(960.dp, 720.dp),
            position = WindowPosition.Aligned(Alignment.Center)
        )
        var currentScreen by remember { mutableStateOf<VoltScreen>(VoltScreen.Home) }

        DisposableEffect(Unit) {
            onDispose {
                viewModel.close()
                appScope.cancel()
            }
        }

        Window(
            onCloseRequest = {
                viewModel.close()
                appScope.cancel()
                exitApplication()
            },
            state = windowState,
            title = "VoltLite",
            onPreviewKeyEvent = { event ->
                if (event.type == KeyEventType.KeyDown && event.key == Key.Escape && currentScreen !is VoltScreen.Home) {
                    currentScreen = VoltScreen.Home
                    true
                } else {
                    false
                }
            }
        ) {
            CompositionLocalProvider(LocalVoltPlatform provides platform) {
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
