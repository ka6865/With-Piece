import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show OAuthProvider, Session, User;
import 'package:woori_piece/app/app.dart';
import 'package:woori_piece/app/router.dart';
import 'package:woori_piece/core/result/result.dart';
import 'package:woori_piece/data/repositories/repository_providers.dart';
import 'package:woori_piece/features/auth/auth_state.dart';
import 'package:woori_piece/data/repositories/couple_repository.dart';
import 'package:woori_piece/features/push/push_settings_page.dart';
import 'package:woori_piece/features/scan/realtime_sync.dart';
import 'package:woori_piece/core/supabase/supabase_providers.dart';
import 'package:woori_piece/map_data/map_asset.dart';
import 'package:woori_piece/map_data/map_asset_loader.dart';

import 'fakes.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:woori_piece/features/guide/guide.dart';

// 테스트에서 단계를 바꿀 수 있게 한다
class StageController extends Notifier<AppStage> {
  StageController(this.initial);

  final AppStage initial;

  @override
  AppStage build() => initial;

  void set(AppStage stage) => state = stage;
}

final provinces = MapAsset.parse(
  File('assets/map/provinces_v1.json').readAsStringSync(),
);
final regions = MapAsset.parse(
  File('assets/map/regions_v1.json').readAsStringSync(),
);

Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  required AppStage stage,
  String location = '/',
  FakeAuthRepository? auth,
  Stream<Session?>? sessions,
  FakeCoupleRepository? coupleRepository,
  Couple? couple,
  void Function()? onRealtimeStart,
  bool introSeen = true,
}) async {
  SharedPreferences.setMockInitialValues({
    IntroPage.seenKey: ?(introSeen ? true : null),
  });
  final prefs = await SharedPreferences.getInstance();
  final controller = NotifierProvider<StageController, AppStage>(
    () => StageController(stage),
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      sessionUserIdProvider.overrideWithValue('me'),
      appStageProvider.overrideWith((ref) => ref.watch(controller)),
      sessionProvider.overrideWith((ref) => sessions ?? Stream.value(null)),
      currentCoupleProvider.overrideWith((ref) async => couple),
      pushRegistrationProvider.overrideWith((ref) {}),
      realtimeSyncProvider.overrideWith((ref) {
        onRealtimeStart?.call();
      }),
      initialLocationProvider.overrideWithValue(location),
      authRepositoryProvider.overrideWithValue(auth ?? FakeAuthRepository()),
      coupleRepositoryProvider.overrideWithValue(
        coupleRepository ?? FakeCoupleRepository(),
      ),
      provinceMapAssetProvider.overrideWith((ref) => provinces),
      regionMapAssetProvider.overrideWith((ref) => regions),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const WooriPieceApp(),
    ),
  );
  await tester.pumpAndSettle();
  stageOf = (s) => container.read(controller.notifier).set(s);
  return container;
}

late void Function(AppStage) stageOf;

void main() {
  testWidgets('세션이 없으면 로그인 화면', (tester) async {
    await pumpApp(tester, stage: AppStage.signedOut);
    expect(find.text('카카오로 시작하기'), findsOneWidget);
  });

  testWidgets('심사용 로그인은 활성화한 빌드에서만 접속 정보를 전달한다', (tester) async {
    final auth = FakeAuthRepository();
    await pumpApp(tester, stage: AppStage.signedOut, auth: auth);
    final launch = find.text('심사용 로그인');
    if (!const bool.fromEnvironment('REVIEW_SIGN_IN_ENABLED')) {
      expect(launch, findsNothing);
      return;
    }
    await tester.tap(launch);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '이메일'),
      ' reviewer@example.com ',
    );
    await tester.enterText(
      find.widgetWithText(TextField, '비밀번호'),
      'test-password',
    );
    await tester.tap(find.widgetWithText(FilledButton, '로그인'));
    await tester.pumpAndSettle();
    expect(auth.reviewSignInCalls, [
      (email: 'reviewer@example.com', password: 'test-password'),
    ]);
    expect(auth.signInCalls, isEmpty);
  });

  testWidgets('Apple 버튼은 활성화한 빌드에서 Apple 로그인을 시작한다', (tester) async {
    final auth = FakeAuthRepository();
    await pumpApp(tester, stage: AppStage.signedOut, auth: auth);
    final button = find.bySemanticsLabel('Apple로 로그인');
    if (!const bool.fromEnvironment('APPLE_SIGN_IN_ENABLED')) {
      expect(button, findsNothing);
      return;
    }
    expect(button, findsOneWidget);
    await tester.tap(button);
    expect(auth.signInCalls, [OAuthProvider.apple]);
    expect(auth.linkCalls, isEmpty);
  });

  testWidgets('카카오 계정 설정의 Apple 버튼은 현재 계정에 연결한다', (tester) async {
    final auth = FakeAuthRepository();
    await pumpApp(
      tester,
      stage: AppStage.needsCouple,
      location: '/settings/accounts',
      auth: auth,
    );
    final button = find.text('Apple 연결');
    if (!const bool.fromEnvironment('APPLE_SIGN_IN_ENABLED')) {
      expect(button, findsNothing);
      return;
    }
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(auth.linkCalls, [OAuthProvider.apple]);
    expect(auth.signInCalls, isEmpty);
  });

  testWidgets('연결 콜백으로 같은 계정의 수단이 바뀌면 새 목록을 보여준다', (tester) async {
    final auth = FakeAuthRepository();
    final sessions = StreamController<Session?>();
    addTearDown(sessions.close);
    await pumpApp(
      tester,
      stage: AppStage.needsCouple,
      location: '/settings/accounts',
      auth: auth,
      sessions: sessions.stream,
    );
    expect(find.text('Apple'), findsNothing);

    auth.identityCount = 2;
    sessions.add(
      Session(
        accessToken: 'test-token',
        tokenType: 'bearer',
        user: User(
          id: 'me',
          appMetadata: const {},
          userMetadata: const {},
          aud: 'authenticated',
          createdAt: '2026-01-01',
          identities: (await auth.identities()).valueOrThrow,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Apple'), findsOneWidget);
    expect(find.text('Apple 연결'), findsNothing);
  });

  testWidgets('커플이 없으면 초대 화면', (tester) async {
    await pumpApp(tester, stage: AppStage.needsCouple);
    expect(find.text('연인과 연결하기'), findsOneWidget);
    expect(find.text('계정 설정'), findsOneWidget);
    expect(find.text('지난 기록'), findsOneWidget);
  });

  testWidgets('커플 연결 전에도 계정 설정으로 이동할 수 있다', (tester) async {
    await pumpApp(tester, stage: AppStage.needsCouple);
    await tester.tap(find.text('계정 설정'));
    await tester.pumpAndSettle();
    expect(find.text('계정 연결'), findsOneWidget);
    expect(find.text('전체 다시 스캔'), findsOneWidget);
  });

  testWidgets('설정의 사귄 날 수정 경로에서 고른 날짜를 저장한다', (tester) async {
    final couples = FakeCoupleRepository();
    await pumpApp(
      tester,
      stage: AppStage.ready,
      location: '/settings/accounts',
      coupleRepository: couples,
      couple: Couple(
        id: 'couple-1',
        partnerId: 'partner-1',
        startedOn: DateTime(2020, 1, 1),
      ),
    );
    await tester.tap(find.text('사귄 날 수정'));
    await tester.pumpAndSettle();
    expect(find.text('사귄 날 수정'), findsOneWidget);
    expect(find.text('날짜 바꾸기'), findsOneWidget);
    await tester.tap(find.text('날짜 바꾸기'));
    await tester.pumpAndSettle();
    // 달력은 기기 언어와 상관없이 한국어다
    expect(find.text('취소'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(couples.startedOnCalls, [DateTime(2020, 1, 1)]);
  });

  testWidgets('세션이 없어도 앱이 전역 실시간 갱신 provider를 watch한다', (tester) async {
    var started = false;
    await pumpApp(
      tester,
      stage: AppStage.signedOut,
      onRealtimeStart: () => started = true,
    );
    expect(started, isTrue);
  });

  testWidgets('사귄 날이 없으면 사귄 날 화면', (tester) async {
    await pumpApp(tester, stage: AppStage.needsStartedOn);
    expect(find.text('언제부터 함께였나요?'), findsOneWidget);
  });

  testWidgets('커플이 아닌 단계의 계정 설정에는 하단 탭이 없다', (tester) async {
    await pumpApp(
      tester,
      stage: AppStage.needsCouple,
      location: '/settings/accounts',
    );
    expect(find.text('계정 연결'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('설정 탭에서 커플 연결이 끊기면 초대 화면으로 간다', (tester) async {
    await pumpApp(tester, stage: AppStage.ready, location: '/settings');
    expect(find.byType(NavigationBar), findsOneWidget);
    stageOf(AppStage.needsCouple);
    await tester.pumpAndSettle();
    expect(find.text('연인과 연결하기'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('커플 상태의 설정 탭에는 하단 탭이 있다', (tester) async {
    await pumpApp(tester, stage: AppStage.ready, location: '/settings');
    expect(find.text('계정 연결'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('커플이면 설정에 다시 스캔과 비교할 기록 선택이 없다', (tester) async {
    await pumpApp(
      tester,
      stage: AppStage.ready,
      location: '/settings',
      couple: Couple(
        id: 'couple-1',
        partnerId: 'partner-1',
        startedOn: DateTime(2020, 1, 1),
      ),
    );
    expect(find.text('사귄 날 수정'), findsOneWidget);
    expect(find.text('전체 다시 스캔'), findsNothing);
    expect(find.text('비교할 기록 선택'), findsNothing);
  });

  testWidgets('모두 갖추면 홈', (tester) async {
    await pumpApp(tester, stage: AppStage.ready, location: '/login');
    expect(find.text('우리의 조각'), findsOneWidget);
  });

  testWidgets('초대 코드를 새로 받으면 옛 코드 대신 새 코드를 보여준다', (tester) async {
    final couples = FakeCoupleRepository();
    await pumpApp(
      tester,
      stage: AppStage.needsCouple,
      coupleRepository: couples,
    );
    await tester.tap(find.text('초대 코드 만들기'));
    await tester.pumpAndSettle();
    expect(find.text('MYCODE2345'), findsOneWidget);
    await tester.tap(find.byTooltip('새 코드 받기'));
    await tester.pumpAndSettle();
    expect(couples.regenerations, 1);
    expect(find.text('MYCODE2345'), findsNothing);
    expect(find.text('NEWCODE1ZZ'), findsOneWidget);
  });

  testWidgets('처음 연결 화면에 오면 소개 카드를 한 번 보여주고 ?로 다시 연다', (tester) async {
    await pumpApp(tester, stage: AppStage.needsCouple, introSeen: false);
    expect(find.text('1 / 4'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('다음'));
      await tester.pumpAndSettle();
    }
    expect(find.text('먼저 연인과 연결해요'), findsNothing);
    await tester.tap(find.text('시작하기'));
    await tester.pumpAndSettle();
    expect(find.text('연인과 연결하기'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(IntroPage.seenKey), isTrue);
    await tester.tap(find.byTooltip('소개 보기'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 4'), findsOneWidget);
  });

  testWidgets('소개를 본 기기에서는 다시 띄우지 않는다', (tester) async {
    await pumpApp(tester, stage: AppStage.needsCouple);
    expect(find.text('1 / 4'), findsNothing);
    expect(find.text('연인과 연결하기'), findsOneWidget);
  });

  testWidgets('로그인 전에 받은 초대 코드를 로그인 뒤 입력칸에 채운다', (tester) async {
    await pumpApp(
      tester,
      stage: AppStage.signedOut,
      location: '/invite?code=ABCDEFGHJK',
    );
    expect(find.text('카카오로 시작하기'), findsOneWidget);
    stageOf(AppStage.needsCouple);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'ABCDEFGHJK'), findsOneWidget);
  });

  testWidgets('커플이 없는 화면은 다른 로그인 방법을 안내하고 로그아웃할 수 있다', (tester) async {
    final auth = FakeAuthRepository();
    await pumpApp(tester, stage: AppStage.needsCouple, auth: auth);
    await tester.scrollUntilVisible(
      find.textContaining('다른 방법으로 로그인했을 수 있어요'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('다른 방법으로 로그인했을 수 있어요'), findsOneWidget);
    await tester.tap(find.text('로그아웃'));
    await tester.pump();
    expect(auth.signOutCalls, 1);
  });

  testWidgets('신원이 하나뿐이면 연결 해제 버튼이 비활성이다', (tester) async {
    await pumpApp(
      tester,
      stage: AppStage.ready,
      location: '/settings/accounts',
    );
    final button = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '연결 해제'),
    );
    expect(button.onPressed, isNull);
  });
}
