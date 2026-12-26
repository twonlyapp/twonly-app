import Flutter
import camera_avfoundation

/// Switches the live face filters on and selects one.
enum FaceFilterChannel {
  private static let loader = DispatchQueue(label: "eu.twonly.face_filter.loader")
  private static let state = State()

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyFaceFilter") else { return }
    let channel = FlutterMethodChannel(
      name: "eu.twonly/face_filter",
      binaryMessenger: registrar.messenger()
    )
    state.onPeople = { count in
      DispatchQueue.main.async { channel.invokeMethod("people", arguments: count) }
    }
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setEnabled":
        // iOS needs no preparation: frames are only touched with a filter.
        if call.arguments as? Bool != true { select(0) }
        result(nil)
      case "select":
        select(Int32(call.arguments as? Int ?? 0))
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func select(_ filter: Int32) {
    state.filter = filter
    guard filter != 0 else {
      CameraFrameFilter.current = nil
      state.found(0)
      return
    }
    CameraFrameFilter.current = { frame, time in
      guard let renderer = state.renderer else { return nil }
      let filtered = renderer.render(frame, filter: state.filter, time: time)
      state.found(renderer.people)
      return filtered
    }
    // Loading the models takes a moment, so it does not hold up frames.
    loader.async {
      if state.renderer == nil { state.renderer = FaceFilterRenderer() }
    }
  }

  /// Shared by the main thread, the loader and the camera's queue.
  private final class State {
    private let lock = NSLock()
    private var currentFilter: Int32 = 0
    private var currentRenderer: FaceFilterRenderer?
    private var people = 0
    /// Set once, before the first frame.
    var onPeople: ((Int) -> Void)?

    /// Passes on how many people are in the picture when that changes.
    func found(_ count: Int) {
      let changed = lock.withLock {
        defer { people = count }
        return people != count
      }
      if changed { onPeople?(count) }
    }

    var filter: Int32 {
      get { lock.withLock { currentFilter } }
      set { lock.withLock { currentFilter = newValue } }
    }

    var renderer: FaceFilterRenderer? {
      get { lock.withLock { currentRenderer } }
      set { lock.withLock { currentRenderer = newValue } }
    }
  }
}
