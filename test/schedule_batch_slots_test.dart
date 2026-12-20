import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waratel_app/core/networking/api_constants.dart';
import 'package:waratel_app/features/schedule/data/api/schedule_api.dart';
import 'package:waratel_app/features/schedule/data/repos/schedule_repo.dart';
import 'package:waratel_app/features/schedule/logic/cubit/schedule_cubit.dart';
import 'package:waratel_app/features/schedule/logic/cubit/schedule_state.dart';

typedef _MockHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  final _MockHandler handler;

  _FakeHttpClientAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> body, int statusCode) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

List<Map<String, String>> _buildSlots(int count) {
  return List.generate(count, (i) {
    final startMin = i * 30;
    final endMin = (i + 1) * 30;
    String fmt(int m) =>
        '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    return {'start_time': fmt(startMin), 'end_time': fmt(endMin)};
  });
}

void main() {
  test('ScheduleApi.addBatchSlots limits concurrency to 2 and reports progress',
      () async {
    int activeRequests = 0;
    int maxObservedConcurrency = 0;

    final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      activeRequests++;
      if (activeRequests > maxObservedConcurrency) {
        maxObservedConcurrency = activeRequests;
      }
      await Future.delayed(const Duration(milliseconds: 15));
      activeRequests--;
      return _jsonResponse({'status': true, 'message': 'ok'}, 200);
    });

    final api = ScheduleApi(
      dio,
      chunkDelay: const Duration(milliseconds: 10),
      retryDelay: Duration.zero,
    );

    final progressEvents = <int>[];
    final slots = _buildSlots(7);
    final result = await api.addBatchSlots(
      date: '2026-12-21',
      slots: slots,
      onProgress: (completed, total) {
        expect(total, equals(7));
        progressEvents.add(completed);
      },
    );

    expect(maxObservedConcurrency, lessThanOrEqualTo(2));
    expect(result.isFullSuccess, isTrue);
    expect(result.succeededCount, equals(7));
    expect(result.failedCount, equals(0));
    expect(progressEvents, equals([1, 2, 3, 4, 5, 6, 7]));
  });

  test('ScheduleApi.addBatchSlots isolates partial failures with server error',
      () async {
    final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      final data = options.data as Map<String, dynamic>;
      if (data['start_time'] == '01:00') {
        return _jsonResponse(
          {'status': false, 'message': 'الموعد متعارض مع موعد آخر'},
          422,
        );
      }
      return _jsonResponse({'status': true, 'message': 'ok'}, 200);
    });

    final api = ScheduleApi(
      dio,
      chunkDelay: Duration.zero,
      retryDelay: Duration.zero,
    );

    final result = await api.addBatchSlots(
      date: '2026-12-21',
      slots: _buildSlots(5),
    );

    expect(result.isPartialSuccess, isTrue);
    expect(result.succeededCount, equals(4));
    expect(result.failedCount, equals(1));
    expect(result.failedSlots.first['start_time'], equals('01:00'));
    expect(result.firstErrorMessage, equals('الموعد متعارض مع موعد آخر'));
  });

  test('ScheduleApi.addBatchSlots retries transient 429 once and succeeds',
      () async {
    final attempts = <String, int>{};
    final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      final data = options.data as Map<String, dynamic>;
      final startTime = data['start_time'] as String;
      attempts[startTime] = (attempts[startTime] ?? 0) + 1;
      if (startTime == '00:30' && attempts[startTime] == 1) {
        return _jsonResponse({'message': 'Too Many Requests'}, 429);
      }
      return _jsonResponse({'status': true, 'message': 'ok'}, 200);
    });

    final api = ScheduleApi(
      dio,
      chunkDelay: Duration.zero,
      retryDelay: Duration.zero,
    );

    final result = await api.addBatchSlots(
      date: '2026-12-21',
      slots: _buildSlots(3),
    );

    expect(result.isFullSuccess, isTrue);
    expect(attempts['00:30'], equals(2));
  });

  test('ScheduleCubit emits progress then AddSlotsPartialSuccess and reloads',
      () async {
    final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
    dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
      if (options.path.contains(ApiConstants.teacherMySlots)) {
        return _jsonResponse({
          'status': true,
          'message': 'ok',
          'data': {'calendar': {}},
        }, 200);
      }
      final data = options.data as Map<String, dynamic>;
      if (data['start_time'] == '00:30') {
        return _jsonResponse({'status': false, 'message': 'فشل في الموعد'}, 500);
      }
      return _jsonResponse({'status': true, 'message': 'ok'}, 200);
    });

    final api = ScheduleApi(
      dio,
      chunkDelay: Duration.zero,
      retryDelay: Duration.zero,
    );
    final cubit = ScheduleCubit(ScheduleRepo(api));
    final emitted = <ScheduleState>[];
    final sub = cubit.stream.listen(emitted.add);

    await cubit.addSlots(date: '2026-12-21', slots: _buildSlots(3));
    await Future.delayed(Duration.zero);

    await sub.cancel();
    await cubit.close();

    final loadingStates = emitted.whereType<AddSlotsLoading>().toList();
    expect(loadingStates.first.completed, equals(0));
    expect(loadingStates.last.completed, equals(3));
    expect(emitted.whereType<AddSlotsPartialSuccess>().length, equals(1));
    final partial = emitted.whereType<AddSlotsPartialSuccess>().first;
    expect(partial.succeededCount, equals(2));
    expect(partial.failedSlots.length, equals(1));
    expect(emitted.whereType<ScheduleLoading>(), isEmpty);
    expect(emitted.whereType<ScheduleLoaded>().length, equals(1));
  });
}
