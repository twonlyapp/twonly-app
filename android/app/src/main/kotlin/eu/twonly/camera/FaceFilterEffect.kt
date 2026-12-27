package eu.twonly.camera

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import androidx.camera.core.CameraEffect
import androidx.camera.core.SurfaceOutput
import androidx.camera.core.SurfaceProcessor
import androidx.camera.core.SurfaceRequest
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/**
 * Puts the selected face filter on everything the camera shows and records.
 *
 * CameraX hands the camera's frames in and says where they have to go: to the
 * preview, or to the preview and the recorder at once. It also turns and
 * mirrors them, so with this effect the preview always arrives upright.
 */
internal class FaceFilterEffect private constructor(private val processor: Processor) :
    CameraEffect(
        PREVIEW or VIDEO_CAPTURE,
        processor.executor,
        processor,
        { error -> Log.w(TAG, "Face filter effect failed", error) },
    ) {

    constructor() : this(Processor())

    /** The filter to draw, 0 for none. */
    var filter: Int
        get() = processor.filter
        set(value) {
            processor.filter = value
            if (value != 0) processor.loadCore()
        }

    /** Called on the effect's thread when another number of people is found. */
    var onPeople: ((Int) -> Unit)?
        get() = processor.onPeople
        set(value) {
            processor.onPeople = value
        }

    /**
     * Starts the renderer and says whether this phone can run it, on the
     * effect's thread. An effect that cannot draw would leave the camera black.
     */
    fun prepare(onReady: (Boolean) -> Unit) = processor.start(onReady)

    private class Processor : SurfaceProcessor {
        private val thread = HandlerThread("face-filter").apply { start() }
        private val handler = Handler(thread.looper)
        private val loader = Executors.newSingleThreadExecutor()
        val executor = Executor { task -> handler.post(task) }

        @Volatile var filter = 0
        @Volatile var onPeople: ((Int) -> Unit)? = null

        // Only used on [thread] from here on.
        private var egl: Egl? = null
        private var renderer: FaceFilterRenderer? = null
        private var coreRequested = false
        private val outputs = HashMap<SurfaceOutput, EGLSurface>()
        private val cameraTransform = FloatArray(16)
        private val outputTransform = FloatArray(16)
        private var failedFrames = 0
        private var people = 0

        /** Loading the models takes a moment, so it does not hold up frames. */
        fun loadCore() {
            handler.post {
                if (coreRequested) return@post
                coreRequested = true
                loader.execute {
                    val core = FaceFilterCore.create()
                    handler.post { prepare().setCore(core) }
                }
            }
        }

        fun start(onReady: (Boolean) -> Unit) {
            handler.post {
                val ready = try {
                    prepare()
                    true
                } catch (error: RuntimeException) {
                    Log.w(TAG, "No face filters on this phone", error)
                    false
                }
                onReady(ready)
            }
        }

        private fun prepare(): FaceFilterRenderer {
            renderer?.let { return it }
            egl = egl ?: Egl()
            return FaceFilterRenderer().also { renderer = it }
        }

        override fun onInputSurface(request: SurfaceRequest) {
            val renderer = try {
                prepare()
            } catch (error: RuntimeException) {
                Log.e(TAG, "Could not start the face filter renderer", error)
                request.willNotProvideSurface()
                return
            }
            val egl = checkNotNull(egl)
            egl.makeCurrent()
            val texture = renderer.createCameraTexture()
            val input = SurfaceTexture(texture)
            input.setDefaultBufferSize(request.resolution.width, request.resolution.height)
            val surface = Surface(input)
            var open = true
            input.setOnFrameAvailableListener({
                if (open) onFrame(input, texture)
            }, handler)
            request.provideSurface(surface, executor) {
                open = false
                input.setOnFrameAvailableListener(null)
                input.release()
                surface.release()
                egl.makeCurrent()
                android.opengl.GLES30.glDeleteTextures(1, intArrayOf(texture), 0)
            }
        }

        override fun onOutputSurface(output: SurfaceOutput) {
            val surface = output.getSurface(executor) {
                outputs.remove(output)?.let { egl?.destroy(it) }
                output.close()
            }
            try {
                prepare()
                outputs[output] = checkNotNull(egl).createSurface(surface)
            } catch (error: RuntimeException) {
                Log.e(TAG, "Could not draw to the camera output", error)
                output.close()
            }
        }

        private fun onFrame(input: SurfaceTexture, texture: Int) {
            val egl = egl ?: return
            val renderer = renderer ?: return
            egl.makeCurrent()
            input.updateTexImage()
            input.getTransformMatrix(cameraTransform)
            val timestamp = input.timestamp
            var spent = 0L
            for ((output, surface) in outputs.entries.toList()) {
                try {
                    if (!egl.makeCurrent(surface)) continue
                    output.updateTransformMatrix(outputTransform, cameraTransform)
                    val start = System.nanoTime()
                    renderer.draw(
                        texture,
                        outputTransform,
                        output.size.width,
                        output.size.height,
                        filter,
                        timestamp / 1e9,
                    )
                    // Showing it is left out: it may wait for the screen.
                    spent += System.nanoTime() - start
                    egl.show(surface, timestamp)
                    if (renderer.people != people) {
                        people = renderer.people
                        onPeople?.invoke(people)
                    }
                } catch (error: RuntimeException) {
                    // A frame without its filter is better than no camera.
                    if (failedFrames++ == 0) Log.e(TAG, "Could not draw a face filter", error)
                    if (filter != 0) filter = 0
                }
            }
            if (filter != 0) renderer.spent(spent / 1e9)
        }
    }

    /** The OpenGL context of the processor's thread. */
    private class Egl {
        private val display: EGLDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        private val config: EGLConfig
        private val context: EGLContext
        private val idle: EGLSurface

        init {
            val version = IntArray(2)
            check(EGL14.eglInitialize(display, version, 0, version, 1)) { "No EGL display" }
            val configs = arrayOfNulls<EGLConfig>(1)
            val count = IntArray(1)
            val wanted = intArrayOf(
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
                // Recorders only take surfaces drawn with this.
                EGLExt.EGL_RECORDABLE_ANDROID, 1,
                EGL14.EGL_NONE,
            )
            check(EGL14.eglChooseConfig(display, wanted, 0, configs, 0, 1, count, 0) && count[0] > 0) {
                "No EGL config"
            }
            config = checkNotNull(configs[0])
            context = EGL14.eglCreateContext(
                display,
                config,
                EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE),
                0,
            )
            check(context != EGL14.EGL_NO_CONTEXT) { "No OpenGL ES 3 context" }
            idle = EGL14.eglCreatePbufferSurface(
                display,
                config,
                intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE),
                0,
            )
            check(makeCurrent()) { "Could not use the OpenGL context" }
        }

        fun makeCurrent(surface: EGLSurface = idle): Boolean =
            EGL14.eglMakeCurrent(display, surface, surface, context)

        fun createSurface(surface: Surface): EGLSurface {
            val created = EGL14.eglCreateWindowSurface(
                display,
                config,
                surface,
                intArrayOf(EGL14.EGL_NONE),
                0,
            )
            check(created != null && created != EGL14.EGL_NO_SURFACE) { "No EGL surface" }
            return created
        }

        fun show(surface: EGLSurface, timestamp: Long) {
            EGLExt.eglPresentationTimeANDROID(display, surface, timestamp)
            EGL14.eglSwapBuffers(display, surface)
        }

        fun destroy(surface: EGLSurface) {
            // A current surface would only be destroyed later.
            makeCurrent()
            EGL14.eglDestroySurface(display, surface)
        }
    }

    private companion object {
        const val TAG = "FaceFilterEffect"
    }
}
