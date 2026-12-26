package eu.twonly.camera

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.camerax.CameraEffectProvider

/** Switches the live face filters on and selects one. */
class FaceFilterChannel : FlutterPlugin {
    private var channel: MethodChannel? = null
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "eu.twonly/face_filter").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    // Takes effect for the next camera that is created.
                    "setEnabled" -> {
                        val enabled = call.arguments == true
                        if (enabled && effect == null) effect = FaceFilterEffect()
                        if (!enabled) effect?.filter = 0
                        effect?.onPeople = { count ->
                            main.post { channel?.invokeMethod("people", count) }
                        }
                        CameraEffectProvider.effect = if (enabled) effect else null
                        result.success(null)
                    }
                    "select" -> {
                        effect?.filter = call.arguments as? Int ?: 0
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        effect?.filter = 0
        effect?.onPeople = null
    }

    private companion object {
        // One for the process: its thread, context and models are kept.
        var effect: FaceFilterEffect? = null
    }
}
