# 우리들의 조각

커플이 함께 다녀온 대한민국 시·군·구를 퍼즐 조각으로 채우는 추억 기록 앱.
설계는 `docs/superpowers/specs/2026-11-17-우리만의조각-design.md`, 작업 규칙은 `AGENTS.md`에 있다.

## 지도 애셋 재현

```text
dart run tool/build_map_assets.dart
flutter test
dart analyze

regions_v1.json: 229조각, 79,868점, 1,680,480바이트
provinces_v1.json: 17시도, 30,623점, 637,805바이트
```

`flutter analyze`는 저장소 경로의 한글 때문에 분석 서버가 죽어 `dart analyze`로 대신한다.
원본과 해시는 `tool/map_source/README.md`에 있다.

## 로컬 Supabase

Docker Desktop을 켠 뒤:

```bash
supabase start -x studio,imgproxy,vector,logflare,edge-runtime,supavisor
supabase status -o env        # API_URL, PUBLISHABLE_KEY를 env/local.json에 넣는다(env/example.json 형식)
supabase db reset --debug     # 마이그레이션과 regions 기준 데이터 적용
supabase test db              # RLS·RPC pgTAP
bash supabase/tests/join_race.sh
bash supabase/tests/photo_day_shares_race.sh
flutter test                  # 스택이 떠 있으면 test/supabase 통합 테스트도 돈다
flutter run --dart-define-from-file=env/local.json
```

Kakao 로그인을 로컬에서 쓰려면 `supabase/.env`에 `SUPABASE_AUTH_EXTERNAL_KAKAO_CLIENT_ID`와 `SUPABASE_AUTH_EXTERNAL_KAKAO_SECRET`을 넣는다. 이 파일은 커밋하지 않는다. 쓰지 않을 때는 `supabase stop`으로 끈다.

## 출시 빌드

```bash
flutter build ios --release --dart-define-from-file=env/prod.json
```

`env/prod.json`(gitignore)에 출시용 프로젝트의 `SUPABASE_URL`과 `SUPABASE_PUBLISHABLE_KEY`를 둔다. 오류 진단을 켜려면 `SENTRY_DSN`과 `SENTRY_ENVIRONMENT`를 추가한다.
`DEV_SOLO`를 넣지 않는다. 넣지 않으면 초대 코드 BGMS가 일반 코드로 처리된다(설계 13.1).
개발용 빌드는 `env/cloud.json`(개발 프로젝트, `DEV_SOLO`=true)을 쓴다.

App Store Connect 업로드는 Xcode의 Apple ID 로그인 대신 API 키(App Manager, 키 ID `K3S32SHDTR`)로 한다. 로그인 만료와 2단계 인증에 영향을 받지 않는다. 키 원본은 키체인 `Woori Piece ASC API`에 base64로 있고, 업로드할 때만 임시 파일로 꺼냈다가 지운다. `ios/ExportOptions.plist`는 `method`=`app-store-connect`, `destination`=`upload`, `teamID`=`5GWA9MF48H`다.

```bash
KEY=$(mktemp -t asc).p8
security find-generic-password -s 'Woori Piece ASC API' -a K3S32SHDTR -w | base64 -d > "$KEY"
xcodebuild -exportArchive -archivePath build/ios/archive/<이름>.xcarchive \
  -exportOptionsPlist ios/ExportOptions.plist -exportPath "$(mktemp -d)" -allowProvisioningUpdates \
  -authenticationKeyPath "$KEY" -authenticationKeyID K3S32SHDTR \
  -authenticationKeyIssuerID a59fb5b1-556d-4c5b-8866-2d934c09b987
rm -P "$KEY"
```

아카이브를 만든 뒤 Sentry에 디버그 심볼을 올린다. 설정은 `pubspec.yaml`의 `sentry:` 절이고, 토큰은 키체인
`sentry-auth-token`(org:ci 범위)에 있다. `build/` 아래의 dSYM과 바이너리를 올리므로 아카이브를 `build/`에 둔다.

```bash
SENTRY_AUTH_TOKEN=$(security find-generic-password -s sentry-auth-token -a woori-piece -w) dart run sentry_dart_plugin
```

App Store 업로드 때 나오는 `Sentry.framework` dSYM 누락 경고는 미리 빌드된 Sentry 바이너리 때문이며 Apple 쪽 크래시 보고에만 영향이 있다.

대상 Supabase 프로젝트의 Apple 제공자와 수동 계정 연결을 설정하고, Apple Client IDs에
기존 웹 Services ID와 iOS Bundle ID를 순서대로 넣는다. 아래 Apple 계정 처리 함수를 설정한 뒤
빌드에 `--dart-define=APPLE_SIGN_IN_ENABLED=true`를 추가하거나 환경 JSON에
`"APPLE_SIGN_IN_ENABLED": true`를 넣는다.

심사용 TestFlight 빌드에는 `--dart-define=REVIEW_SIGN_IN_ENABLED=true`를 추가한다.
App Store Connect에는 별도로 생성한 테스트 계정을 등록한다. 계정과 비밀번호를 빌드 설정에 넣지 않는다.

### Apple 계정 처리

- DB 마이그레이션 적용 후 `apple-account`와 `daily-cleanup` 함수를 배포한다.
- 두 함수가 사용하는 Edge Secrets에 `APPLE_NATIVE_CLIENT_ID`, `APPLE_WEB_CLIENT_ID`, `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_BASE64`, `APPLE_TOKEN_ENCRYPTION_KEY`를 등록한다. 마지막 값은 별도로 생성한 32바이트 키의 Base64다. 두 키는 앱과 저장소에 두지 않으며, 보관된 토큰을 복호화하는 데 같은 암호화 키가 필요하다.
- Apple 기본 App ID의 서버 알림 주소에 `https://<project-ref>.supabase.co/functions/v1/apple-account`를 설정한다. 이 함수는 Apple 알림의 서명을 확인하고, 앱 호출은 Supabase 사용자 세션으로 검증한다.
- iPhone에서 Apple 첫 로그인과 기존 카카오 계정 연결을 확인한다. 테스트 계정에서 계정 삭제 일정이 만료됐을 때 Apple 철회가 먼저 실행되는지 확인한다. 토큰이 없는 이전 계정은 기존 삭제 절차를 수행하며 Apple 설정의 수동 연결 해제 방법을 안내한다.

`deno test --no-lock supabase/functions/apple-lifecycle_test.mjs`와
`node --test supabase/functions/daily-cleanup/index_test.mjs`로 서버 로직을 검증한다.

## 푸시 알림

상대의 행동(연결, 사진, 글, 함께 간 곳, 계정 삭제 요청)을 트리거가 `private.push_outbox`에 쌓고, `pg_cron`이 30초마다 `push-dispatch` 함수를 불러 APNs로 보낸다(설계 12.3). 환경마다 아래를 설정한다.

- Vault: `select vault.create_secret('https://<ref>.supabase.co/functions/v1/push-dispatch', 'push_dispatch_url');` 인증은 `daily_cleanup_token`을 같이 쓴다.
- Edge Secrets: `APNS_KEY_ID`(TZK377NJU9), `APNS_PRIVATE_KEY_BASE64`(키체인 `Woori Piece APNs`의 값). `APPLE_TEAM_ID`, `APPLE_NATIVE_CLIENT_ID`는 Apple 계정 처리와 같이 쓴다.
- 함수 배포: `supabase functions deploy push-dispatch`
- 서버 로직 검증: `npx deno@2 test --no-lock supabase/functions/push_test.mjs`

## 무료 사진 한도

사진은 커플마다 두 사람 합산 1,000장까지 올릴 수 있다. `photos` INSERT 트리거가 같은 커플의 등록을 advisory lock으로 직렬화해 현재 장수를 세고, 한도 이상이면 `photo_limit_exceeded`로 거부한다. 지우면 그만큼 다시 올릴 수 있고, 아카이브된 이전 커플의 사진은 세지 않는다. 사용량은 계정 설정에 `photo_usage()` RPC 값으로 표시하며, 업로드 화면은 90% 이상일 때 남은 장수를 안내한다.

기본값은 `private.photo_quota_defaults`, 커플별 예외는 `private.couple_photo_quota_overrides`에 있다. 둘 다 클라이언트 정책이 없어 SQL로만 바꾸며, 앱 업데이트 없이 바로 적용된다.

## 비교할 기록 선택

미승인 사진 스캔 결과는 폰에만 저장한다. 비교를 승인한 날짜·지역·장수만 서버에 저장하며, 기기를 바꿔도 기존 승인은 유지된다.
최신화 탭의 **최신화하기**로 사진첩을 다시 읽은 뒤 **비교할 기록 선택**에서 날짜·지역을 고르고 저장하면, 두 사람이 각각 승인한 기록의 교집합으로 여행 후보를 만든다. 승인한 날짜·지역은 상대가 알아낼 수 있으므로 공개해도 되는 기록만 고른다. 승인 범위는 현재 커플에만 적용된다. 상대가 승인을 바꾸면 커플 전용 Realtime 알림을 받아 교집합을 다시 읽는다. 지도 안내를 닫거나, 안내가 열려 있을 때 직접 새로 확인할 수 있다. 다른 기기에서 승인한 기록도 선택 화면에 표시하며, 저장은 내가 바꾼 항목에만 적용한다.

설정은 커플이 없어도 열 수 있다. 사귄 날은 계정 설정에서 수정한다. 연결 전에는 계정 설정에서 **전체 다시 스캔**을 할 수 있다.
이전 버전에서 업로드한 기록은 새 버전에서 다시 승인해야 비교에 사용된다.

## 정리 작업(daily-cleanup)

`supabase/functions/daily-cleanup`은 유예가 끝난 계정 삭제, 고아 사진 파일 정리, 만료 초대 정리를 한다.
정리 작업은 만료된 요청을 잠가 처리 시작을 기록한 뒤 사진 파일 → 공동 기록 → Auth 계정 순서로 지운다. 실패하면 다음 실행에서 재시도한다. 작업은 마이그레이션이 매일 03:00 KST로 등록한다.

정리 함수를 출시 프로젝트에 배포한다.

```bash
supabase functions deploy daily-cleanup --project-ref <ref>
```

해당 환경의 SQL Editor에서 첫 배포 때 Vault 값을 등록한다. 기존 값이 있으면 해당 비밀을 갱신한다.

```sql
select vault.create_secret(
  encode(extensions.gen_random_bytes(32), 'hex'), 'daily_cleanup_token'
);
select vault.create_secret(
  'https://<ref>.supabase.co/functions/v1/daily-cleanup', 'daily_cleanup_url'
);
```

다음 예약 실행 뒤 함수 로그와 스케줄러의 HTTP 응답에서 성공 여부를 확인한다. 토큰과 함수 주소가 준비되면 예약된 작업이 호출을 시작한다.

출시 환경과 관계 변경·수익화의 검증 기준은 [출시와 후속 버전 검토](docs/reviews/release-readiness.md)에 있다. 앱 전체 리뷰와 항목별 후속 작업은 [앱 리뷰 기록](docs/reviews/2026-11-24-app-review.md)에 있다.

## 원본 기준 검증

`tools/`의 Python 스크립트는 설계 문서의 확정값을 원본에서 다시 계산한다. 상세 GeoJSON은
저장소에 넣지 않으므로 받아서 쓴다.

```bash
curl -L --fail https://raw.githubusercontent.com/southkorea/southkorea-maps/master/kostat/2018/json/skorea-municipalities-2018-geo.json -o geo.json
python3 tools/verify_region_pieces.py geo.json     # 조각 229, 시도별 분모
python3 tools/verify_hittest.py geo.json           # 본토 228개 내부점 판정 실패 0
python3 tools/topo_to_flat.py tool/map_source/skorea-municipalities-2018-topo-simple.json flat.json
python3 tools/build_adjacency.py flat.json adjacency_v1.json   # 인접 584, 보완 후 590
```

2026-11-17 기준 상세 GeoJSON의 SHA-256은
`14c174c880d45c3c62aa97d9d4fc0d8605f0999560a4b70096567a8eb77f2ca9`이고 위 값이 모두 재현된다.

정리 함수의 순서·실패 전파 테스트는 Node 26 이상에서 `node --test supabase/functions/daily-cleanup/index_test.mjs`로 실행한다. Supabase 호출은 대체하며 실제 클라우드 데이터를 지우지 않는다.
