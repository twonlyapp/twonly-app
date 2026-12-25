import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import UIKit
import UserNotifications

private func keyWindow() -> UIWindow? {
  let windows = UIApplication.shared.connectedScenes
    .compactMap { $0 as? UIWindowScene }
    .flatMap(\.windows)
  return windows.first(where: \.isKeyWindow) ?? windows.first
}

/// Lets the volume buttons act as the camera shutter while the camera listens
/// on `eu.twonly/camera_volume_keys`. Every press sends one event.
///
/// iOS 17.2 and later use `AVCaptureEventInteraction`, Apple's API for
/// hardware shutter buttons: while the camera's capture session runs, the
/// presses reach us instead of changing the volume. Older versions watch the
/// output volume and set it back after every press.
final class CameraVolumeKeys: NSObject, FlutterStreamHandler {
  private static let shared = CameraVolumeKeys()

  private var sink: FlutterEventSink?
  private var interaction: UIInteraction?
  private var volumeObservation: NSKeyValueObservation?
  private var volumeView: MPVolumeView?
  private var baseline: Float?

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyCameraVolumeKeys") else {
      return
    }
    FlutterEventChannel(
      name: "eu.twonly/camera_volume_keys",
      binaryMessenger: registrar.messenger()
    ).setStreamHandler(shared)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    stop()
    sink = events
    let error: FlutterError?
    if #available(iOS 17.2, *) {
      error = startCaptureEvents()
    } else {
      error = startVolumeObservation()
    }
    if error != nil { stop() }
    return error
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    return nil
  }

  @available(iOS 17.2, *)
  private func startCaptureEvents() -> FlutterError? {
    guard let view = keyWindow()?.rootViewController?.view else {
      return FlutterError(code: "unavailable", message: "No view to attach to", details: nil)
    }
    let interaction = AVCaptureEventInteraction { [weak self] event in
      if event.phase == .began { self?.sink?(true) }
    }
    view.addInteraction(interaction)
    self.interaction = interaction
    return nil
  }

  private func startVolumeObservation() -> FlutterError? {
    let session = AVAudioSession.sharedInstance()
    do {
      // Ambient mixes with other apps' audio, so listening does not stop music.
      try session.setCategory(.ambient)
      try session.setActive(true)
    } catch {
      return FlutterError(
        code: "audio_session", message: error.localizedDescription, details: nil)
    }
    // An MPVolumeView in the window hides the system volume popup and gives
    // us the slider to restore the volume with. It sits off screen.
    let volumeView = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
    keyWindow()?.insertSubview(volumeView, at: 0)
    self.volumeView = volumeView
    baseline = session.outputVolume
    volumeObservation = session.observe(\.outputVolume) { [weak self] session, _ in
      let volume = session.outputVolume
      DispatchQueue.main.async { self?.volumeChanged(to: volume) }
    }
    return nil
  }

  private func volumeChanged(to volume: Float) {
    // Restoring the baseline reports a change too; that one matches and is
    // ignored here.
    guard let baseline, volume != baseline, let sink else { return }
    let slider = volumeView?.subviews.first { $0 is UISlider } as? UISlider
    slider?.value = baseline
    sink(true)
  }

  private func stop() {
    sink = nil
    if let interaction {
      interaction.view?.removeInteraction(interaction)
      self.interaction = nil
    }
    if volumeObservation != nil {
      volumeObservation = nil
      volumeView?.removeFromSuperview()
      volumeView = nil
      baseline = nil
      try? AVAudioSession.sharedInstance().setActive(
        false, options: .notifyOthersOnDeactivation)
    }
  }
}

/// Hides the app's content from screenshots and screen recordings while a
/// media item is open.
///
/// iOS has no API for this. Content drawn inside the text layer of a secure
/// `UITextField` is left out of captures, so the window's layer is moved into
/// that layer once, and the field's `isSecureTextEntry` then switches the
/// protection on and off. Only layers move; views, layout and touches stay as
/// they are. This depends on UIKit internals: check it on every new iOS
/// version.
enum ScreenProtectionChannel {
  private static var field: UITextField?
  private static weak var protectedWindow: UIWindow?

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyScreenProtection") else {
      return
    }
    FlutterMethodChannel(
      name: "eu.twonly/screen_protection",
      binaryMessenger: registrar.messenger()
    ).setMethodCallHandler { call, result in
      switch call.method {
      case "enable":
        guard let field = secureField() else {
          result(
            FlutterError(
              code: "unavailable", message: "Could not protect the window", details: nil))
          return
        }
        field.isSecureTextEntry = true
        result(nil)
      case "disable":
        field?.isSecureTextEntry = false
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func secureField() -> UITextField? {
    guard let window = keyWindow() else { return nil }
    if let field, protectedWindow === window { return field }

    let field = UITextField()
    field.isUserInteractionEnabled = false
    field.isSecureTextEntry = true
    window.addSubview(field)
    // The canvas layer only exists once the field is laid out.
    field.layoutIfNeeded()
    guard let superlayer = window.layer.superlayer,
      let canvas = canvasLayer(of: field)
    else {
      field.removeFromSuperview()
      return nil
    }
    superlayer.addSublayer(field.layer)
    canvas.addSublayer(window.layer)
    self.field = field
    protectedWindow = window
    return field
  }

  /// The layer that secure text is drawn in. iOS 17 moved it from the first to
  /// the last sublayer; prefer finding it by its view's class.
  private static func canvasLayer(of field: UITextField) -> CALayer? {
    if let canvas = field.subviews.first(where: {
      NSStringFromClass(type(of: $0)).contains("CanvasView")
    }) {
      return canvas.layer
    }
    if #available(iOS 17.0, *) {
      return field.layer.sublayers?.last
    }
    return field.layer.sublayers?.first
  }
}

/// Ends the process so the next start initializes from scratch.
///
/// Android relaunches itself; iOS cannot. Here the app exits and, when
/// notifications are already allowed, leaves one to reopen it. It never asks
/// for the permission: that prompt would come in the middle of an account
/// reset, and declining it must not keep the app running on deleted data.
enum AppRestartChannel {
  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyAppRestart") else { return }
    FlutterMethodChannel(
      name: "eu.twonly/app_restart",
      binaryMessenger: registrar.messenger()
    ).setMethodCallHandler { call, result in
      guard call.method == "restart" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let arguments = call.arguments as? [String: Any]
      let content = UNMutableNotificationContent()
      content.title = arguments?["notificationTitle"] as? String ?? "twonly"
      content.body = arguments?["notificationBody"] as? String ?? ""
      content.sound = .default

      let center = UNUserNotificationCenter.current()
      center.getNotificationSettings { settings in
        let exit = {
          DispatchQueue.main.async {
            result(nil)
            // Give the reply time to reach Dart before the process ends.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Darwin.exit(0) }
          }
        }
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
          let request = UNNotificationRequest(
            identifier: "app_restart", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
          center.add(request) { _ in exit() }
        default:
          exit()
        }
      }
    }
  }

  /// Once the app runs again, its restart notification has nothing left to do.
  static func removeStaleNotification() {
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: ["app_restart"])
    center.removeDeliveredNotifications(withIdentifiers: ["app_restart"])
  }
}

/// The app's version and the device model for the help pages and feedback.
enum AppInfoChannel {
  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyAppInfo") else { return }
    FlutterMethodChannel(
      name: "eu.twonly/app_info",
      binaryMessenger: registrar.messenger()
    ).setMethodCallHandler { call, result in
      guard call.method == "get" else {
        result(FlutterMethodNotImplemented)
        return
      }
      // UIDevice.name is just "iPhone" since iOS 16; the hardware identifier
      // (like "iPhone16,1") names the actual model.
      var system = utsname()
      uname(&system)
      let model = withUnsafeBytes(of: &system.machine) { buffer in
        String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
      }
      let bundle = Bundle.main
      result([
        "version": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
          ?? "",
        "packageName": bundle.bundleIdentifier ?? "",
        "osVersion": "iOS \(UIDevice.current.systemVersion)",
        "deviceModel": model,
      ])
    }
  }
}

/// Switches the home screen icon. iOS remembers the choice across updates, so
/// it is not stored anywhere else. The alternate icons are in Assets.xcassets
/// and listed in ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES.
enum AppIconChannel {
  private static let alternates = [
    "dark": "AppIconDark", "white": "AppIconWhite", "mint": "AppIconMint",
  ]

  static func register(with registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "TwonlyAppIcon") else { return }
    FlutterMethodChannel(
      name: "eu.twonly/app_icon",
      binaryMessenger: registrar.messenger()
    ).setMethodCallHandler { call, result in
      switch call.method {
      case "get":
        let name = UIApplication.shared.alternateIconName
        result(alternates.first { $0.value == name }?.key ?? "green")
      case "set":
        let icon = (call.arguments as? [String: Any])?["icon"] as? String ?? ""
        guard icon == "green" || alternates[icon] != nil else {
          result(FlutterError(
            code: "unknown_icon", message: "Unknown app icon: \(icon)", details: nil))
          return
        }
        let name = alternates[icon]
        UIApplication.shared.setAlternateIconName(name) { error in
          DispatchQueue.main.async {
            // iOS also reports an error when only its confirmation alert could
            // not be shown, with the icon already changed.
            let changed = UIApplication.shared.alternateIconName == name
            result(changed ? nil : error.map {
              FlutterError(
                code: "app_icon_failed", message: $0.localizedDescription, details: nil)
            })
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
