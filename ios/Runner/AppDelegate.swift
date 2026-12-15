import AVFAudio
import CallKit
import Flutter
import PushKit
import UIKit
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate, CallkitIncomingAppDelegate {
  private var voipRegistry: PKPushRegistry?
  private let nativeLogsKey = "wartil_native_voip_logs"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let diagChannel = FlutterMethodChannel(
        name: "com.wartilteacher.app/diagnostics",
        binaryMessenger: controller.binaryMessenger
      )
      diagChannel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result([])
          return
        }
        if call.method == "getNativeVoipLogs" {
          result(UserDefaults.standard.stringArray(forKey: self.nativeLogsKey) ?? [])
        } else if call.method == "clearNativeVoipLogs" {
          UserDefaults.standard.removeObject(forKey: self.nativeLogsKey)
          result(nil)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }

    let registry = PKPushRegistry(queue: DispatchQueue.main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    self.voipRegistry = registry
    appendNativeLog("App launched & PKPushRegistry registered (pluginReady=\(SwiftFlutterCallkitIncomingPlugin.sharedInstance != nil))")

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func appendNativeLog(_ message: String) {
    let df = DateFormatter()
    df.dateFormat = "HH:mm:ss.SSS"
    let entry = "[\(df.string(from: Date()))] [iOS] \(message)"
    var logs = UserDefaults.standard.stringArray(forKey: nativeLogsKey) ?? []
    logs.append(entry)
    if logs.count > 60 {
      logs.removeFirst(logs.count - 60)
    }
    UserDefaults.standard.set(logs, forKey: nativeLogsKey)
  }

  // MARK: - PKPushRegistryDelegate

  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate credentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let deviceToken = credentials.token.map { String(format: "%02x", $0) }.joined()
    let preview = String(deviceToken.prefix(12))
    appendNativeLog("didUpdate VoIP token: \(preview)... (len=\(deviceToken.count), pluginReady=\(SwiftFlutterCallkitIncomingPlugin.sharedInstance != nil))")
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(deviceToken)
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    guard type == .voIP else { return }
    appendNativeLog("didInvalidatePushTokenFor VoIP")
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

    appendNativeLog("didReceiveIncomingPush: event=\(event), uuid=\(uuid), call_id=\(extra["call_id"] ?? "nil"), pluginReady=\(SwiftFlutterCallkitIncomingPlugin.sharedInstance != nil)")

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
    data.audioSessionActive = true
    data.extra = extra as NSDictionary

    guard let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance else {
      appendNativeLog("ERROR: SwiftFlutterCallkitIncomingPlugin.sharedInstance is nil!")
      completion()
      return
    }

    if event == "call_ended" {
      plugin.showCallkitIncoming(data, fromPushKit: true) { [weak self] in
        self?.appendNativeLog("CallKit shown+ended for call_ended uuid=\(uuid)")
        plugin.endCall(data)
        completion()
      }
    } else {
      plugin.showCallkitIncoming(data, fromPushKit: true) { [weak self] in
        self?.appendNativeLog("CallKit shown for incoming_call uuid=\(uuid)")
        completion()
      }
    }
  }

  // MARK: - CallkitIncomingAppDelegate

  func onAccept(_ call: Call, _ action: CXAnswerCallAction) {
    appendNativeLog("CallKit onAccept uuid=\(call.uuid.uuidString)")
    action.fulfill()
  }

  func onDecline(_ call: Call, _ action: CXEndCallAction) {
    appendNativeLog("CallKit onDecline uuid=\(call.uuid.uuidString)")
    action.fulfill()
  }

  func onEnd(_ call: Call, _ action: CXEndCallAction) {
    appendNativeLog("CallKit onEnd uuid=\(call.uuid.uuidString)")
    action.fulfill()
  }

  func onTimeOut(_ call: Call) {
    appendNativeLog("CallKit onTimeOut uuid=\(call.uuid.uuidString)")
  }

  func didActivateAudioSession(_ audioSession: AVAudioSession) {
    appendNativeLog("CallKit didActivateAudioSession category=\(audioSession.category.rawValue) mode=\(audioSession.mode.rawValue)")
    do {
      try audioSession.setCategory(.playAndRecord, mode: .videoChat, options: [.allowBluetooth, .defaultToSpeaker])
      try audioSession.setActive(true)
    } catch {
      appendNativeLog("AudioSession config error: \(error.localizedDescription)")
    }
  }

  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    appendNativeLog("CallKit didDeactivateAudioSession")
  }

  func providerDidReset() {
    appendNativeLog("CallKit providerDidReset")
  }
}
