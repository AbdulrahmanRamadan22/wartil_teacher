import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:waratel_app/core/logging/app_logger.dart';
import 'package:waratel_app/core/networking/api_constants.dart';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';

/// خدمة Agora المشتركة للمكالمات وغرف المقرأة
class AgoraService {
  RtcEngine? _engine;

  RtcEngine get engine {
    assert(_engine != null, 'AgoraService: call initialize() first');
    return _engine!;
  }

  bool _isInitialized = false;
  bool get isInitialized => _isInitialized;
  bool _isInitializing = false;
  bool _isInChannel = false;

  // Callbacks
  void Function(int uid)? onUserJoined;

  /// [dropped] = true لو الانقطاع غير مقصود (نت/اتصال) → ينتظر المستهلك رجوعه
  /// [dropped] = false لو المستخدم خرج بإرادته (quit)
  void Function(int uid, bool dropped)? onUserLeft;
  void Function(int uid, bool enabled)? onRemoteVideoChanged;
  void Function(String error)? onError;

  /// تهيئة المحرك مرة واحدة فقط بشكل آمن ضد الاستدعاء المتزامن
  Future<void> initialize() async {
    if (_isInitialized && _engine != null) return;
    if (_isInitializing) {
      while (_isInitializing) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      return;
    }
    _isInitializing = true;

    try {
      _engine = createAgoraRtcEngine();

      await _engine!.initialize(RtcEngineContext(
        appId: ApiConstants.agoraAppId,
        channelProfile: ChannelProfileType.channelProfileCommunication,
        audioScenario: AudioScenarioType.audioScenarioDefault,
      ));

      debugPrint('🔵 [AGORA] تم تهيئة المحرك بنجاح');

      if (Platform.isIOS) {
        // السماح لـ CallKit بإدارة تفعيل/إيقاف AVAudioSession دون أن يقوم Agora بإغلاقه
        await _engine!.setAudioSessionOperationRestriction(
          AudioSessionOperationRestriction
              .audioSessionOperationRestrictionDeactivateSession,
        );
        await _engine!.setParameters('{"che.audio.keep.audiosession":true}');
      }

      // ضبط الدور كمذيع ليتمكن من الإرسال
      await _engine!.setClientRole(role: ClientRoleType.clientRoleBroadcaster);

      // تفعيل الصوت والفيديو
      await _engine!.enableAudio();
      await _engine!.enableVideo();
      AppLogger.instance.log('AGORA', 'Engine initialized (iOS=${Platform.isIOS})');

      // ضبط إعدادات الفيديو لتحسين الأداء وتقليل التقطيع (Stuttering/Distortion)
      await _engine!.setVideoEncoderConfiguration(
        const VideoEncoderConfiguration(
          dimensions: VideoDimensions(width: 320, height: 240),
          frameRate: 15,
          bitrate: 200,
        ),
      );

      // تسجيل الأحداث
      _engine!.registerEventHandler(
        RtcEngineEventHandler(
          onJoinChannelSuccess: (connection, elapsed) {
            AppLogger.instance.log(
              'AGORA',
              'Joined channel=${connection.channelId} uid=${connection.localUid} (${elapsed}ms)',
            );
            debugPrint('✅ [AGORA] Joined channel successfully');
          },
          onConnectionStateChanged: (connection, state, reason) {
            AppLogger.instance.log(
              'AGORA',
              'ConnectionState=$state reason=$reason',
            );
          },
          onUserJoined: (connection, uid, elapsed) {
            AppLogger.instance.log('AGORA', 'Remote user joined uid=$uid');
            debugPrint('👥 [AGORA] Remote user joined: $uid');
            onUserJoined?.call(uid);
          },
          onUserOffline: (connection, uid, reason) {
            AppLogger.instance
                .log('AGORA', 'Remote user left uid=$uid reason=$reason');
            debugPrint('👥 [AGORA] Remote user left: $uid | Reason: $reason');
            onUserLeft?.call(
              uid,
              reason == UserOfflineReasonType.userOfflineDropped,
            );
          },
          onRemoteVideoStateChanged:
              (connection, remoteUid, state, reason, elapsed) {
            debugPrint(
                '📹 [AGORA] Remote video state changed for $remoteUid: $state');
            if (state == RemoteVideoState.remoteVideoStateStarting ||
                state == RemoteVideoState.remoteVideoStateDecoding) {
              onUserJoined?.call(remoteUid);
              onRemoteVideoChanged?.call(remoteUid, true);
            } else if (state == RemoteVideoState.remoteVideoStateStopped ||
                state == RemoteVideoState.remoteVideoStateFailed) {
              onRemoteVideoChanged?.call(remoteUid, false);
            }
          },
          onUserMuteVideo: (connection, remoteUid, muted) {
            debugPrint(
                '📹 [AGORA] Remote user $remoteUid video muted=$muted');
            onRemoteVideoChanged?.call(remoteUid, !muted);
          },
          onError: (err, msg) {
            AppLogger.instance.log('AGORA_ERR', '$err: $msg');
            debugPrint('❌ [AGORA ERROR] $err: $msg');
            onError?.call(msg);
          },
        ),
      );

      _isInitialized = true;
    } catch (e) {
      debugPrint('❌ [AGORA] خطأ أثناء تهيئة المحرك: $e');
    } finally {
      _isInitializing = false;
    }
  }

  /// الانضمام لقناة — الكاميرا مُغلقة بالافتراضي ويمكن تفعيلها أثناء المكالمة
  Future<void> joinChannel({
    required String token,
    required String channelName,
    required int uid,
  }) async {
    await initialize();
    if (_engine == null) {
      AppLogger.instance.log('AGORA_ERR', 'joinChannel aborted: _engine is null');
      return;
    }
    AppLogger.instance.log('AGORA', 'joinChannel ch=$channelName uid=$uid');
    _isInChannel = true;
    try {
      await _engine!.enableAudio();
      await _engine!.enableLocalAudio(true);
      await _engine!.muteLocalAudioStream(false);
    } catch (e) {
      AppLogger.instance.log('AGORA_ERR', 'enableAudio warning: $e');
    }
    // آمن لو متكرر، ويعوّض disableVideo() اللي بتتنفذ في joinAudioChannel (المقرأة)
    try {
      await _engine!.enableVideo();
    } catch (e) {
      debugPrint('⚠️ [AGORA] enableVideo warning: $e');
    }
    await _engine!.joinChannel(
      token: token,
      channelId: channelName,
      uid: uid,
      options: const ChannelMediaOptions(
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
        publishCameraTrack:
            false, // الكاميرا مغلقة افتراضياً لمنع كراش المحاكي وتوفير البيانات
        publishMicrophoneTrack: true,
        autoSubscribeAudio: true,
        autoSubscribeVideo: true,
      ),
    );
  }

  /// الانضمام لقناة صوت فقط (للمقرأة الصوتية)
  Future<void> joinAudioChannel({
    required String token,
    required String channelName,
    required int uid,
  }) async {
    await initialize();
    if (_engine == null) return;
    AppLogger.instance.log('AGORA', 'joinAudioChannel ch=$channelName uid=$uid');
    _isInChannel = true;
    await _engine!.enableAudio();
    await _engine!.enableLocalAudio(true);
    await _engine!.muteLocalAudioStream(false);
    await _engine!.disableVideo();
    await _engine!.joinChannel(
      token: token,
      channelId: channelName,
      uid: uid,
      options: const ChannelMediaOptions(
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
        publishCameraTrack: false,
        publishMicrophoneTrack: true,
        autoSubscribeAudio: true,
        autoSubscribeVideo: false,
      ),
    );
  }

  /// مغادرة القناة
  Future<void> leaveChannel() async {
    if (_isInitialized && _engine != null && _isInChannel) {
      _isInChannel = false;
      try {
        AppLogger.instance.log('AGORA', 'leaveChannel');
        await _engine!.leaveChannel();
      } catch (e) {
        debugPrint('⚠️ [AGORA] leaveChannel error: $e');
      }
    }
  }

  /// كتم/فتح الميكروفون المحلي
  Future<void> muteLocalMic(bool mute) async {
    if (_engine != null) {
      await _engine!.muteLocalAudioStream(mute);
    }
  }

  /// تفعيل/إيقاف الكاميرا المحلية وتحديث مسار الفيديو في القناة ديناميكياً
  Future<void> enableLocalVideo(bool enable) async {
    if (_engine == null) return;
    try {
      if (enable) {
        await _engine!.enableVideo();
        await _engine!.enableLocalVideo(true);
        await _engine!.muteLocalVideoStream(false);
        await _engine!.startPreview();
        await _engine!.updateChannelMediaOptions(
          const ChannelMediaOptions(publishCameraTrack: true),
        );
        AppLogger.instance.log('AGORA', 'Local video enabled + startPreview');
      } else {
        await _engine!.stopPreview();
        await _engine!.muteLocalVideoStream(true);
        await _engine!.enableLocalVideo(false);
        await _engine!.updateChannelMediaOptions(
          const ChannelMediaOptions(publishCameraTrack: false),
        );
        AppLogger.instance.log('AGORA', 'Local video disabled + stopPreview');
      }
    } catch (e) {
      AppLogger.instance.log('AGORA_ERR', 'enableLocalVideo($enable) error: $e');
      debugPrint('⚠️ [AGORA] enableLocalVideo error: $e');
    }
  }

  /// تبديل سماعة الهاتف (Speaker vs Earpiece)
  Future<void> setEnableSpeakerphone(bool enable) async {
    if (!_isInitialized || _engine == null) return;
    try {
      await _engine!.setEnableSpeakerphone(enable);
    } catch (e) {
      // Ignore if engine is not in a state that supports this call
    }
  }

  /// تدمير المحرك بالكامل عند الخروج
  Future<void> dispose() async {
    if (_isInitialized) {
      onUserJoined = null;
      onUserLeft = null;
      onError = null;
      try {
        await _engine!.leaveChannel();
      } catch (e) {
        debugPrint('⚠️ [AGORA] dispose leaveChannel error: $e');
      }
      try {
        await _engine!.release();
      } catch (e) {
        debugPrint('⚠️ [AGORA] dispose release error: $e');
      }
      _isInitialized = false;
      _engine = null;
    }
  }
}
