package com.openvibes.hostdeck

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.openvibes.hostdeck.ui.HostdeckApp
import com.openvibes.hostdeck.ui.HostdeckTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val model: HostdeckViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )

        lifecycle.addObserver(
            LifecycleEventObserver { _, event ->
                if (event == Lifecycle.Event.ON_STOP) {
                    model.onAppBackgrounded()
                }
            }
        )

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                model.runForegroundLoop()
            }
        }

        setContent {
            HostdeckTheme {
                BackHandler(enabled = model.tab != DeckTab.Control) {
                    model.selectTab(DeckTab.Control)
                }
                HostdeckApp(model)
            }
        }
    }
}
