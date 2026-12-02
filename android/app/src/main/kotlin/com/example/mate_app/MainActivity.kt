package com.example.mate_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.ar.core.ArCoreApk
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    private val arSystemChannelName = "com.example.mate_app/ar_system"
    private val duckSystemChannelName = "com.example.mate_app/duck_system"
    private val cameraRequestCode = 2001
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "ar_ground_pin_view",
            ArGroundPinViewFactory(messenger, this)
        )

        MethodChannel(messenger, arSystemChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestCameraPermission" -> {
                    val granted = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.CAMERA
                    ) == PackageManager.PERMISSION_GRANTED
                    if (granted) {
                        result.success(true)
                    } else {
                        pendingPermissionResult?.success(false)
                        pendingPermissionResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.CAMERA),
                            cameraRequestCode
                        )
                    }
                }
                "checkArCoreSupport" -> {
                    val status = try {
                        val availability = ArCoreApk.getInstance().checkAvailability(this)
                        when {
                            availability.isTransient -> "transient"
                            availability.isSupported -> "supported"
                            else -> "unsupported"
                        }
                    } catch (_: Exception) {
                        "unsupported"
                    }
                    result.success(status)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, duckSystemChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "isAccessibilityEnabled" -> {
                    result.success(DuckAccessibilityService.isServiceEnabled(this))
                }
                "openAccessibilitySettings" -> {
                    val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                }
                "getLedgesCachePath" -> {
                    val file = File(cacheDir, DuckAccessibilityService.LEDGES_FILE_NAME)
                    result.success(file.absolutePath)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == cameraRequestCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }
}
