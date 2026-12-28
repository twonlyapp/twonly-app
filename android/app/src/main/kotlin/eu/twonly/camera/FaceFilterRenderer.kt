package eu.twonly.camera

import android.opengl.GLES11Ext
import android.opengl.GLES30.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer

/**
 * Draws a face filter onto camera frames with OpenGL ES 3.
 *
 * What to draw is decided in Rust, which also finds the face; see
 * `rust/src/services/face_filter/output.rs` for the layout of the numbers.
 * `FaceFilterRenderer.swift` is the same renderer for iOS. Everything runs on
 * the thread that owns the current EGL context.
 */
internal class FaceFilterRenderer {
    private val camera = Program(FaceFilterShaders.SCREEN_VERTEX, FaceFilterShaders.CAMERA_FRAGMENT)
    private val copy = Program(FaceFilterShaders.SCREEN_VERTEX, FaceFilterShaders.COPY_FRAGMENT)

    // Only built once a filter is used.
    private val crop by lazy { Program(FaceFilterShaders.SCREEN_VERTEX, FaceFilterShaders.CROP_FRAGMENT) }
    private val photo by lazy { Program(FaceFilterShaders.SCREEN_VERTEX, FaceFilterShaders.PHOTO_FRAGMENT) }
    private val occluder by lazy { Program(FaceFilterShaders.OCCLUDER_VERTEX, FaceFilterShaders.OCCLUDER_FRAGMENT) }
    private val solid by lazy { Program(FaceFilterShaders.SOLID_VERTEX, FaceFilterShaders.SOLID_FRAGMENT) }
    private val picture by lazy { Program(FaceFilterShaders.PICTURE_VERTEX, FaceFilterShaders.PICTURE_FRAGMENT) }
    private val paint by lazy { Program(FaceFilterShaders.PAINT_VERTEX, FaceFilterShaders.PAINT_FRAGMENT) }

    private val emptyArray = names { glGenVertexArrays(1, it, 0) }
    private val vertexArray = names { glGenVertexArrays(1, it, 0) }
    private val vertexBuffer = names { glGenBuffers(1, it, 0) }

    private var core = 0L
    private val matrix = direct(MATRIX * 4)
    private val matrixValues = FloatArray(MATRIX)
    private val pixels = direct(MAX_CROP * MAX_CROP * 4)
    private val outputBytes by lazy { direct(FaceFilterCore.outputCapacity() * 4) }
    private val output: FloatBuffer by lazy { outputBytes.asFloatBuffer() }
    private val header = FloatArray(HEADER)

    private val upright = Target()
    private val drawn = Target()
    private val crops = HashMap<Int, Target>()
    private var multisampled = 0
    private var multisampledColor = 0
    private var multisampledDepth = 0
    private var multisampledWidth = 0
    private var multisampledHeight = 0

    /** Whether filters can be drawn; without a core frames pass unchanged. */
    val hasCore get() = core != 0L

    /** How many people the last frame's filter found. */
    var people = 0
        private set

    /** How long the last frame took, which decides whether a second person gets the filter. */
    fun spent(seconds: Double) {
        if (core != 0L) FaceFilterCore.spent(core, seconds)
    }

    /** Takes over a core created on another thread. */
    fun setCore(core: Long) {
        this.core = core
    }

    fun createCameraTexture(): Int {
        val texture = names { glGenTextures(1, it, 0) }
        glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texture)
        parameters(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)
        return texture
    }

    /**
     * Draws the camera's frame to the current surface. [transform] turns, cuts
     * and mirrors it the way the surface needs it.
     */
    fun draw(cameraTexture: Int, transform: FloatArray, width: Int, height: Int, filter: Int, time: Double) {
        if (filter == 0 || core == 0L) {
            people = 0
            drawCamera(cameraTexture, transform, 0, width, height)
            return
        }

        upright.prepare(width, height)
        drawCamera(cameraTexture, transform, upright.framebuffer, width, height)
        val aspect = width.toFloat() / height
        val result = if (findFace(aspect, filter, time)) {
            drawFilter(width, height, aspect)
            drawn.texture
        } else {
            upright.texture
        }

        glBindFramebuffer(GL_FRAMEBUFFER, 0)
        glViewport(0, 0, width, height)
        copy.use()
        bindSource(result)
        drawScreen()
    }

    private fun drawCamera(texture: Int, transform: FloatArray, framebuffer: Int, width: Int, height: Int) {
        glBindFramebuffer(GL_FRAMEBUFFER, framebuffer)
        glViewport(0, 0, width, height)
        glDisable(GL_DEPTH_TEST)
        camera.use()
        glActiveTexture(GL_TEXTURE0)
        glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, texture)
        glUniform1i(camera["source"], 0)
        glUniformMatrix4fv(camera["transform"], 1, false, transform, 0)
        drawScreen()
    }

    /** Reads back what the core wants to see until it knows what to draw. */
    private fun findFace(aspect: Float, filter: Int, time: Double): Boolean {
        // At most the whole picture and two faces, one of them found just now.
        repeat(MAX_CROPS) {
            val size = FaceFilterCore.nextCrop(core, aspect, time, matrix)
            if (size > MAX_CROP) return false
            if (size > 0) readCrop(size)
            when (FaceFilterCore.process(core, pixels, size * size * 4, filter, time, outputBytes)) {
                FaceFilterCore.DONE -> {
                    output.position(0)
                    output.get(header)
                    people = header[2].toInt()
                    return header[0] > 0f
                }
                1 -> Unit
                else -> return false
            }
        }
        return false
    }

    private fun readCrop(size: Int) {
        val target = crops.getOrPut(size) { Target() }
        target.prepare(size, size)
        glBindFramebuffer(GL_FRAMEBUFFER, target.framebuffer)
        glViewport(0, 0, size, size)
        glDisable(GL_DEPTH_TEST)
        crop.use()
        bindSource(upright.texture)
        matrix.asFloatBuffer().get(matrixValues)
        glUniform1fv(crop["m"], MATRIX, matrixValues, 0)
        glUniform1f(crop["pixel"], 1f / size)
        drawScreen()
        pixels.position(0)
        glPixelStorei(GL_PACK_ALIGNMENT, 4)
        glReadPixels(0, 0, size, size, GL_RGBA, GL_UNSIGNED_BYTE, pixels)
    }

    private fun drawFilter(width: Int, height: Int, aspect: Float) {
        var end = HEADER * 4
        val parts = List(header[0].toInt()) { person ->
            val at = PEOPLE + person * PERSON
            Part(at, end, header[at].toInt(), header[at + 9].toInt(), header[at + 1].toInt()).also { end = it.end }
        }

        prepareMultisampled(width, height)
        drawn.prepare(width, height)
        glBindFramebuffer(GL_FRAMEBUFFER, multisampled)
        glViewport(0, 0, width, height)
        glDepthMask(true)
        glClear(GL_DEPTH_BUFFER_BIT)
        glDisable(GL_DEPTH_TEST)

        photo.use()
        bindSource(upright.texture)
        glUniform1fv(photo["f"], HEADER, header, 0)
        glUniform1f(photo["aspect"], aspect)
        drawScreen()

        if (parts.any { it.shown > 0 || it.painted > 0 }) {
            glBindVertexArray(vertexArray)
            glBindBuffer(GL_ARRAY_BUFFER, vertexBuffer)
            outputBytes.position(0)
            // A new store each time, so the GPU can still read the last one.
            glBufferData(GL_ARRAY_BUFFER, end, outputBytes, GL_STREAM_DRAW)
            glEnable(GL_DEPTH_TEST)
            glDepthFunc(GL_LEQUAL)
            occluder.use()
            glColorMask(false, false, false, false)
            // All of them first: people also hide what is on each other.
            for (part in parts) {
                attribute(0, 3, FLAT_STRIDE, part.start)
                glDrawArrays(GL_TRIANGLES, 0, part.hidden)
            }
            glColorMask(true, true, true, true)

            glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
            glEnable(GL_BLEND)
            glDepthMask(false)
            for (part in parts) {
                if (part.painted == 0) continue
                paint.use()
                solidAttributes(part.paintStart)
                glDrawArrays(GL_TRIANGLES, 0, part.painted)
            }
            glDepthMask(true)
            glDisable(GL_BLEND)
            for (part in parts) {
                solidAttributes(part.shownStart)
                if (header[1] == 2f) {
                    picture.use()
                    glEnable(GL_BLEND)
                    glDrawArrays(GL_TRIANGLES, 0, part.shown)
                    glDisable(GL_BLEND)
                } else {
                    drawSolid(part, aspect)
                }
            }
            glDisable(GL_DEPTH_TEST)
            glBindVertexArray(0)
            glBindBuffer(GL_ARRAY_BUFFER, 0)
        }

        glBindFramebuffer(GL_READ_FRAMEBUFFER, multisampled)
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, drawn.framebuffer)
        glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, GL_COLOR_BUFFER_BIT, GL_NEAREST)
        glInvalidateFramebuffer(GL_READ_FRAMEBUFFER, 2, intArrayOf(GL_COLOR_ATTACHMENT0, GL_DEPTH_ATTACHMENT), 0)
    }

    private fun drawSolid(part: Part, aspect: Float) {
        val at = part.header
        solid.use()
        glUniform1f(solid["furLength"], header[at + 2])
        glUniform1f(solid["aspect"], aspect)
        glUniform3f(solid["light"], header[at + 3], header[at + 4], header[at + 5])
        glUniform3f(solid["lightDirection"], header[at + 6], header[at + 7], header[at + 8])
        // Coverage has too few steps for hair the skin shows through.
        val softness = if (header[1] == 1f) GL_BLEND else GL_SAMPLE_ALPHA_TO_COVERAGE
        glEnable(softness)
        glDrawArraysInstanced(GL_TRIANGLES, 0, part.shown, FUR_SHELLS)
        glDisable(softness)
    }

    private fun drawScreen() {
        glBindVertexArray(emptyArray)
        glDrawArrays(GL_TRIANGLES, 0, 3)
        glBindVertexArray(0)
    }

    private fun attribute(index: Int, size: Int, stride: Int, offset: Int) {
        glEnableVertexAttribArray(index)
        glVertexAttribPointer(index, size, GL_FLOAT, false, stride, offset)
    }

    private fun solidAttributes(start: Int) {
        for (i in 0 until 4) attribute(i, 3, SOLID_STRIDE, start + i * 12)
        attribute(4, 2, SOLID_STRIDE, start + 48)
    }

    private fun bindSource(texture: Int) {
        glActiveTexture(GL_TEXTURE0)
        glBindTexture(GL_TEXTURE_2D, texture)
    }

    private fun prepareMultisampled(width: Int, height: Int) {
        if (width == multisampledWidth && height == multisampledHeight) return
        deleteMultisampled()
        val most = IntArray(1)
        glGetIntegerv(GL_MAX_SAMPLES, most, 0)
        val samples = minOf(4, most[0])
        multisampledColor = names { glGenRenderbuffers(1, it, 0) }
        glBindRenderbuffer(GL_RENDERBUFFER, multisampledColor)
        glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_RGBA8, width, height)
        multisampledDepth = names { glGenRenderbuffers(1, it, 0) }
        glBindRenderbuffer(GL_RENDERBUFFER, multisampledDepth)
        glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_DEPTH_COMPONENT24, width, height)
        multisampled = names { glGenFramebuffers(1, it, 0) }
        glBindFramebuffer(GL_FRAMEBUFFER, multisampled)
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, multisampledColor)
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, multisampledDepth)
        check(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) { "No multisampled target" }
        multisampledWidth = width
        multisampledHeight = height
    }

    private fun deleteMultisampled() {
        if (multisampledWidth == 0) return
        glDeleteFramebuffers(1, intArrayOf(multisampled), 0)
        glDeleteRenderbuffers(2, intArrayOf(multisampledColor, multisampledDepth), 0)
        multisampledWidth = 0
        multisampledHeight = 0
    }

    /** The GL objects go with the context; only the core is freed here. */
    fun release() {
        if (core != 0L) FaceFilterCore.destroy(core)
        core = 0L
    }

    /** One person's vertices; [header] is where their numbers are, [start] counts bytes. */
    private class Part(val header: Int, val start: Int, val hidden: Int, val painted: Int, val shown: Int) {
        val paintStart get() = start + hidden * FLAT_STRIDE
        val shownStart get() = paintStart + painted * SOLID_STRIDE
        val end get() = shownStart + shown * SOLID_STRIDE
    }

    /** A texture that can be drawn to, created again when its size changes. */
    private class Target {
        var texture = 0
            private set
        var framebuffer = 0
            private set
        private var width = 0
        private var height = 0

        fun prepare(width: Int, height: Int) {
            if (this.width == width && this.height == height) return
            if (texture != 0) {
                glDeleteTextures(1, intArrayOf(texture), 0)
                glDeleteFramebuffers(1, intArrayOf(framebuffer), 0)
            }
            texture = names { glGenTextures(1, it, 0) }
            glBindTexture(GL_TEXTURE_2D, texture)
            glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, width, height)
            parameters(GL_TEXTURE_2D)
            framebuffer = names { glGenFramebuffers(1, it, 0) }
            glBindFramebuffer(GL_FRAMEBUFFER, framebuffer)
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0)
            check(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) { "No drawing target" }
            this.width = width
            this.height = height
        }
    }

    private class Program(vertex: String, fragment: String) {
        private val id = glCreateProgram()
        private val uniforms = HashMap<String, Int>()

        init {
            val shaders = listOf(GL_VERTEX_SHADER to vertex, GL_FRAGMENT_SHADER to fragment).map { (type, source) ->
                val shader = glCreateShader(type)
                glShaderSource(shader, source)
                glCompileShader(shader)
                val status = IntArray(1)
                glGetShaderiv(shader, GL_COMPILE_STATUS, status, 0)
                check(status[0] == GL_TRUE) { "Face filter shader: ${glGetShaderInfoLog(shader)}" }
                glAttachShader(id, shader)
                shader
            }
            glLinkProgram(id)
            val status = IntArray(1)
            glGetProgramiv(id, GL_LINK_STATUS, status, 0)
            check(status[0] == GL_TRUE) { "Face filter program: ${glGetProgramInfoLog(id)}" }
            shaders.forEach(::glDeleteShader)
        }

        fun use() = glUseProgram(id)

        operator fun get(name: String): Int = uniforms.getOrPut(name) { glGetUniformLocation(id, name) }
    }

    private companion object {
        const val HEADER = 136
        const val PEOPLE = 4
        const val PERSON = 10
        const val MATRIX = 6
        const val MAX_CROP = 192
        const val MAX_CROPS = 4
        const val FLAT_STRIDE = 3 * 4
        const val SOLID_STRIDE = 14 * 4
        const val FUR_SHELLS = 14

        fun direct(bytes: Int): ByteBuffer = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())

        fun names(create: (IntArray) -> Unit): Int = IntArray(1).also(create)[0]

        fun parameters(target: Int) {
            glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_LINEAR)
            glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_LINEAR)
            glTexParameteri(target, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
            glTexParameteri(target, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
        }
    }
}
