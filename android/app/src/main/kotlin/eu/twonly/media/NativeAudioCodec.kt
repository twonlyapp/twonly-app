package eu.twonly.media

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.sqrt

/**
 * Decodes voice messages for their waveform. Only the decode needs the
 * platform; Rust turns the levels into the bars the chat draws, exactly as it
 * does on iOS.
 */
object NativeAudioCodec {
    /** Matches the iOS side, so both report windows of the same length. */
    private const val LEVELS_PER_SECOND = 50
    private const val TIMEOUT_US = 10_000L

    /** A decoder that stops producing output must not hold a worker forever. */
    private const val DEADLINE_NS = 60_000_000_000L

    /**
     * Writes the RMS loudness of every 20 ms of [inputPath] to [outputPath],
     * as little-endian floats from 0 to 1.
     */
    @JvmStatic
    fun extractLevels(inputPath: String, outputPath: String): Boolean {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        return try {
            extractor.setDataSource(inputPath)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)
                    ?.startsWith("audio/") == true
            } ?: return false
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return false
            val decoder = MediaCodec.createDecoderByType(mime)
            codec = decoder
            decoder.configure(format, null, null, 0)
            decoder.start()
            val levels = Levels()
            levels.configure(format)
            if (!decode(extractor, decoder, levels)) return false
            val output = File(outputPath)
            output.parentFile?.mkdirs()
            output.writeBytes(levels.toLittleEndianBytes())
            true
        } catch (_: Throwable) {
            false
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }

    private fun decode(extractor: MediaExtractor, codec: MediaCodec, levels: Levels): Boolean {
        val info = MediaCodec.BufferInfo()
        val deadline = System.nanoTime() + DEADLINE_NS
        var inputDone = false
        while (System.nanoTime() < deadline) {
            if (!inputDone) {
                val inputIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                if (inputIndex >= 0) {
                    val buffer = codec.getInputBuffer(inputIndex) ?: return false
                    val size = extractor.readSampleData(buffer, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(
                            inputIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM
                        )
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(inputIndex, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val outputIndex = codec.dequeueOutputBuffer(info, TIMEOUT_US)
            if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                levels.configure(codec.outputFormat)
            } else if (outputIndex >= 0) {
                val buffer = codec.getOutputBuffer(outputIndex)
                if (buffer != null && info.size > 0) {
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    levels.add(buffer.slice().order(ByteOrder.nativeOrder()))
                }
                codec.releaseOutputBuffer(outputIndex, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                    levels.flush()
                    return true
                }
            }
        }
        return false
    }

    /** Accumulates PCM samples into one RMS value per window. */
    private class Levels {
        private var values = FloatArray(1024)
        private var count = 0
        private var windowSamples = 1
        private var isFloat = false
        private var sum = 0.0
        private var samples = 0

        fun configure(format: MediaFormat) {
            val sampleRate = format.getIntegerOr(MediaFormat.KEY_SAMPLE_RATE, 44_100)
            val channels = format.getIntegerOr(MediaFormat.KEY_CHANNEL_COUNT, 1)
            // Interleaved channels are averaged into the same window.
            windowSamples = (sampleRate * channels / LEVELS_PER_SECOND).coerceAtLeast(1)
            isFloat = format.getIntegerOr(
                MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT
            ) == AudioFormat.ENCODING_PCM_FLOAT
        }

        fun add(buffer: ByteBuffer) {
            if (isFloat) {
                val floats = buffer.asFloatBuffer()
                while (floats.hasRemaining()) sample(floats.get())
            } else {
                val shorts = buffer.asShortBuffer()
                while (shorts.hasRemaining()) sample(shorts.get() / 32_768f)
            }
        }

        private fun sample(value: Float) {
            sum += value * value
            samples++
            if (samples >= windowSamples) flush()
        }

        fun flush() {
            if (samples == 0) return
            if (count == values.size) values = values.copyOf(values.size * 2)
            values[count++] = sqrt(sum / samples).toFloat()
            sum = 0.0
            samples = 0
        }

        fun toLittleEndianBytes(): ByteArray {
            val bytes = ByteBuffer.allocate(count * 4).order(ByteOrder.LITTLE_ENDIAN)
            bytes.asFloatBuffer().put(values, 0, count)
            return bytes.array()
        }
    }

    private fun MediaFormat.getIntegerOr(key: String, fallback: Int): Int =
        if (containsKey(key)) getInteger(key) else fallback
}
