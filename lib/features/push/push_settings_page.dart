import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result/result.dart';
import '../../core/supabase/supabase_providers.dart';
import '../../data/repositories/push_repository.dart';
import '../../data/repositories/repository_providers.dart';

// 로그인하면 알림 권한을 묻고 이 기기를 내 계정에 등록한다. 권한 창은 처음 한 번만 뜬다
final pushRegistrationProvider = Provider<void>((ref) {
  if (ref.watch(sessionUserIdProvider) == null) return;
  ref.read(pushRepositoryProvider).registerThisDevice();
});

final mutedPushKindsProvider = FutureProvider.autoDispose<Set<PushKind>>(
  (ref) async => (await ref.watch(pushRepositoryProvider).mutedKinds())
      .valueOrThrow,
);

const pushKindLabels = {
  PushKind.joined: ('연결', '상대가 내 연결 코드로 들어왔을 때'),
  PushKind.photos: ('사진', '상대가 여행에 사진을 올렸을 때'),
  PushKind.comments: ('글', '상대가 방명록이나 사진에 글을 남겼을 때'),
  PushKind.trips: ('함께 간 곳', '두 사람의 기록이 새로 겹쳤을 때'),
  PushKind.deletion: ('계정 삭제', '상대가 계정 삭제를 요청했을 때'),
};

class PushSettingsPage extends ConsumerWidget {
  const PushSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = ref.watch(mutedPushKindsProvider);
    Future<void> toggle(Set<PushKind> current, PushKind kind, bool on) async {
      final next = on ? ({...current}..remove(kind)) : {...current, kind};
      final result = await ref.read(pushRepositoryProvider).setMutedKinds(next);
      if (result is Err && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('알림 설정을 바꾸지 못했어요')),
        );
      }
      ref.invalidate(mutedPushKindsProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('알림')),
      body: switch (muted) {
        AsyncData(:final value) => ListView(
          children: [
            for (final kind in PushKind.values)
              SwitchListTile(
                title: Text(pushKindLabels[kind]!.$1),
                subtitle: Text(pushKindLabels[kind]!.$2),
                value: !value.contains(kind),
                onChanged: (on) => toggle(value, kind, on),
              ),
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                '알림에는 상대 이름과 장수만 담기고 지역 이름이나 글 내용은 담기지 않아요. '
                '알림을 아예 받지 않으려면 iPhone 설정에서 끌 수 있어요.',
              ),
            ),
          ],
        ),
        AsyncError() => const Center(child: Text('알림 설정을 불러오지 못했어요')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}
