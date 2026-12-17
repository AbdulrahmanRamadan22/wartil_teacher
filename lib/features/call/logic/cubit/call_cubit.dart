import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../core/agora/agora_service.dart';
import '../../../../core/call/call_service.dart';
import '../../../../core/logging/app_logger.dart';
import 'package:waratel_app/features/bookings/domain/repos/i_bookings_repo.dart';
import '../../data/repos/calls_repo.dart';
import 'call_state.dart';

class CallCubit extends Cubit<CallState> {
  /// فحص السيرفر كـ Fallback فقط (المصدر الأساسي: Agora + Pusher)
  static const Duration _waitingPollInterval = Duration(seconds: 5);
  static const Duration _connectedPollInterval = Duration(seconds: 10);

  /// مهلة انتظار رجوع الطالب بعد انقطاع مؤقت (userOfflineDropped)
  static const Duration _dropGrace = Duration(seconds: 15);

  static const Set<String> _endedStatuses = {
    'ended',
    'missed',
    'completed',
    'cancelled',
    'canceled',
    'rejected',
    'finished',
  };

  final AgoraService _agoraService;
  final CallsRepo _callsRepo;
  final IBookingsRepo _bookingsRepo;

  CallCubit(
    this._agoraService,
    this._callsRepo,
    this._bookingsRepo,
  ) : super(CallInitial());

  bool isMicOn = true;
  bool isCamOn = false; // ← مغلقة افتراضياً كما طلب المستخدم
  bool isSpeakerOn = true; // ← مكبر الصوت يعمل افتراضياً عادة في المكالمات
  bool isMushafOpen = false;
  Timer? _timer;
  Timer? _statusCheckTimer;
  Timer? _dropGraceTimer;
  Timer? _bookingEndTimer;
  int _secondsElapsed = 0;

  bool _isEnding = false;
  bool _endCallRequested = false;
  bool get isEnded => _isEnding || _endCallRequested;
  bool _hasLeftChannel = false;
  bool _isCheckingStatus = false;
  int? _pollCallId;
  void Function(int)? _pusherCallback;

  int? remoteUid;
  int? callId; // الـ call_session_id الحقيقي على السيرفر
  int? studentId;
  bool isRemoteVideoEnabled = false;

  /// هل دخل الطالب قناة Agora فعلاً في هذه الجلسة؟
  /// (الشاشة بتستخدمه لتتجنب عرض تقرير جلسة لمكالمة ما حصلتش)
  bool studentEverJoined = false;

  String get currentDurationString => _formatDuration(_secondsElapsed);

  void _resetSessionFlags() {
    _isEnding = false;
    _endCallRequested = false;
    _hasLeftChannel = false;
    _isCheckingStatus = false;
    studentEverJoined = false;
    isRemoteVideoEnabled = false;
    _dropGraceTimer?.cancel();
    _dropGraceTimer = null;
    _bookingEndTimer?.cancel();
    _bookingEndTimer = null;
    remoteUid = null;
  }

  void _startBookingEndTimer(DateTime? endTime) {
    _bookingEndTimer?.cancel();
    _bookingEndTimer = null;
    if (!isBookingCall || endTime == null) return;
    final remaining = endTime.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      endCall(notifyExternalEnd: true);
      return;
    }
    _bookingEndTimer = Timer(remaining, () {
      if (!isClosed && !_isEnding) {
        AppLogger.instance.log(
          'CALL_CUBIT',
          'Booking end time reached — ending callId=$callId',
        );
        endCall(notifyExternalEnd: true);
      }
    });
  }

  /// التحقق من صلاحية الميكروفون بدون تعليق المكالمة في الخلفية بسبب طلب الكاميرا
  Future<bool> _ensureMicrophonePermission() async {
    try {
      var micStatus = await Permission.microphone.status;
      AppLogger.instance.log('CALL_CUBIT', 'micStatus=$micStatus');
      if (micStatus.isGranted) return true;

      micStatus = await Permission.microphone.request().timeout(
        const Duration(seconds: 6),
        onTimeout: () => PermissionStatus.denied,
      );
      AppLogger.instance.log('CALL_CUBIT', 'micRequest=$micStatus');
      return micStatus.isGranted;
    } catch (e) {
      AppLogger.instance.log('CALL_CUBIT', 'micPermission error: $e');
      return false;
    }
  }

  Future<void> joinAndStartCall(int callId, {int? studentId}) async {
    this.callId = callId;
    this.studentId = studentId;
    CallService.activeCallId = callId;
    CallService.activeCallCubit = this;
    _resetSessionFlags();
    AppLogger.instance.log('CALL_CUBIT', 'joinAndStartCall callId=$callId');

    // تهيئة Agora بالتوازي مع فحص الصلاحيات و/join لتقليل زمن دخول المكالمة على iOS
    unawaited(_agoraService.initialize());

    // المستمعين قبل أي await: عشان call.ended ما يضيعش أثناء الصلاحيات أو /join
    _setupAgoraHandlers();
    _setupPusherListener();

    final hasMic = await _ensureMicrophonePermission();
    if (!hasMic) {
      _cleanupAfterFailedJoin();
      if (!isClosed) {
        emit(CallError('يرجى منح صلاحية الميكروفون للمتابعة'));
      }
      return;
    }

    // call.ended وصل أثناء الصلاحيات (الشاشة اتبلّغت بالفعل) → لا نكمّل
    if (_isEnding || isClosed) {
      AppLogger.instance.log(
        'CALL_CUBIT',
        'aborted before /join: ending=$_isEnding closed=$isClosed',
      );
      return;
    }
    if (callId > 0 && CallService.wasCallRecentlyEnded(callId)) {
      _handleRemoteUserLeft(0);
      return;
    }

    if (!isClosed) emit(CallLoading());

    try {
      final response = await _callsRepo.joinCall(callId);
      AppLogger.instance.log(
        'CALL_CUBIT',
        'joinCall($callId) status=${response.status} hasData=${response.data != null} ending=$_isEnding closed=$isClosed',
      );

      // انتهت المكالمة أثناء طلب /join → لا ندخل Agora
      if (_isEnding || isClosed) return;

      if (response.status && response.data != null) {
        if ((this.studentId == null || this.studentId == 0) && callId > 0) {
          _fetchStudentId(callId);
        }

        await _agoraService.joinChannel(
          token: response.data!.agoraToken,
          channelName: response.data!.channelName,
          uid: response.data!.uid,
        );

        if (await _leaveIfEndedDuringJoin()) return;

        await _agoraService.enableLocalVideo(isCamOn);

        _startTimer();
        _startStatusCheckTimer(callId);

        if (!isClosed) {
          emit(CallLoaded());
          emitToggles();
        }
      } else {
        _cleanupAfterFailedJoin();
        if (!isClosed) emit(CallError(response.message));
      }
    } catch (e) {
      AppLogger.instance.log('CALL_CUBIT', 'joinAndStartCall error: $e');
      _cleanupAfterFailedJoin();
      if (!isClosed) emit(CallError(e.toString()));
    }
  }

  bool isBookingCall = false;

  /// يُستخدم عندما يكون لدينا Token جاهز مسبقاً (مثل تدفق Bookings /start أو قبول المكالمة بعد /join)
  /// لا يُستدعى /join لأن Token أُعطي مباشرة من السيرفر
  Future<void> startWithToken({
    required String token,
    required String channelName,
    required int uid,
    required int callId,
    int? studentId,
    bool isBooking = false,
    DateTime? bookingEndTime,
  }) async {
    this.callId = callId;
    this.studentId = studentId;
    isBookingCall = isBooking;
    CallService.activeCallId = callId;
    CallService.activeCallCubit = this;
    _resetSessionFlags();
    _startBookingEndTimer(bookingEndTime);
    AppLogger.instance.log(
      'CALL_CUBIT',
      'startWithToken callId=$callId ch=$channelName uid=$uid',
    );

    // المستمعين قبل أي await: عشان call.ended ما يضيعش أثناء طلب الصلاحيات
    _setupAgoraHandlers();
    _setupPusherListener();

    final hasMic = await _ensureMicrophonePermission();
    if (!hasMic) {
      _cleanupAfterFailedJoin();
      if (!isClosed) {
        emit(CallError('يرجى منح صلاحية الميكروفون للمتابعة'));
      }
      return;
    }

    // call.ended وصل أثناء الصلاحيات (الشاشة اتبلّغت بالفعل) → لا نكمّل
    if (_isEnding || isClosed) {
      AppLogger.instance.log(
        'CALL_CUBIT',
        'aborted before /join: ending=$_isEnding closed=$isClosed',
      );
      return;
    }
    if (!isBookingCall &&
        callId > 0 &&
        CallService.wasCallRecentlyEnded(callId)) {
      _handleRemoteUserLeft(0);
      return;
    }

    if (!isClosed) emit(CallLoading());

    try {
      if ((this.studentId == null || this.studentId == 0) &&
          callId > 0 &&
          !isBookingCall) {
        _fetchStudentId(callId);
      }

      await _agoraService.joinChannel(
        token: token,
        channelName: channelName,
        uid: uid,
      );

      if (await _leaveIfEndedDuringJoin()) return;

      await _agoraService.enableLocalVideo(isCamOn);

      _startTimer();
      if (!isBookingCall && callId > 0) {
        _startStatusCheckTimer(callId);
      }

      if (!isClosed) {
        emit(CallLoaded());
        emitToggles();
      }
    } catch (e) {
      AppLogger.instance.log('CALL_CUBIT', 'joinAndStartCall error: $e');
      _cleanupAfterFailedJoin();
      if (!isClosed) emit(CallError(e.toString()));
    }
  }

  void _fetchStudentId(int callId) {
    _callsRepo.getCallDetail(callId).then((detail) {
      if (detail.status && detail.data.student.id > 0) {
        studentId = detail.data.student.id;
        debugPrint('🧑 [CALL_CUBIT] Retrieved student ID: $studentId');
      }
    }).catchError((e) {
      debugPrint('⚠️ [CALL_CUBIT] Failed to fetch call details: $e');
    });
  }

  /// لو المكالمة انتهت (call.ended / Agora) أثناء انضمامنا للقناة، نخرج منها فوراً.
  /// السبب: leaveChannel الأول بيتنفذ قبل اكتمال الانضمام فبيبقى بلا أثر،
  /// وبعدها joinChannel بيكمل ويسيب المعلم جوه القناة بعد انتهاء المكالمة.
  Future<bool> _leaveIfEndedDuringJoin() async {
    if (!_isEnding && !isClosed) return false;
    try {
      await _agoraService.leaveChannel();
    } catch (_) {}
    _hasLeftChannel = true;
    return true;
  }

  void _cleanupAfterFailedJoin() {
    _timer?.cancel();
    _dropGraceTimer?.cancel();
    _dropGraceTimer = null;
    _bookingEndTimer?.cancel();
    _bookingEndTimer = null;
    _stopStatusCheck();
    _clearPusherListener();
    _resetAgoraHandlers();
  }

  void _setupAgoraHandlers() {
    _agoraService.onUserJoined = (uid) {
      debugPrint('👥 [CALL_CUBIT] Remote user joined: $uid');
      // الطالب رجع/دخل: نلغي مهلة السماح لو كانت شغالة
      final wasDropped = _dropGraceTimer != null;
      _dropGraceTimer?.cancel();
      _dropGraceTimer = null;

      // تجاهل الاستدعاءات المكررة (مثلاً عند فتح الطالب للكاميرا عبر onRemoteVideoStateChanged)
      if (remoteUid == uid && studentEverJoined && !wasDropped) return;

      remoteUid = uid;
      studentEverJoined = true;
      // الطالب دخل: نباعد فحص السيرفر (Fallback فقط)
      _scheduleStatusCheck();
      if (!isClosed && !_isEnding) {
        emit(CallLoaded());
        emit(CallRemoteUserJoined(uid));
      }
    };

    _agoraService.onUserLeft = (uid, dropped) {
      debugPrint(
          '👥 [CALL_CUBIT] Remote user left: $uid dropped=$dropped (current remoteUid: $remoteUid)');
      // تجاهل خروج أي UID غير الطالب الحالي
      if (uid != 0 && remoteUid != null && uid != remoteUid) return;

      // في مكالمة الحجز: إذا خرج الطالب أو ألغى، يظل المعلم داخل المكالمة حتى موعد الانتهاء
      if (isBookingCall) {
        remoteUid = null;
        isRemoteVideoEnabled = false;
        if (!isClosed && !_isEnding) {
          emit(CallLoaded());
        }
        return;
      }

      if (dropped) {
        // انقطاع محتمل (نت الطالب) — نستنى رجوعه قبل ما ننهي المكالمة
        _dropGraceTimer?.cancel();
        _dropGraceTimer = Timer(_dropGrace, () => _handleRemoteUserLeft(uid));
      } else {
        _handleRemoteUserLeft(uid);
      }
    };

    _agoraService.onRemoteVideoChanged = (uid, enabled) {
      if (remoteUid != null && uid != remoteUid) return;
      if (isRemoteVideoEnabled == enabled) return;
      isRemoteVideoEnabled = enabled;
      debugPrint('📹 [CALL_CUBIT] Remote video enabled=$enabled for uid=$uid');
      if (!isClosed && !_isEnding) {
        emit(CallRemoteVideoUpdated(uid, enabled));
      }
    };
  }

  void _setupPusherListener() {
    void callback(int endedCallId) {
      debugPrint(
          '🛑 [CALL_CUBIT] Received onCallEndedByPeer from Pusher: callId=$endedCallId');
      if (isBookingCall) return; // في الحجز لا نخرج المعلم عند خروج/إلغاء الطالب
      if (callId == null || endedCallId == 0 || callId == endedCallId) {
        _handleRemoteUserLeft(0);
      }
    }

    _pusherCallback = callback;
    CallService.onCallEndedByPeer = callback;
  }

  /// يمسح الـ callback فقط لو لسه بتاعنا (حتى لا نمسح callback كيوبت جديد)
  void _clearPusherListener() {
    if (identical(CallService.onCallEndedByPeer, _pusherCallback)) {
      CallService.onCallEndedByPeer = null;
    }
    _pusherCallback = null;
  }

  // ───────────────────────── Status check (Fallback) ─────────────────────────

  void _startStatusCheckTimer(int callId) {
    _pollCallId = callId;
    _scheduleStatusCheck();
  }

  /// يعيد جدولة الفحص بالمدة المناسبة:
  /// 5 ثوانٍ أثناء انتظار الطالب، 10 ثوانٍ بعد انضمامه.
  void _scheduleStatusCheck() {
    final id = _pollCallId;
    if (id == null || isClosed || _isEnding) return;

    _statusCheckTimer?.cancel();
    final interval =
        remoteUid != null ? _connectedPollInterval : _waitingPollInterval;
    _statusCheckTimer = Timer.periodic(interval, (_) => _checkCallStatus(id));
  }

  void _stopStatusCheck() {
    _statusCheckTimer?.cancel();
    _statusCheckTimer = null;
    _pollCallId = null;
  }

  Future<void> _checkCallStatus(int id) async {
    if (isClosed || _isEnding) {
      _stopStatusCheck();
      return;
    }
    // قفل: لا تُرسل طلب جديد والسابق لسه منتظر
    if (_isCheckingStatus) return;
    _isCheckingStatus = true;

    try {
      final detail = await _callsRepo.getCallDetail(id);
      if (isClosed || _isEnding) return;

      if (detail.status) {
        final status = detail.data.status.toLowerCase();
        if (!isBookingCall && _endedStatuses.contains(status)) {
          debugPrint(
              '🛑 [CALL_CUBIT] Server reported call status as "$status". Ending call.');
          _handleRemoteUserLeft(0);
        }
      }
    } catch (_) {
      // تجاهل أي خطأ مؤقت في الاتصال أثناء المكالمة
    } finally {
      _isCheckingStatus = false;
    }
  }

  // ───────────────────────────────────────────────────────────────────────────

  void _handleRemoteUserLeft(int uid) {
    if (_isEnding) return;
    _isEnding = true;
    debugPrint(
        '🛑 [CALL_CUBIT] Student ended the call or disconnected. Emitting CallRemoteUserLeft.');
    remoteUid = null;
    _timer?.cancel();
    _dropGraceTimer?.cancel();
    _dropGraceTimer = null;
    _stopStatusCheck();
    _clearPusherListener();

    if (!isClosed) {
      emit(CallRemoteUserLeft(uid));
    }
  }

  void toggleMic() {
    isMicOn = !isMicOn;
    _agoraService.muteLocalMic(!isMicOn);
    emitToggles();
  }

  Future<void> toggleCam() async {
    if (!isCamOn) {
      var camStatus = await Permission.camera.status;
      if (!camStatus.isGranted) {
        camStatus = await Permission.camera.request();
        if (!camStatus.isGranted) {
          AppLogger.instance.log('CALL_CUBIT', 'camera permission denied');
          return;
        }
      }
    }
    isCamOn = !isCamOn;
    await _agoraService.enableLocalVideo(isCamOn);
    emitToggles();
  }

  void toggleMushaf() {
    isMushafOpen = !isMushafOpen;
    emitToggles();
  }

  void toggleSpeaker() {
    isSpeakerOn = !isSpeakerOn;
    _agoraService.setEnableSpeakerphone(isSpeakerOn);
    emitToggles();
  }

  void emitToggles() {
    if (isClosed || _isEnding) return;
    emit(CallTogglesUpdated(
      isMicOn: isMicOn,
      isCamOn: isCamOn,
      isMushafOpen: isMushafOpen,
      isSpeakerOn: isSpeakerOn,
    ));
  }

  void _startTimer() {
    _timer?.cancel();
    _secondsElapsed = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _secondsElapsed++;
      if (!isClosed && !_isEnding) {
        emit(CallTimerUpdated(_formatDuration(_secondsElapsed)));
      }
    });
  }

  String _formatDuration(int totalSeconds) {
    int minutes = totalSeconds ~/ 60;
    int seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  /// leaveChannel مرة واحدة فقط (endCall + close ما يكررهاش)
  Future<void> _leaveChannelOnce() async {
    if (_hasLeftChannel) return;
    _hasLeftChannel = true;
    try {
      await _agoraService.leaveChannel();
    } catch (_) {}
  }

  Future<void> endCall({bool notifyExternalEnd = false}) async {
    // منع الاستدعاء المزدوج (ضغطتين على زر الإنهاء مثلاً)
    if (_endCallRequested) return;
    _endCallRequested = true;

    _isEnding = true;
    if (CallService.activeCallId == callId) {
      CallService.activeCallId = null;
    }
    if (CallService.activeCallCubit == this) {
      CallService.activeCallCubit = null;
    }
    _timer?.cancel();
    _dropGraceTimer?.cancel();
    _dropGraceTimer = null;
    _bookingEndTimer?.cancel();
    _bookingEndTimer = null;
    _stopStatusCheck();
    _clearPusherListener();
    _resetAgoraHandlers();

    await _leaveChannelOnce();

    if (callId != null) {
      CallService.markLocallyDismissed(callId.toString());
      try {
        await FlutterCallkitIncoming.endCall(
            CallService.callUuid(callId.toString()));
      } catch (_) {}
      try {
        if (isBookingCall) {
          debugPrint(
              '🚀 [CALL CUBIT] Ending booking call with call_session_id: $callId');
          await _bookingsRepo.endBooking(callId!);
        } else {
          debugPrint('🚀 [CALL CUBIT] Ending direct call with callId: $callId');
          await _callsRepo.endCall(callId!);
        }
      } catch (e) {
        debugPrint('⚠️ Error ending call on server: $e');
      }
    }

    if (notifyExternalEnd && !isClosed) {
      emit(CallEndedExternally());
    }
  }

  void _resetAgoraHandlers() {
    _agoraService.onUserJoined = null;
    _agoraService.onUserLeft = null;
    _agoraService.onRemoteVideoChanged = null;
  }

  @override
  Future<void> close() async {
    AppLogger.instance.log('CALL_CUBIT', 'close() callId=$callId');
    _isEnding = true;
    if (CallService.activeCallId == callId) {
      CallService.activeCallId = null;
    }
    if (CallService.activeCallCubit == this) {
      CallService.activeCallCubit = null;
    }
    _timer?.cancel();
    _dropGraceTimer?.cancel();
    _dropGraceTimer = null;
    _bookingEndTimer?.cancel();
    _bookingEndTimer = null;
    _stopStatusCheck();
    _clearPusherListener();
    _resetAgoraHandlers();
    await _leaveChannelOnce();
    return super.close();
  }
}
