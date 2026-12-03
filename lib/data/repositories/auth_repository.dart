import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/result/result.dart';
import 'push_repository.dart';

class AuthRepository {
  const AuthRepository(this._client, this._prefs);

  static const providers = [
    OAuthProvider.kakao,
    if (bool.fromEnvironment('APPLE_SIGN_IN_ENABLED')) OAuthProvider.apple,
  ];
  static const reviewSignInEnabled = bool.fromEnvironment(
    'REVIEW_SIGN_IN_ENABLED',
  );
  static const callbackUrl = 'kr.wooripiece.wooripiece://login-callback';
  static const _lastProviderKey = 'last_provider';
  // 앱 안 브라우저(SFSafariViewController)는 콜백 딥링크로 이동해도 스스로 닫히지 않는다.
  // 외부 브라우저로 열어야 콜백이 앱을 바로 다시 띄운다
  static const _launchMode = LaunchMode.externalApplication;

  final SupabaseClient _client;
  final SharedPreferences _prefs;

  // 계정 갈라짐을 줄이려고 로그인 화면에서 먼저 보여준다(설계 10.2)
  OAuthProvider? get lastProvider {
    final name = _prefs.getString(_lastProviderKey);
    return OAuthProvider.values.where((p) => p.name == name).firstOrNull;
  }

  Future<void> rememberProvider(OAuthProvider provider) =>
      _prefs.setString(_lastProviderKey, provider.name);

  Future<Result<void>> signIn(OAuthProvider provider) => guard(() async {
    await rememberProvider(provider);
    if (provider == OAuthProvider.apple && _usesNativeApple) {
      return _authenticateApple();
    }
    await _client.auth.signInWithOAuth(
      provider,
      redirectTo: callbackUrl,
      authScreenLaunchMode: _launchMode,
    );
  });

  Future<Result<void>> signInForReview(String email, String password) async {
    if (!reviewSignInEnabled) return const Err(AppError.validation);
    return guard(() async {
      await _client.auth.signInWithPassword(email: email, password: password);
    });
  }

  // 로그인된 세션에 신원을 더한다. signInWithOAuth를 쓰면 새 계정으로 갈라진다(설계 10.2)
  Future<Result<void>> link(OAuthProvider provider) => guard(() async {
    if (provider == OAuthProvider.apple && _usesNativeApple) {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw const AuthException('Session missing');
      return _authenticateApple(linkTo: userId);
    }
    await _client.auth.linkIdentity(
      provider,
      redirectTo: callbackUrl,
      authScreenLaunchMode: _launchMode,
    );
  });

  static bool get _usesNativeApple =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<void> _authenticateApple({String? linkTo}) async {
    final nonce = _client.auth.generateRawNonce();
    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: [AppleIDAuthorizationScopes.email],
        nonce: sha256.convert(utf8.encode(nonce)).toString(),
      );
    } on SignInWithAppleAuthorizationException catch (error) {
      if (error.code == AuthorizationErrorCode.canceled) return;
      rethrow;
    }
    final idToken = credential.identityToken;
    if (idToken == null || credential.authorizationCode.isEmpty) {
      throw const AuthException('Incomplete Apple credentials');
    }
    if (linkTo != null && _client.auth.currentUser?.id != linkTo) {
      throw const AuthException('Session changed');
    }
    final response = linkTo == null
        ? await _client.auth.signInWithIdToken(
            provider: OAuthProvider.apple,
            idToken: idToken,
            nonce: nonce,
          )
        : await _client.auth.linkIdentityWithIdToken(
            provider: OAuthProvider.apple,
            idToken: idToken,
            nonce: nonce,
          );
    final session = response.session;
    if (session == null || (linkTo != null && session.user.id != linkTo)) {
      throw const AuthException('Unexpected Apple session');
    }
    await _client.functions.invoke(
      'apple-account',
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
      body: {'code': credential.authorizationCode},
    );
  }

  Future<Result<List<UserIdentity>>> identities() =>
      guard(() => _client.auth.getUserIdentities());

  // 마지막 신원을 끊으면 로그인 수단이 사라진다
  Future<Result<void>> unlink(UserIdentity identity) async {
    final current = await identities();
    return switch (current) {
      Ok(:final value) when value.length < 2 => const Err(AppError.validation),
      Ok() => guard(() => _client.auth.unlinkIdentity(identity)),
      Err(:final error) => Err(error),
    };
  }

  Future<Result<void>> signOut() => guard(() async {
    // 다음 사람이 이 기기에서 앞사람의 알림을 받지 않게 토큰을 먼저 지운다. 실패해도 로그아웃한다
    final pushToken = _prefs.getString(PushRepository.tokenKey);
    if (pushToken != null) {
      try {
        await _client.from('push_devices').delete().eq('token', pushToken);
      } catch (_) {}
      await _prefs.remove(PushRepository.tokenKey);
    }
    await _client.auth.signOut();
  });
}
