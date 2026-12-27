package eu.twonly.camera

import java.nio.ByteBuffer

/**
 * Finds the face and decides what a filter draws; see
 * `rust/src/services/face_filter`. A core is used by one thread at a time, and
 * every buffer is direct and in native byte order.
 */
internal object FaceFilterCore {
    /** The output is complete. */
    const val DONE = 0

    init {
        System.loadLibrary("rust_lib_twonly")
    }

    /** Length of the output in floats. */
    @JvmStatic external fun outputCapacity(): Int

    /** 0 when the core could not start. */
    @JvmStatic external fun create(): Long

    @JvmStatic external fun destroy(core: Long)

    /** Tells how long the last frame took. */
    @JvmStatic external fun spent(core: Long, seconds: Double)

    /** Writes the 6 floats of the crop's matrix, returns its edge or 0. */
    @JvmStatic external fun nextCrop(core: Long, aspect: Float, time: Double, matrix: ByteBuffer): Int

    /** [DONE], 1 to read another crop of the same frame, or -1 on failure. */
    @JvmStatic external fun process(
        core: Long,
        rgba: ByteBuffer,
        length: Int,
        filter: Int,
        time: Double,
        output: ByteBuffer,
    ): Int
}
