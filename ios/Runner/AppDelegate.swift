import AVFAudio
import CallKit
import Flutter
import PushKit
import UIKit
import UserNotifications
import flutter_callkit_incoming

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, PKPushRegistryDelegate, CallkitIncomingAppDelegate {
  private var voipRegistry: PKPushRegistry?
  private var pendingVoipToken: String?
  private let devicePushTokenVoIPKey = "DevicePushTokenVoIP"
  private lazy var fallbackCallKit = FallbackCallKitHandler()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }

    let registry = PKPushRegistry(queue: DispatchQueue.main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    self.voipRegistry = registry

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // MARK: - FlutterImplicitEngineDelegate (UIScene Lifecycle)

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let token = pendingVoipToken, !token.isEmpty {
      SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
      pendingVoipToken = nil
    }
  }

  // MARK: - PKPushRegistryDelegate

  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate credentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let deviceToken = credentials.token.map { String(format: "%02x", $0) }.joined()
    UserDefaults.standard.set(deviceToken, forKey: devicePushTokenVoIPKey)
    if let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance {
      plugin.setDevicePushTokenVoIP(deviceToken)
    } else {
      pendingVoipToken = deviceToken
    }
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    guard type == .voIP else { return }
    pendingVoipToken = nil
    UserDefaults.standard.set("", forKey: devicePushTokenVoIPKey)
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
    data.audioSessionActive = true
    data.extra = extra as NSDictionary

    if let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance {
      if event == "call_ended" {
        plugin.showCallkitIncoming(data, fromPushKit: true) {
          plugin.endCall(data)
          completion()
        }
      } else {
        plugin.showCallkitIncoming(data, fromPushKit: true) {
          completion()
        }
      }
      return
    }

    // Fallback when woken in background via PushKit before any UIWindowScene connects
    fallbackCallKit.reportIncomingCall(
      uuidString: uuid,
      nameCaller: nameCaller,
      handle: handle,
      immediatelyEnd: event == "call_ended",
      completion: completion
    )
  }

  // MARK: - CallkitIncomingAppDelegate

  func onAccept(_ call: Call, _ action: CXAnswerCallAction) {
    action.fulfill()
  }

  func onDecline(_ call: Call, _ action: CXEndCallAction) {
    action.fulfill()
  }

  func onEnd(_ call: Call, _ action: CXEndCallAction) {
    action.fulfill()
  }

  func onTimeOut(_ call: Call) {}

  func didActivateAudioSession(_ audioSession: AVAudioSession) {
    do {
      try audioSession.setCategory(.playAndRecord, mode: .videoChat, options: [.allowBluetooth, .defaultToSpeaker])
      try audioSession.setActive(true)
    } catch {
      NSLog("AudioSession config error: \(error.localizedDescription)")
    }
  }

  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {}

  func providerDidReset() {}
}

private final class FallbackCallKitHandler: NSObject, CXProviderDelegate {
  private lazy var provider: CXProvider = {
    let config = CXProviderConfiguration()
    config.supportsVideo = false
    config.maximumCallGroups = 1
    config.maximumCallsPerCallGroup = 1
    config.supportedHandleTypes = [.generic]
    let p = CXProvider(configuration: config)
    p.setDelegate(self, queue: nil)
    return p
  }()

  private let callController = CXCallController()

  func reportIncomingCall(
    uuidString: String,
    nameCaller: String,
    handle: String,
    immediatelyEnd: Bool,
    completion: @escaping () -> Void
  ) {
    let uuid = UUID(uuidString: uuidString) ?? UUID()
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: handle)
    update.localizedCallerName = nameCaller
    update.hasVideo = false

    provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      if error == nil && immediatelyEnd {
        let endAction = CXEndCallAction(call: uuid)
        self?.callController.request(CXTransaction(action: endAction)) { _ in }
      }
      completion()
    }
  }

  func providerDidReset(_ provider: CXProvider) {}

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    action.fulfill()
  }
}
