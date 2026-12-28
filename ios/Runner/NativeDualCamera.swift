import AVFoundation
import Flutter

/// Live preview of the back and the front camera at the same time, for dual
/// photos. One AVCaptureMultiCamSession runs both cameras, and each fills its
/// own Flutter texture. The photos are taken in Dart from the two textures,
/// one image per camera, just like the single camera's preview screenshot.
///
/// The camera plugin's own session has to be closed first: iOS runs only one
/// capture session with camera inputs at a time.
final class NativeDualCamera: NSObject {
  private static var shared: NativeDualCamera?

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyDualCamera") else { return }
    let channel = FlutterMethodChannel(
      name: "eu.twonly/dual_camera",
      binaryMessenger: registrar.messenger()
    )
    let instance = NativeDualCamera(textures: registrar.textures(), channel: channel)
    shared = instance
    channel.setMethodCallHandler { call, result in
      instance.handle(call, result: result)
    }
  }

  private let textures: FlutterTextureRegistry
  private let channel: FlutterMethodChannel
  private let sessionQueue = DispatchQueue(label: "eu.twonly.dual_camera.session")

  // Main thread only.
  private var session: AVCaptureMultiCamSession?
  private var streams: [DualCameraStream] = []
  private var observers: [NSObjectProtocol] = []
  /// Raised by every start and stop, so a start that finishes after a newer
  /// call knows it is no longer wanted.
  private var generation = 0

  private init(textures: FlutterTextureRegistry, channel: FlutterMethodChannel) {
    self.textures = textures
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSupported":
      result(Self.isSupported)
    case "start":
      start(result: result)
    case "setZoom":
      let arguments = call.arguments as? [String: Any]
      setZoom(
        front: arguments?["front"] as? Bool ?? false,
        level: arguments?["level"] as? Double ?? 1)
      result(nil)
    case "stop":
      stop { result(nil) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static var isSupported: Bool {
    AVCaptureMultiCamSession.isMultiCamSupported
      && camera(at: .back) != nil
      && camera(at: .front) != nil
  }

  private static func camera(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
    AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
  }

  // MARK: - Start and stop

  private func start(result: @escaping FlutterResult) {
    guard Self.isSupported else {
      result(FlutterError(code: "unsupported", message: "This device cannot run both cameras at once.", details: nil))
      return
    }
    // A second start replaces the first session.
    stop {}
    generation += 1
    let startGeneration = generation
    let back = DualCameraStream(textures: textures, label: "back")
    let front = DualCameraStream(textures: textures, label: "front")
    back.textureId = textures.register(back)
    front.textureId = textures.register(front)

    sessionQueue.async { [weak self] in
      guard let self else { return }
      let outcome = Result { try self.makeRunningSession(back: back, front: front) }
      DispatchQueue.main.async {
        switch outcome {
        case .success(let session) where startGeneration == self.generation:
          self.session = session
          self.streams = [back, front]
          self.observe(session)
          result([
            "back": back.info(),
            "front": front.info(),
          ])
        case .success(let session):
          self.sessionQueue.async { session.stopRunning() }
          self.unregister([back, front])
          result(FlutterError(code: "cancelled", message: "The dual camera was stopped while starting.", details: nil))
        case .failure(let error):
          self.unregister([back, front])
          result(FlutterError(code: "start_failed", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func setZoom(front: Bool, level: Double) {
    // Back first, as started.
    guard streams.count == 2, let device = streams[front ? 1 : 0].device else { return }
    sessionQueue.async { Self.zoom(device, to: level) }
  }

  private static func zoom(_ device: AVCaptureDevice, to level: Double) {
    do {
      try device.lockForConfiguration()
      device.videoZoomFactor = min(
        max(CGFloat(level), device.minAvailableVideoZoomFactor),
        device.maxAvailableVideoZoomFactor)
      device.unlockForConfiguration()
    } catch {
      NSLog("Could not zoom the dual camera: \(error)")
    }
  }

  private func stop(completion: @escaping () -> Void) {
    generation += 1
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    let session = self.session
    let streams = self.streams
    self.session = nil
    self.streams = []
    guard session != nil || !streams.isEmpty else {
      completion()
      return
    }
    sessionQueue.async { [weak self] in
      session?.stopRunning()
      // The device keeps its zoom, and the single camera expects to start at 1x.
      streams.compactMap(\.device).forEach { Self.zoom($0, to: 1) }
      DispatchQueue.main.async {
        self?.unregister(streams)
        completion()
      }
    }
  }

  private func unregister(_ streams: [DualCameraStream]) {
    for stream in streams {
      textures.unregisterTexture(stream.textureId)
    }
  }

  private func observe(_ session: AVCaptureMultiCamSession) {
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: .AVCaptureSessionRuntimeError,
        object: session,
        queue: .main
      ) { [weak self] notification in
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
        self?.channel.invokeMethod(
          "error",
          arguments: error?.localizedDescription ?? "The dual camera stopped."
        )
      }
    )
  }

  // MARK: - Session setup (session queue)

  /// Picture sizes to try, largest first. Both cameras share the hardware
  /// budget, so a device that cannot afford one tier gets the next.
  private static let sizeTiers: [(back: Int32, front: Int32)] = [
    (1920, 1280), (1280, 1280), (1280, 640),
  ]

  private func makeRunningSession(
    back: DualCameraStream,
    front: DualCameraStream
  ) throws -> AVCaptureMultiCamSession {
    var lastError: Error = DualCameraError("The cameras need more than the device can do at once.")
    for tier in Self.sizeTiers {
      let session = AVCaptureMultiCamSession()
      do {
        session.beginConfiguration()
        try add(back, position: .back, maxWidth: tier.back, to: session)
        try add(front, position: .front, maxWidth: tier.front, to: session)
        session.commitConfiguration()
      } catch {
        session.commitConfiguration()
        release(session)
        lastError = error
        continue
      }
      if session.hardwareCost > 1.0 {
        release(session)
        continue
      }
      session.startRunning()
      return session
    }
    throw lastError
  }

  /// Frees the cameras of a session that is not used, for the next try.
  private func release(_ session: AVCaptureMultiCamSession) {
    session.beginConfiguration()
    session.connections.forEach(session.removeConnection)
    session.outputs.forEach(session.removeOutput)
    session.inputs.forEach(session.removeInput)
    session.commitConfiguration()
  }

  private func add(
    _ stream: DualCameraStream,
    position: AVCaptureDevice.Position,
    maxWidth: Int32,
    to session: AVCaptureMultiCamSession
  ) throws {
    guard let device = Self.camera(at: position) else {
      throw DualCameraError("No \(stream.label) camera.")
    }
    let dimensions = try selectFormat(of: device, maxWidth: maxWidth)
    Self.zoom(device, to: 1)
    stream.device = device
    stream.minZoom = Double(device.minAvailableVideoZoomFactor)
    stream.maxZoom = Double(device.maxAvailableVideoZoomFactor)

    let input = try AVCaptureDeviceInput(device: device)
    guard session.canAddInput(input) else {
      throw DualCameraError("Cannot use the \(stream.label) camera.")
    }
    session.addInputWithNoConnections(input)

    let output = AVCaptureVideoDataOutput()
    // Flutter textures take BGRA.
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(stream, queue: stream.queue)
    guard session.canAddOutput(output) else {
      throw DualCameraError("Cannot show the \(stream.label) camera.")
    }
    session.addOutputWithNoConnections(output)

    guard
      let port = input.ports(
        for: .video,
        sourceDeviceType: device.deviceType,
        sourceDevicePosition: position
      ).first
    else {
      throw DualCameraError("The \(stream.label) camera has no video.")
    }
    let connection = AVCaptureConnection(inputPorts: [port], output: output)
    guard session.canAddConnection(connection) else {
      throw DualCameraError("Cannot connect the \(stream.label) camera.")
    }
    session.addConnection(connection)

    // The app runs in portrait, so the frames are rotated to portrait here
    // and Dart shows them as they come. The selfie is mirrored like the
    // single front camera's preview. Mirroring comes first: changing it after
    // the rotation left the selfie lying on its side, and the camera plugin
    // sets them in this order too.
    if position == .front, connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = true
    }
    if #available(iOS 17.0, *) {
      if connection.isVideoRotationAngleSupported(90) {
        connection.videoRotationAngle = 90
      }
    } else if connection.isVideoOrientationSupported {
      connection.videoOrientation = .portrait
    }
    stream.width = Int(dimensions.height)
    stream.height = Int(dimensions.width)
  }

  /// Picks the largest 16:9 format both cameras can run in together that is
  /// at most [maxWidth] wide, and makes it the device's active format.
  private func selectFormat(
    of device: AVCaptureDevice,
    maxWidth: Int32
  ) throws -> CMVideoDimensions {
    let multiCam = device.formats.filter(\.isMultiCamSupported)
    func dimensions(_ format: AVCaptureDevice.Format) -> CMVideoDimensions {
      CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    }
    let fitting = multiCam.filter { dimensions($0).width <= maxWidth }
    let wide = fitting.filter {
      let size = dimensions($0)
      return Int(size.width) * 9 == Int(size.height) * 16
    }
    let chosen =
      (wide.isEmpty ? fitting : wide).max { dimensions($0).width < dimensions($1).width }
      ?? multiCam.min { dimensions($0).width < dimensions($1).width }
    guard let chosen else {
      throw DualCameraError("This camera cannot run together with another one.")
    }
    try device.lockForConfiguration()
    device.activeFormat = chosen
    device.unlockForConfiguration()
    return dimensions(chosen)
  }
}

/// One camera's frames, handed to Flutter as a texture.
private final class DualCameraStream: NSObject, FlutterTexture,
  AVCaptureVideoDataOutputSampleBufferDelegate
{
  let label: String
  let queue: DispatchQueue
  var textureId: Int64 = 0
  /// Portrait size of the frames.
  var width = 0
  var height = 0
  var device: AVCaptureDevice?
  var minZoom = 1.0
  var maxZoom = 1.0

  private let textures: FlutterTextureRegistry
  private let lock = NSLock()
  private var latest: CVPixelBuffer?

  init(textures: FlutterTextureRegistry, label: String) {
    self.textures = textures
    self.label = label
    self.queue = DispatchQueue(label: "eu.twonly.dual_camera.\(label)")
  }

  /// What Dart needs to show the texture. The frames already come in
  /// portrait and mirrored where needed, so nothing is turned or flipped.
  func info() -> [String: Any] {
    [
      "textureId": textureId,
      "width": width,
      "height": height,
      "quarterTurns": 0,
      "mirror": false,
      "minZoom": minZoom,
      "maxZoom": maxZoom,
    ]
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let latest else { return nil }
    return Unmanaged.passRetained(latest)
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    lock.lock()
    latest = buffer
    lock.unlock()
    textures.textureFrameAvailable(textureId)
  }
}

private struct DualCameraError: LocalizedError {
  init(_ message: String) { self.message = message }
  let message: String
  var errorDescription: String? { message }
}
