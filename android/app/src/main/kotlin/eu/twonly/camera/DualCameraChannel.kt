package eu.twonly.camera

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.camera.core.Camera
import androidx.camera.core.CameraInfo
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraState
import androidx.camera.core.ConcurrentCamera
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executor

/**
 * Live preview of the back and the front camera at the same time, for dual
 * photos. CameraX binds both cameras in concurrent mode, and each fills its own
 * Flutter texture. The photos are taken in Dart from the two textures, one image
 * per camera, just like the single camera's preview screenshot.
 *
 * The camera plugin's own camera has to be closed first: concurrent mode needs
 * the camera provider to itself.
 */
class DualCameraChannel : FlutterPlugin, ActivityAware {
    private var channel: MethodChannel? = null
    private var context: Context? = null
    private var textures: TextureRegistry? = null
    private var lifecycleOwner: LifecycleOwner? = null

    // Main thread only.
    private var provider: ProcessCameraProvider? = null
    private var streams: List<Stream> = emptyList()
    private var cameras: List<Camera> = emptyList()
    private var stateObservers: List<Pair<LiveData<CameraState>, Observer<CameraState>>> = emptyList()

    /** Raised by every start and stop, so a start that finishes after a newer call knows it is no longer wanted. */
    private var generation = 0

    private class Stream(
        val preview: Preview,
        val producer: TextureRegistry.SurfaceProducer,
        val front: Boolean,
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        textures = binding.textureRegistry
        channel = MethodChannel(binding.binaryMessenger, "eu.twonly/dual_camera").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> withProvider(
                        onReady = { result.success(concurrentPair(it) != null) },
                        onError = { result.success(false) },
                    )
                    "start" -> start(result)
                    "setZoom" -> {
                        setZoom(
                            front = call.argument<Boolean>("front") ?: false,
                            level = (call.argument<Double>("level") ?: 1.0).toFloat(),
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        stop()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stop()
        channel?.setMethodCallHandler(null)
        channel = null
        textures = null
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        lifecycleOwner = binding.activity as? LifecycleOwner
    }

    override fun onDetachedFromActivityForConfigChanges() {
        stop()
        lifecycleOwner = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        stop()
        lifecycleOwner = null
    }

    private val mainExecutor: Executor?
        get() = context?.let { ContextCompat.getMainExecutor(it) }

    private fun withProvider(onReady: (ProcessCameraProvider) -> Unit, onError: (Throwable) -> Unit) {
        val context = context
        val executor = mainExecutor
        if (context == null || executor == null || !hasConcurrentCameraFeature(context)) {
            onError(IllegalStateException("Concurrent cameras are not available"))
            return
        }
        provider?.let {
            onReady(it)
            return
        }
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            try {
                val instance = future.get()
                provider = instance
                onReady(instance)
            } catch (error: Exception) {
                onError(error)
            }
        }, executor)
    }

    private fun hasConcurrentCameraFeature(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_CONCURRENT)

    /** A back and a front camera the device can run together, if it has one. */
    private fun concurrentPair(provider: ProcessCameraProvider): Pair<CameraInfo, CameraInfo>? {
        for (combination in provider.availableConcurrentCameraInfos) {
            val back = combination.firstOrNull { it.lensFacing == CameraSelector.LENS_FACING_BACK }
            val front = combination.firstOrNull { it.lensFacing == CameraSelector.LENS_FACING_FRONT }
            if (back != null && front != null) return back to front
        }
        return null
    }

    private fun start(result: MethodChannel.Result) {
        // A second start replaces the first one.
        stop()
        val startGeneration = generation
        withProvider(
            onReady = { provider ->
                if (startGeneration != generation) {
                    result.error("cancelled", "The dual camera was stopped while starting.", null)
                    return@withProvider
                }
                try {
                    result.success(bind(provider))
                } catch (error: Exception) {
                    Log.w(TAG, "Could not start the dual camera", error)
                    stop()
                    result.error("start_failed", error.message ?: error.toString(), null)
                }
            },
            onError = { error ->
                result.error("unsupported", error.message ?: error.toString(), null)
            },
        )
    }

    private fun bind(provider: ProcessCameraProvider): Map<String, Any> {
        val owner = lifecycleOwner ?: throw IllegalStateException("No activity for the camera")
        val textures = textures ?: throw IllegalStateException("No Flutter engine")
        val executor = mainExecutor ?: throw IllegalStateException("No Flutter engine")
        val (backInfo, frontInfo) = concurrentPair(provider)
            ?: throw IllegalStateException("This device cannot run both cameras at once")

        val back = createStream(textures, executor, front = false)
        val front = createStream(textures, executor, front = true)
        streams = listOf(back, front)

        // Concurrent mode needs the provider to itself.
        provider.unbindAll()
        val concurrent: ConcurrentCamera = provider.bindToLifecycle(
            listOf(
                ConcurrentCamera.SingleCameraConfig(
                    backInfo.cameraSelector,
                    UseCaseGroup.Builder().addUseCase(back.preview).build(),
                    owner,
                ),
                ConcurrentCamera.SingleCameraConfig(
                    frontInfo.cameraSelector,
                    UseCaseGroup.Builder().addUseCase(front.preview).build(),
                    owner,
                ),
            ),
        )
        cameras = concurrent.cameras
        stateObservers = concurrent.cameras.map { camera ->
            val observer = Observer<CameraState> { state ->
                val error = state.error ?: return@Observer
                if (error.type == CameraState.ErrorType.CRITICAL) {
                    channel?.invokeMethod("error", "Camera error ${error.code}")
                }
            }
            camera.cameraInfo.cameraState.observe(owner, observer)
            camera.cameraInfo.cameraState to observer
        }
        return mapOf("back" to describe(back, backInfo), "front" to describe(front, frontInfo))
    }

    /** Only the newest request counts: CameraX cancels the ones before it. */
    private fun setZoom(front: Boolean, level: Float) {
        val camera = camera(front) ?: return
        val range = camera.cameraInfo.zoomState.value ?: return
        camera.cameraControl.setZoomRatio(level.coerceIn(range.minZoomRatio, range.maxZoomRatio))
    }

    private fun camera(front: Boolean): Camera? {
        val facing = if (front) CameraSelector.LENS_FACING_FRONT else CameraSelector.LENS_FACING_BACK
        return cameras.firstOrNull { it.cameraInfo.lensFacing == facing }
    }

    private fun createStream(
        textures: TextureRegistry,
        executor: Executor,
        front: Boolean,
    ): Stream {
        // Concurrent cameras are limited to about 720p each.
        val selector = ResolutionSelector.Builder()
            .setAspectRatioStrategy(AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY)
            .setResolutionStrategy(
                ResolutionStrategy(
                    Size(1280, 720),
                    ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER,
                ),
            )
            .build()
        val preview = Preview.Builder()
            .setResolutionSelector(selector)
            .setTargetRotation(Surface.ROTATION_0)
            .build()
        val producer = textures.createSurfaceProducer()
        preview.setSurfaceProvider(executor) { request ->
            producer.setSize(request.resolution.width, request.resolution.height)
            request.provideSurface(producer.surface, executor) {}
        }
        return Stream(preview, producer, front)
    }

    /**
     * What Dart needs to show the texture upright. When Flutter's surface does
     * not apply the camera's rotation itself, Dart turns the frames by the
     * camera's rotation and mirrors the selfie, like the camera plugin does.
     */
    private fun describe(stream: Stream, info: CameraInfo): Map<String, Any> {
        val resolution = stream.preview.resolutionInfo?.resolution
            ?: throw IllegalStateException("The camera did not report a preview size")
        val rotation = stream.preview.resolutionInfo?.rotationDegrees
            ?: info.getSensorRotationDegrees(Surface.ROTATION_0)
        val zoomState = camera(stream.front)?.cameraInfo?.zoomState?.value
        val zoom = mapOf(
            "minZoom" to (zoomState?.minZoomRatio ?: 1f).toDouble(),
            "maxZoom" to (zoomState?.maxZoomRatio ?: 1f).toDouble(),
        )
        return zoom + if (stream.producer.handlesCropAndRotation()) {
            mapOf(
                "textureId" to stream.producer.id(),
                "width" to if (rotation % 180 == 0) resolution.width else resolution.height,
                "height" to if (rotation % 180 == 0) resolution.height else resolution.width,
                "quarterTurns" to 0,
                "mirror" to false,
            )
        } else {
            mapOf(
                "textureId" to stream.producer.id(),
                "width" to resolution.width,
                "height" to resolution.height,
                "quarterTurns" to rotation / 90,
                "mirror" to stream.front,
            )
        }
    }

    private fun stop() {
        generation++
        for ((state, observer) in stateObservers) state.removeObserver(observer)
        stateObservers = emptyList()
        cameras = emptyList()
        val current = streams
        streams = emptyList()
        if (current.isEmpty()) return
        try {
            provider?.unbindAll()
        } catch (error: Exception) {
            Log.w(TAG, "Could not unbind the dual camera", error)
        }
        for (stream in current) {
            stream.producer.release()
        }
    }

    private companion object {
        const val TAG = "DualCameraChannel"
    }
}
