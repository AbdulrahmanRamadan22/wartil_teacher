import 'dart:math' as math;
import 'package:dio/dio.dart';
import '../../../../core/networking/api_constants.dart';
import '../models/schedule_models.dart';

class _SlotSubmitAttempt {
  final Map<String, String> slot;
  final bool succeeded;
  final String? errorMessage;
  final bool isUnauthorized;

  const _SlotSubmitAttempt({
    required this.slot,
    required this.succeeded,
    this.errorMessage,
    this.isUnauthorized = false,
  });
}

class ScheduleApi {
  static const int _batchChunkSize = 2;
  static const Duration _defaultChunkDelay = Duration(milliseconds: 120);
  static const Duration _defaultRetryDelay = Duration(milliseconds: 600);

  final Dio _dio;
  final Duration _chunkDelay;
  final Duration _retryDelay;

  ScheduleApi(
    this._dio, {
    Duration chunkDelay = _defaultChunkDelay,
    Duration retryDelay = _defaultRetryDelay,
  })  : _chunkDelay = chunkDelay,
        _retryDelay = retryDelay;

  /// GET /teacher/my-slots
  Future<MySlotsResponse> getMySlots({int page = 1, int perPage = 5}) async {
    final response = await _dio.get(
      ApiConstants.teacherMySlots,
      queryParameters: {
        'page': page,
        'per_page': perPage,
      },
    );
    return MySlotsResponse.fromJson(response.data as Map<String, dynamic>);
  }

  Future<AddSlotsResponse> _postSingleSlot({
    required String date,
    required String startTime,
    required String endTime,
  }) async {
    final response = await _dio.post(
      ApiConstants.teacherSlots,
      data: {
        'date': date,
        'start_time': startTime,
        'end_time': endTime,
      },
    );
    if (response.data is Map<String, dynamic>) {
      return AddSlotsResponse.fromJson(response.data as Map<String, dynamic>);
    }
    return const AddSlotsResponse(status: true, message: 'تم الإضافة بنجاح');
  }

  /// POST /teacher/slots - one request per slot
  Future<bool> addSingleSlot({
    required String date,
    required String startTime,
    required String endTime,
  }) async {
    final result = await _postSingleSlot(
      date: date,
      startTime: startTime,
      endTime: endTime,
    );
    return result.status;
  }

  /// إرسال المواعيد على دفعات صغيرة متتالية لتفادي ضغط الطلبات المتزامنة على الخادم
  /// مع معالجة الفشل الجزئي وتحديث التقدم أولاً بأول.
  Future<BatchSlotsResult> addBatchSlots({
    required String date,
    required List<Map<String, String>> slots,
    void Function(int completed, int total)? onProgress,
  }) async {
    final total = slots.length;
    if (total == 0) {
      return const BatchSlotsResult(
        totalCount: 0,
        succeededSlots: [],
        failedSlots: [],
      );
    }

    final succeededSlots = <Map<String, String>>[];
    final failedSlots = <Map<String, String>>[];
    String? firstErrorMessage;
    var completed = 0;

    for (var i = 0; i < total; i += _batchChunkSize) {
      final chunkEnd = math.min(i + _batchChunkSize, total);
      final chunk = slots.sublist(i, chunkEnd);

      final attempts = await Future.wait(
        chunk.map((slot) => _submitSlotSafely(date, slot, () {
              completed++;
              onProgress?.call(completed, total);
            })),
      );

      var unauthorized = false;
      for (final attempt in attempts) {
        if (attempt.succeeded) {
          succeededSlots.add(attempt.slot);
        } else {
          failedSlots.add(attempt.slot);
          firstErrorMessage ??= attempt.errorMessage;
          if (attempt.isUnauthorized) unauthorized = true;
        }
      }

      if (unauthorized) {
        for (var j = chunkEnd; j < total; j++) {
          failedSlots.add(Map<String, String>.from(slots[j]));
        }
        break;
      }

      if (chunkEnd < total && _chunkDelay > Duration.zero) {
        await Future.delayed(_chunkDelay);
      }
    }

    return BatchSlotsResult(
      totalCount: total,
      succeededSlots: succeededSlots,
      failedSlots: failedSlots,
      firstErrorMessage: firstErrorMessage,
    );
  }

  Future<_SlotSubmitAttempt> _submitSlotSafely(
    String date,
    Map<String, String> slot,
    void Function() onSettled,
  ) async {
    final slotCopy = Map<String, String>.from(slot);
    final startTime = slotCopy['start_time'] ?? '';
    final endTime = slotCopy['end_time'] ?? '';

    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final result = await _postSingleSlot(
            date: date,
            startTime: startTime,
            endTime: endTime,
          );
          if (result.status) {
            return _SlotSubmitAttempt(slot: slotCopy, succeeded: true);
          }
          return _SlotSubmitAttempt(
            slot: slotCopy,
            succeeded: false,
            errorMessage: result.message.isNotEmpty
                ? result.message
                : 'فشل في إضافة الموعد',
          );
        } on DioException catch (e) {
          final statusCode = e.response?.statusCode;
          if (statusCode == 401) {
            return _SlotSubmitAttempt(
              slot: slotCopy,
              succeeded: false,
              errorMessage: 'غير مصرح، يرجى تسجيل الدخول مجدداً',
              isUnauthorized: true,
            );
          }

          final isTransientServer = statusCode == 429 ||
              (statusCode != null && statusCode >= 500 && statusCode <= 504);
          if (attempt == 0 && isTransientServer) {
            if (_retryDelay > Duration.zero) {
              await Future.delayed(_retryDelay);
            }
            continue;
          }

          return _SlotSubmitAttempt(
            slot: slotCopy,
            succeeded: false,
            errorMessage: _extractDioErrorMessage(e),
          );
        } catch (e) {
          return _SlotSubmitAttempt(
            slot: slotCopy,
            succeeded: false,
            errorMessage: 'حدث خطأ غير متوقع: $e',
          );
        }
      }

      return _SlotSubmitAttempt(
        slot: slotCopy,
        succeeded: false,
        errorMessage: 'فشل في إضافة الموعد',
      );
    } finally {
      onSettled();
    }
  }

  String _extractDioErrorMessage(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return 'انتهت مهلة الاتصال، تحقق من الإنترنت';
    }
    if (e.type == DioExceptionType.connectionError) {
      return 'تعذّر الاتصال بالخادم، تحقق من الإنترنت';
    }

    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    if (data is Map) {
      final errors = data['errors'];
      if (errors is Map && errors.isNotEmpty) {
        final firstError = errors.values.first;
        if (firstError is List && firstError.isNotEmpty) {
          return firstError.first.toString();
        }
        return firstError.toString();
      }
      final serverMessage =
          data['message'] ?? data['error'] ?? data['msg'];
      if (serverMessage != null && serverMessage.toString().trim().isNotEmpty) {
        return serverMessage.toString();
      }
    }

    if (statusCode == 429) {
      return 'الضغط مرتفع على الخادم، حاول بعد قليل';
    }
    if (statusCode != null && statusCode >= 500) {
      return 'خطأ في الخادم، حاول مرة أخرى لاحقاً';
    }
    return 'فشل في إضافة الموعد (${statusCode ?? "?"})';
  }

  /// DELETE /teacher/slots/{id}
  Future<DeleteSlotResponse> deleteSlot(int slotId) async {
    final response = await _dio.delete(
      '${ApiConstants.teacherSlots}/$slotId',
    );
    return DeleteSlotResponse.fromJson(response.data as Map<String, dynamic>);
  }

  /// POST /teacher/slots-by-day  (server only supports POST for this route)
  Future<DeleteSlotsByDayResponse> deleteSlotsByDay(String date) async {
    final response = await _dio.post(
      ApiConstants.teacherSlotsByDay,
      data: {
        'date': date,
      },
    );
    return DeleteSlotsByDayResponse.fromJson(
        response.data as Map<String, dynamic>);
  }
}
