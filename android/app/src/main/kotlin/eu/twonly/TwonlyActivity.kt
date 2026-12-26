package eu.twonly

import android.graphics.Paint
import io.flutter.embedding.android.FlutterFragmentActivity
import android.view.KeyEvent
import android.view.WindowManager
import android.view.KeyEvent.KEYCODE_VOLUME_DOWN
import android.view.KeyEvent.KEYCODE_VOLUME_UP
import io.flutter.embedding.engine.FlutterEngine
import android.content.Context
import android.content.Intent
import io.crates.keyring.Keyring
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.graphics.PaintCompat
import android.os.Bundle
import android.net.Uri
import java.io.InputStream
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.PickVisualMediaRequest
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import eu.twonly.notifications.NotificationTapChannel
import eu.twonly.notifications.NativeNotificationBridge
import eu.twonly.webxdc.WebxdcChannel
import eu.twonly.widget.WidgetRuntimeChannel
import eu.twonly.location.NativeLocation
import eu.twonly.location.LiveLocationService
import android.Manifest
import android.content.pm.PackageManager

class TwonlyActivity : FlutterFragmentActivity() {
    private var detachNotificationChannel: (() -> Unit)? = null
    override fun onStart() {
        super.onStart()
        NotificationTapChannel.setApplicationActive(true)
        NativeNotificationBridge.setApplicationActive(true)
    }

    override fun onStop() {
        NotificationTapChannel.setApplicationActive(false)
        NativeNotificationBridge.setApplicationActive(false)
        super.onStop()
        AppIconChannel.applyPending(this)
    }

    private val CHANNEL = "eu.twonly/photo_picker"
    // SharedPreferences file of android-native-keyring-store's default vault.
    private val KEYRING_VAULT = "keyring-default"
    private val emojiPaint = Paint()
    private var pendingResult: MethodChannel.Result? = null
    private val photoPickerIo = java.util.concurrent.Executors.newFixedThreadPool(4)
    private var pendingLocationPermissionResult: MethodChannel.Result? = null
    // Set while the camera listens on eu.twonly/camera_volume_keys.
    private var volumeKeySink: EventChannel.EventSink? = null
    
    private lateinit var pickMultipleMedia: ActivityResultLauncher<PickVisualMediaRequest>
    private lateinit var requestLocationPermissions: ActivityResultLauncher<Array<String>>

    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()

        // Buffer a notification tap before the Flutter engine exists so the
        // cold-start route is not lost.
        NotificationTapChannel.handleIntent(intent)
        
        pickMultipleMedia = registerForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { uris ->
            if (uris.isNotEmpty()) {
                val uriStrings = uris.map { it.toString() }
                pendingResult?.success(uriStrings)
            } else {
                pendingResult?.success(emptyList<String>())
            }
            pendingResult = null
        }
        requestLocationPermissions = registerForActivityResult(
            ActivityResultContracts.RequestMultiplePermissions(),
        ) {
            pendingLocationPermissionResult?.success(
                checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED,
            )
            pendingLocationPermissionResult = null
        }
        
        super.onCreate(savedInstanceState)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // A running webxdc app is the only thing that opens a picker from here.
        if (eu.twonly.webxdc.WebxdcView.handleActivityResult(requestCode, resultCode, data)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        NotificationTapChannel.handleIntent(intent)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val sink = volumeKeySink
        if (sink != null && (keyCode == KEYCODE_VOLUME_DOWN || keyCode == KEYCODE_VOLUME_UP)) {
            // Holding the button repeats onKeyDown; one press takes one picture.
            if (event.repeatCount == 0) sink.success(keyCode == KEYCODE_VOLUME_DOWN)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        if (!flutterEngine.plugins.has(eu.twonly.backup.BackupScheduleChannel::class.java)) {
            flutterEngine.plugins.add(eu.twonly.backup.BackupScheduleChannel())
        }

        if (!flutterEngine.plugins.has(AppIconChannel::class.java)) {
            flutterEngine.plugins.add(AppIconChannel())
        }

        if (!flutterEngine.plugins.has(ErrorReportingChannel::class.java)) {
            flutterEngine.plugins.add(ErrorReportingChannel())
        }

        if (!flutterEngine.plugins.has(eu.twonly.media.VoiceRecorderChannel::class.java)) {
            flutterEngine.plugins.add(eu.twonly.media.VoiceRecorderChannel())
        }

        if (!flutterEngine.plugins.has(eu.twonly.camera.DualCameraChannel::class.java)) {
            flutterEngine.plugins.add(eu.twonly.camera.DualCameraChannel())
        }

        if (!flutterEngine.plugins.has(eu.twonly.camera.FaceFilterChannel::class.java)) {
            flutterEngine.plugins.add(eu.twonly.camera.FaceFilterChannel())
        }

        if (!flutterEngine.plugins.has(eu.twonly.notifications.PlayServicesChannel::class.java)) {
            flutterEngine.plugins.add(eu.twonly.notifications.PlayServicesChannel())
        }

        if (!flutterEngine.plugins.has(eu.twonly.notifications.PeriodicPollChannel::class.java)) {
            flutterEngine.plugins.add(eu.twonly.notifications.PeriodicPollChannel())
        }

        Keyring.initializeNdkContext(applicationContext)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/app_info",
        ).setMethodCallHandler { call, result ->
            if (call.method != "get") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            @Suppress("DEPRECATION")
            val version = packageManager.getPackageInfo(packageName, 0).versionName ?: ""
            result.success(
                mapOf(
                    "version" to version,
                    "packageName" to packageName,
                    "osVersion" to "Android ${android.os.Build.VERSION.RELEASE}",
                    "deviceModel" to "${android.os.Build.MODEL} (${android.os.Build.BRAND})",
                ),
            )
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/screen_protection",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enable" -> window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                "disable" -> window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            result.success(null)
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/app_restart",
        ).setMethodCallHandler { call, result ->
            if (call.method != "restart") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val launch = packageManager.getLaunchIntentForPackage(packageName)
            if (launch == null) {
                result.error("restart_failed", "No launchable activity found", null)
                return@setMethodCallHandler
            }
            result.success(null)
            // Let the reply reach Dart before the engine goes away, then start
            // a fresh task and end this process so no native state survives.
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                startActivity(launch)
                Runtime.getRuntime().exit(0)
            }, 300)
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/camera_volume_keys",
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                volumeKeySink = events
            }

            override fun onCancel(arguments: Any?) {
                volumeKeySink = null
            }
        })

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/account_reset"
        ).setMethodCallHandler { call, result ->
            if (call.method != "clearPlatformData") {
                result.notImplemented()
            } else {
                try {
                    // Rust has already stopped native owners and removed its
                    // credentials. Include preferences from the old Flutter
                    // secure-storage backend and other account-specific SDKs.
                    // Keep the keyring vault file: its config entry must stay
                    // paired with the Keystore key of the same name, otherwise
                    // the next start fails with "Encryption key already exists".
                    val preferences = java.io.File(applicationInfo.dataDir, "shared_prefs")
                    preferences.listFiles()
                        ?.filter { it.extension == "xml" && it.nameWithoutExtension != KEYRING_VAULT }
                        ?.forEach { file ->
                        check(getSharedPreferences(file.nameWithoutExtension, Context.MODE_PRIVATE)
                            .edit().clear().commit()) { "Could not clear local preferences" }
                    }
                    for (name in listOf("databases", "no_backup", "app_webview")) {
                        val directory = java.io.File(applicationInfo.dataDir, name)
                        check(!directory.exists() || directory.deleteRecursively()) {
                            "Could not clear local account files"
                        }
                    }
                    // Only plugins write here, never account state, and some
                    // Android 11 devices refuse to delete these app-owned
                    // directories. Failing would strand the reset after the
                    // credentials are gone, so empty them on a best-effort basis.
                    for (directory in listOfNotNull(getExternalFilesDir(null), externalCacheDir)) {
                        directory.listFiles()?.forEach { entry ->
                            if (!entry.deleteRecursively()) {
                                android.util.Log.w("twonly", "Could not clear external file ${entry.name}")
                            }
                        }
                    }
                    val notifications = getSystemService(Context.NOTIFICATION_SERVICE)
                        as android.app.NotificationManager
                    notifications.cancelAll()
                    result.success(null)
                } catch (error: Exception) {
                    result.error("account_reset_failed", error.message, null)
                }
            }
        }


        detachNotificationChannel?.invoke()
        detachNotificationChannel = NotificationTapChannel.configure(flutterEngine, applicationContext)
        if (!flutterEngine.plugins.has(WidgetRuntimeChannel::class.java)) {
            flutterEngine.plugins.add(WidgetRuntimeChannel())
        }
        WebxdcChannel.configure(flutterEngine, this)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/emoji_picker",
        ).setMethodCallHandler { call, result ->
            if (call.method != "getSupportedEmojis") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val emoji = call.argument<List<String>>("source")
            result.success(emoji?.map { PaintCompat.hasGlyph(emojiPaint, it) })
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickImages" -> {
                    pendingResult = result
                    pickMultipleMedia.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }
                "copyUriToFile" -> {
                    val uriString = call.argument<String>("uri")
                    val destination = call.argument<String>("path")
                    if (uriString == null || destination == null) {
                        result.error("INVALID_ARGUMENT", "uri and path are required", null)
                        return@setMethodCallHandler
                    }
                    // Copying on the main thread would freeze the UI and force
                    // a gallery import to read one picture at a time.
                    photoPickerIo.execute {
                        try {
                            val input: InputStream? = contentResolver.openInputStream(Uri.parse(uriString))
                            if (input == null) {
                                runOnUiThread { result.error("UNAVAILABLE", "Could not open InputStream", null) }
                                return@execute
                            }
                            input.use { source ->
                                java.io.File(destination).outputStream().use { source.copyTo(it, 64 * 1024) }
                            }
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("ERROR", e.message, null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "eu.twonly/location_metadata",
        ).setMethodCallHandler { call, result ->
            if (call.method == "startLiveLocation" || call.method == "stopLiveLocation") {
                try {
                    if (call.method == "startLiveLocation") {
                        LiveLocationService.start(this, call.arguments as Map<*, *>)
                    } else {
                        LiveLocationService.stop(this, call.argument<String>("session_id")!!)
                    }
                    result.success(true)
                } catch (error: Exception) {
                    result.error("location_service_failed", error.message, null)
                }
                return@setMethodCallHandler
            }
            if (call.method == "hasPrecisePermission") {
                result.success(NativeLocation.hasPrecisePermission())
                return@setMethodCallHandler
            }
            if (call.method == "isLocationEnabled") {
                val manager = getSystemService(android.location.LocationManager::class.java)
                result.success(manager != null && androidx.core.location.LocationManagerCompat.isLocationEnabled(manager))
                return@setMethodCallHandler
            }
            if (call.method == "openLocationSettings") {
                result.success(runCatching {
                    startActivity(Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                }.isSuccess)
                return@setMethodCallHandler
            }
            if (call.method != "requestPrecisePermission") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                result.success(true)
            } else if (pendingLocationPermissionResult != null) {
                result.error("request_in_progress", "A location permission request is already open.", null)
            } else {
                pendingLocationPermissionResult = result
                requestLocationPermissions.launch(
                    arrayOf(
                        Manifest.permission.ACCESS_COARSE_LOCATION,
                        Manifest.permission.ACCESS_FINE_LOCATION,
                    ),
                )
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        detachNotificationChannel?.invoke()
        detachNotificationChannel = null
        WebxdcChannel.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
