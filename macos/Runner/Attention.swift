import Cocoa
import FlutterMacOS
import UserNotifications

final class Attention: NSObject, UNUserNotificationCenterDelegate, NSSoundDelegate {
  private let channel: FlutterMethodChannel
  private let showClient: () -> Void
  private var playingSounds: [NSSound] = []
  private var pending: [String: UNNotificationRequest] = [:]

  init(messenger: FlutterBinaryMessenger, showClient: @escaping () -> Void) {
    channel = FlutterMethodChannel(name: "baocode/attention", binaryMessenger: messenger)
    self.showClient = showClient
    super.init()
    UNUserNotificationCenter.current().delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      let arguments = call.arguments as? [String: Any]
      switch call.method {
      case "notify":
        guard let id = arguments?["id"] as? String,
              let title = arguments?["title"] as? String,
              let body = arguments?["body"] as? String else {
          return result(FlutterError(code: "invalid_arguments", message: "Expected id, title and body", details: nil))
        }
        self.notify(id: id, title: title, body: body)
      case "playSound":
        guard self.play(bytes: (arguments?["bytes"] as? FlutterStandardTypedData)?.data,
                        path: arguments?["path"] as? String) else {
          return result(FlutterError(code: "sound_failed", message: "Cannot play sound", details: nil))
        }
      case "requestAttention":
        NSApp.requestUserAttention(.informationalRequest)
      default:
        return result(FlutterMethodNotImplemented)
      }
      result(nil)
    }
  }

  private func notify(id: String, title: String, body: String) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.userInfo = ["thread": id]
    content.sound = nil // Flutter requests the selected sound separately.

    // Keep the latest notification per agent while the first prompt is open.
    let checking = !pending.isEmpty
    pending[id] = UNNotificationRequest(identifier: "agent.\(id)", content: content, trigger: nil)
    guard !checking else { return }
    let center = UNUserNotificationCenter.current()
    // macOS prompts only once. Later calls reflect changes in System Settings.
    center.requestAuthorization(options: [.alert]) { [weak self] granted, _ in
      DispatchQueue.main.async {
        guard let self else { return }
        defer { self.pending.removeAll() }
        if granted {
          for request in self.pending.values { center.add(request) }
        }
      }
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
          let id = response.notification.request.content.userInfo["thread"] as? String else {
      return completionHandler()
    }
    DispatchQueue.main.async {
      self.showClient()
      self.channel.invokeMethod("open", arguments: id)
      completionHandler()
    }
  }

  private func play(bytes: Data?, path: String?) -> Bool {
    let sound: NSSound?
    if let bytes {
      sound = NSSound(data: bytes)
    } else if let path, !path.isEmpty {
      sound = NSSound(contentsOf: URL(fileURLWithPath: path), byReference: false)
    } else {
      return false
    }
    guard let sound else { return false }
    sound.delegate = self
    guard sound.play() else { return false }
    playingSounds.append(sound)
    return true
  }

  func sound(_ sound: NSSound, didFinishPlaying finished: Bool) {
    DispatchQueue.main.async {
      self.playingSounds.removeAll { $0 === sound }
    }
  }
}
