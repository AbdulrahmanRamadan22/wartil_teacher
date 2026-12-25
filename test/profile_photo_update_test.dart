import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waratel_app/core/networking/api_constants.dart';
import 'package:waratel_app/features/profile/data/api/profile_api.dart';
import 'package:waratel_app/features/profile/data/repos/profile_repo.dart';

typedef _MockHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  final _MockHandler handler;

  _FakeHttpClientAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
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

void main() {
  test('ProfileRepo.updateProfilePhoto posts FormData with profile_photo_path only',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('profile_photo_test');
    final tempFile = File('${tempDir.path}/avatar.jpg');
    await tempFile.writeAsBytes([1, 2, 3, 4]);

    try {
      RequestOptions? captured;
      final dio = Dio(BaseOptions(baseUrl: ApiConstants.baseUrl));
      dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
        captured = options;
        return _jsonResponse({'status': true, 'message': '.'}, 200);
      });

      final repo = ProfileRepo(ProfileApi(dio));
      final message = await repo.updateProfilePhoto(tempFile.path);

      expect(captured?.method, 'POST');
      expect(captured?.path, ApiConstants.teacherProfileUpdate);
      expect(captured?.data, isA<FormData>());
      final formData = captured!.data as FormData;
      expect(formData.fields, isEmpty);
      expect(formData.files.length, 1);
      expect(formData.files.first.key, 'profile_photo_path');
      expect(message, 'تم تحديث صورة الملف الشخصي بنجاح');
    } finally {
      await tempDir.delete(recursive: true);
    }
  });
}
