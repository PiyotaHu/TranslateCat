package com.muxiva.translator

import android.Manifest
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.viewmodel.compose.viewModel
import com.muxiva.translator.openeye.OpenEyeScreen
import com.muxiva.translator.ui.SettingsSheet
import com.muxiva.translator.ui.TranslatorScreen
import com.muxiva.translator.ui.theme.MuxivaGlassTheme
import com.muxiva.translator.viewmodel.TranslatorViewModel

class MainActivity : ComponentActivity() {
    private var activeVm: TranslatorViewModel? = null

    override fun onStop() {
        super.onStop()
        activeVm?.pauseForOpenEye()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        setContent {
            MuxivaGlassTheme {
                val vm: TranslatorViewModel = viewModel()
                activeVm = vm
                val state by vm.uiState.collectAsState()
                var showSettings by remember { mutableStateOf(false) }
                var showOpenEye by remember { mutableStateOf(false) }

                val permissionLauncher = rememberLauncherForActivityResult(
                    contract = ActivityResultContracts.RequestPermission(),
                ) { granted ->
                    vm.onMicPermissionChanged(granted)
                }

                LaunchedEffect(Unit) {
                    val granted = ContextCompat.checkSelfPermission(
                        this@MainActivity,
                        Manifest.permission.RECORD_AUDIO,
                    ) == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        vm.onMicPermissionChanged(true)
                    } else {
                        permissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
                    }
                }

                LaunchedEffect(showOpenEye) {
                    requestedOrientation = if (showOpenEye) {
                        ActivityInfo.SCREEN_ORIENTATION_SENSOR
                    } else {
                        ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                    }
                }

                if (showOpenEye) {
                    OpenEyeScreen(
                        config = state.config,
                        onBack = {
                            showOpenEye = false
                            vm.resumeAfterOpenEye()
                        },
                    )
                } else {
                    TranslatorScreen(
                        state = state,
                        onToggleListenThem = vm::toggleListenThem,
                        onSelectTargetLang = vm::setTargetLang,
                        onPressSpeakMe = vm::onPressSpeakMe,
                        onReleaseSpeakMe = vm::onReleaseSpeakMe,
                        onReplayLastOutbound = vm::replayLastOutbound,
                        onOpenEye = {
                            vm.pauseForOpenEye()
                            showOpenEye = true
                        },
                        onOpenSettings = { showSettings = true },
                    )
                }

                if (showSettings) {
                    SettingsSheet(
                        currentConfig = state.config,
                        usingRustCore = state.usingRustCore,
                        onDismiss = { showSettings = false },
                        onSave = vm::saveConfig,
                    )
                }
            }
        }
    }
}
