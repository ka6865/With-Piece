import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:woori_piece/core/result/result.dart';
import 'package:woori_piece/data/repositories/auth_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('마지막으로 쓴 제공자를 기억한다', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    // 네트워크를 쓰지 않는 경로만 본다
    final client = SupabaseClient('http://127.0.0.1:1', 'unused');
    expect(AuthRepository(client, prefs).lastProvider, isNull);
    await AuthRepository(client, prefs).rememberProvider(OAuthProvider.kakao);
    expect(AuthRepository(client, prefs).lastProvider, OAuthProvider.kakao);
  });

  test('iOS Apple 로그인은 로그인한 세션으로 인증 코드만 전달한다', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const channel = MethodChannel(
      'com.aboutyou.dart_packages.sign_in_with_apple',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late String nativeNonce;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'performAuthorizationRequest');
      nativeNonce = (call.arguments as List).single['nonce'] as String;
      return {
        'type': 'appleid',
        'authorizationCode': 'test-apple-code',
        'identityToken': 'test-apple-id-token',
        'userIdentifier': 'apple-user',
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final body = base64Url.encode(utf8.encode('{"exp":2147483647}'));
    final sessionToken = 'e30.$body.test';
    final requests = <String>[];
    final client = SupabaseClient(
      'https://example.invalid',
      'test-key',
      httpClient: MockClient((request) async {
        requests.add(request.url.path);
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path == '/auth/v1/token') {
          expect(request.url.queryParameters['grant_type'], 'id_token');
          expect(payload['provider'], 'apple');
          expect(payload['id_token'], 'test-apple-id-token');
          expect(
            sha256.convert(utf8.encode(payload['nonce'] as String)).toString(),
            nativeNonce,
          );
          return http.Response(
            jsonEncode({
              'access_token': sessionToken,
              'refresh_token': 'test-session-refresh',
              'token_type': 'bearer',
              'user': {'id': 'apple-user', 'app_metadata': <String, String>{}},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/functions/v1/apple-account');
        expect(request.headers['authorization'], 'Bearer $sessionToken');
        expect(payload, {'code': 'test-apple-code'});
        return http.Response('', 204);
      }),
    );
    addTearDown(client.dispose);
    final result = await AuthRepository(
      client,
      prefs,
    ).signIn(OAuthProvider.apple);
    expect(requests, ['/auth/v1/token', '/functions/v1/apple-account']);
    expect(result, isA<Ok>());
  });
}
