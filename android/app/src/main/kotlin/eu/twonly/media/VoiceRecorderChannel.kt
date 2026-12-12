package eu.twonly.media

import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Records voice messages as AAC in an m4a container, the format every client
 * already plays and Rust extracts waveforms from.
 */
class VoiceRecorderChannel : FlutterPlugin {
    private var channel: MethodChannel? = null
    private var context: Context? = null

    /** Preparing and finalising the file touch the disk, so not on the UI thread. */
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var recorder: MediaRecorder? = null
    private var path: String? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "eu.twonly/voice_recorder").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val target = call.argument<String>("path")
                        if (target == null) {
                            result.error("invalid_argument", "path is required", null)
                            return@setMethodCallHandler
                        }
                        worker.execute {
                            val error = start(target)
                            main.post {
                                if (error == null) {
                                    result.success(null)
                                } else {
                                    result.error("recording_failed", error, null)
                                }
                            }
                        }
                    }
                    "stop" -> worker.execute {
                        val recorded = stop()
                        main.post { result.success(recorded) }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        worker.execute { stop()?.let { File(it).delete() } }
        worker.shutdown()
        context = null
    }

    /** Returns an error message, or null once the recording runs. */
    private fun start(target: String): String? {
        stop()?.let { File(it).delete() }
        val context = context ?: return "not attached"
        val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(context)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }
        return try {
            File(target).parentFile?.mkdirs()
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            recorder.setAudioSamplingRate(44_100)
            recorder.setAudioEncodingBitRate(128_000)
            recorder.setAudioChannels(1)
            recorder.setOutputFile(target)
            recorder.prepare()
            recorder.start()
            this.recorder = recorder
            path = target
            null
        } catch (error: Exception) {
            runCatching { recorder.release() }
            File(target).delete()
            error.message ?: error.javaClass.simpleName
        }
    }

    /** Finishes the file and returns its path, or null if nothing was recorded. */
    private fun stop(): String? {
        val recorder = recorder ?: return null
        val recorded = path
        this.recorder = null
        path = null
        val complete = try {
            recorder.stop()
            true
        } catch (_: RuntimeException) {
            // Thrown when stop follows start too quickly to hold any audio.
            false
        } finally {
            runCatching { recorder.release() }
        }
        if (!complete) {
            recorded?.let { File(it).delete() }
            return null
        }
        return recorded
    }
}
