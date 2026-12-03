import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/result/result.dart';

// 상대 소식 알림의 종류. 서버 push_settings.muted_kinds의 값과 같다(설계 12.3)
enum PushKind { joined, photos, comments, trips, deletion }

class PushRepository {
  const PushRepository(this._client, this._prefs, [this._channel = _push]);

  static const _push = MethodChannel('kr.wooripiece/push');
  // 로그아웃 때 이 기기의 토큰을 서버에서 지우려고 기억한다
  static const tokenKey = 'push_token';

  final SupabaseClient _client;
  final SharedPreferences _prefs;
  final MethodChannel _channel;

  // 알림 권한을 묻고 받은 토큰을 내 계정에 등록한다. 거절하면 false
  Future<Result<bool>> registerThisDevice() => guard(() async {
    final token = await _channel.invokeMethod<String>('register');
    if (token == null) return false;
    await _client.rpc(
      'register_push_device',
      params: {
        'p_token': token,
        // shortcut: 릴리즈 빌드를 운영 APNs로 본다. 개발 서명 릴리즈 빌드의 토큰은 APNs가 거부해
        // 서버가 지운다. 문제가 되면 프로비저닝의 aps-environment를 네이티브에서 읽는다
        'p_environment': kReleaseMode ? 'production' : 'sandbox',
      },
    );
    await _prefs.setString(tokenKey, token);
    return true;
  });

  Future<Result<Set<PushKind>>> mutedKinds() => guard(() async {
    final row = await _client
        .from('push_settings')
        .select('muted_kinds')
        .maybeSingle();
    final names = (row?['muted_kinds'] as List?)?.cast<String>() ?? const [];
    return {
      for (final kind in PushKind.values)
        if (names.contains(kind.name)) kind,
    };
  });

  Future<Result<void>> setMutedKinds(Set<PushKind> kinds) => guard(() async {
    await _client.rpc(
      'set_push_muted_kinds',
      params: {
        'p_kinds': [for (final k in kinds) k.name],
      },
    );
  });
}
