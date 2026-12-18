package com.voltlite.app

import android.app.Application
import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.voltlite.app.platform.AndroidVoltPlatform
import com.voltlite.app.platform.LocalVoltPlatform
import com.voltlite.app.ui.theme.VoltLiteTheme
import com.voltlite.app.util.DiagnosticLog
import com.voltlite.app.viewmodel.MainViewModel

class AndroidVoltLiteViewModel(application: Application) : AndroidViewModel(application) {
    val platform = AndroidVoltPlatform(application.applicationContext, viewModelScope)
    val shared = MainViewModel(platform, viewModelScope)

    override fun onCleared() {
        shared.close()
        super.onCleared()
    }
}

class MainActivity : ComponentActivity() {

    private val holder: AndroidVoltLiteViewModel by viewModels()

    override fun onStart() {
        super.onStart()
        holder.shared.setForeground(true)
    }

    override fun onResume() {
        super.onResume()
        holder.shared.onAppResumed()
    }

    override fun onPause() {
        holder.shared.onAppPaused()
        super.onPause()
    }

    override fun onStop() {
        holder.shared.setForeground(false)
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        DiagnosticLog.install(holder.platform.logDir)
        val darkBar = SystemBarStyle.dark(Color.TRANSPARENT)
        enableEdgeToEdge(statusBarStyle = darkBar, navigationBarStyle = darkBar)
        setContent {
            CompositionLocalProvider(LocalVoltPlatform provides holder.platform) {
                VoltLiteTheme {
                    var currentScreen by remember { mutableStateOf<VoltScreen>(VoltScreen.Home) }
                    BackHandler(enabled = currentScreen !is VoltScreen.Home) {
                        currentScreen = VoltScreen.Home
                    }
                    VoltLiteApp(
                        viewModel = holder.shared,
                        currentScreen = currentScreen,
                        onScreenChange = { currentScreen = it }
                    )
                }
            }
        }
    }
}
