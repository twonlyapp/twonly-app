import AVFoundation
import Flutter

/// Matches the Android side, so both report windows of the same length.
private let audioLevelsPerSecond: Double = 50

/// Writes the RMS loudness of every 20 ms of a voice message as little-endian
/// floats from 0 to 1. Only the decode needs the platform; Rust turns the
/// levels into the bars the chat draws, exactly as it does on Android.
@_cdecl("twonly_extract_audio_levels")
public func twonlyExtractAudioLevels(
  _ input: UnsafePointer<CChar>?,
  _ output: UnsafePointer<CChar>?
) -> Bool {
  guard let input, let output else { return false }
  do {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: String(cString: input)))
    // The processing format is always deinterleaved 32-bit float.
    let format = file.processingFormat
    let channels = Int(format.channelCount)
    let window = max(1, Int(format.sampleRate / audioLevelsPerSecond))
    guard channels > 0,
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)
    else { return false }

    var levels: [Float] = []
    var sum: Float = 0
    var frames = 0
    while file.framePosition < file.length {
      try file.read(into: buffer)
      let length = Int(buffer.frameLength)
      if length == 0 { break }
      guard let data = buffer.floatChannelData else { return false }
      for frame in 0..<length {
        var square: Float = 0
        for channel in 0..<channels {
          let sample = data[channel][frame]
          square += sample * sample
        }
        sum += square / Float(channels)
        frames += 1
        if frames == window {
          levels.append((sum / Float(frames)).squareRoot())
          sum = 0
          frames = 0
        }
      }
    }
    if frames > 0 {
      levels.append((sum / Float(frames)).squareRoot())
    }

    var bytes = Data(capacity: levels.count * 4)
    for level in levels {
      withUnsafeBytes(of: level.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
    }
    let outputURL = URL(fileURLWithPath: String(cString: output))
    try FileManager.default.createDirectory(
      at: outputURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try bytes.write(to: outputURL, options: .atomic)
    return true
  } catch {
    return false
  }
}

/// Records voice messages as AAC in an m4a container, the format every client
/// already plays and Rust extracts waveforms from.
enum NativeVoiceRecorderChannel {
  private static var recorder: AVAudioRecorder?

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyVoiceRecorder") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "eu.twonly/voice_recorder",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "start":
        guard let arguments = call.arguments as? [String: Any],
          let path = arguments["path"] as? String
        else {
          result(
            FlutterError(code: "invalid_argument", message: "path is required", details: nil))
          return
        }
        do {
          try start(path: path)
          result(nil)
        } catch {
          result(
            FlutterError(
              code: "recording_failed", message: error.localizedDescription, details: nil))
        }
      case "stop":
        result(stop())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func start(path: String) throws {
    if let previous = stop() {
      try? FileManager.default.removeItem(atPath: previous)
    }
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothHFP])
    try session.setActive(true)

    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: 44_100,
      AVNumberOfChannelsKey: 1,
      AVEncoderBitRateKey: 128_000,
      AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]
    let recorder = try AVAudioRecorder(url: url, settings: settings)
    guard recorder.record() else {
      throw NSError(
        domain: "eu.twonly.voice_recorder", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "The recorder did not start"])
    }
    self.recorder = recorder
  }

  /// Finishes the file and returns its path, or nil if nothing was recorded.
  private static func stop() -> String? {
    guard let recorder else { return nil }
    self.recorder = nil
    recorder.stop()
    return recorder.url.path
  }
}
