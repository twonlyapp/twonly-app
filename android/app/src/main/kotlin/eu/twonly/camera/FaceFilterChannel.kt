package eu.twonly.camera

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.camerax.CameraEffectProvider

/** Prepares the live face filters and selects one. */
class FaceFilterChannel : FlutterPlugin {
    private var channel: MethodChannel? = null
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "eu.twonly/face_filter").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    // Before the first camera is created, which has to know the
                    // effect. Answers whether this phone can draw filters.
                    "prepare" -> {
                        val effect = effect ?: FaceFilterEffect().also { effect = it }
                        effect.onPeople = { count ->
                            main.post { channel?.invokeMethod("people", count) }
                        }
                        effect.prepare { ready ->
                            main.post {
                                CameraEffectProvider.effect = if (ready) effect else null
                                result.success(ready)
                            }
                        }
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
