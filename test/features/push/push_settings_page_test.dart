import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woori_piece/core/result/result.dart';
import 'package:woori_piece/data/repositories/push_repository.dart';
import 'package:woori_piece/data/repositories/repository_providers.dart';
import 'package:woori_piece/features/push/push_settings_page.dart';

class FakePushRepository implements PushRepository {
  Set<PushKind> muted = {PushKind.photos};
  final saved = <Set<PushKind>>[];

  @override
  Future<Result<Set<PushKind>>> mutedKinds() async => Ok({...muted});

  @override
  Future<Result<void>> setMutedKinds(Set<PushKind> kinds) async {
    saved.add(kinds);
    muted = kinds;
    return const Ok(null);
  }

  @override
  Future<Result<bool>> registerThisDevice() async => const Ok(true);
}

void main() {
  testWidgets('알림 다섯 종류를 보이고 끈 종류만 서버에 저장한다', (tester) async {
    final repo = FakePushRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pushRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: PushSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SwitchListTile), findsNWidgets(5));
    final photos = find.widgetWithText(SwitchListTile, '사진');
    expect(tester.widget<SwitchListTile>(photos).value, isFalse);

    await tester.tap(photos);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, '글'));
    await tester.pumpAndSettle();

    expect(repo.saved, [
      <PushKind>{},
      {PushKind.comments},
    ]);
    expect(tester.widget<SwitchListTile>(photos).value, isTrue);
  });
}
