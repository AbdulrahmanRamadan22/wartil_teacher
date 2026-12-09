import Flutter
import PushKit
import UIKit
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate {
  private var voipRegistry: PKPushRegistry?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    let registry = PKPushRegistry(queue: DispatchQueue.main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    self.voipRegistry = registry

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: - PKPushRegistryDelegate

  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate credentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let deviceToken = credentials.token.map { String(format: "%02x", $0) }.joined()
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(deviceToken)
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    guard type == .voIP else { return }
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else {
      completion()
      return
    }

    let dict = payload.dictionaryPayload
    let event = (dict["event"] as? String ?? dict["type"] as? String ?? "").lowercased()
    let uuid = (dict["call_uuid"] as? String)
      ?? (dict["uuid"] as? String)
      ?? (dict["id"] as? String)
      ?? UUID().uuidString
    let nameCaller = (dict["nameCaller"] as? String)
      ?? (dict["student_name"] as? String)
      ?? "طالب"
    let handle = (dict["handle"] as? String) ?? "مكالمة واردة"

    var extra = (dict["extra"] as? [String: Any]) ?? [:]
    if extra["call_id"] == nil, let callId = dict["call_id"] {
      extra["call_id"] = callId
    }
    if extra["channel_name"] == nil, let channelName = dict["channel_name"] {
      extra["channel_name"] = channelName
    }
    if extra["student_id"] == nil, let studentId = dict["student_id"] {
      extra["student_id"] = studentId
    }
    if extra["call_uuid"] == nil {
      extra["call_uuid"] = uuid
    }

    let data = flutter_callkit_incoming.Data(
      id: uuid,
      nameCaller: nameCaller,
      handle: handle,
      type: 0
    )
    data.appName = "Wartil"
    data.duration = 30000
    data.supportsVideo = false
    data.handleType = "generic"
    data.audioSessionMode = "videoChat"
    data.audioSessionActive = false
    data.extra = extra as NSDictionary

    guard let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance else {
      completion()
      return
    }

    if event == "call_ended" {
      // Apple requires reporting a CallKit call for every VoIP push before ending it.
      plugin.showCallkitIncoming(data, fromPushKit: true) {
        plugin.endCall(data)
        completion()
      }
    } else {
      plugin.showCallkitIncoming(data, fromPushKit: true) {
        completion()
      }
    }
  }
}
