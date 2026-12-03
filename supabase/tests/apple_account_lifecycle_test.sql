begin;
select plan(13);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000aa001'),
  ('00000000-0000-0000-0000-0000000aa002');
insert into auth.identities (id, user_id, provider_id, provider, identity_data, created_at) values
  ('00000000-0000-0000-0000-0000000aa011', '00000000-0000-0000-0000-0000000aa001',
   'test-apple-subject', 'apple', '{"sub":"test-apple-subject"}', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000aa012', '00000000-0000-0000-0000-0000000aa001',
   'test-kakao-subject', 'kakao', '{"sub":"test-kakao-subject"}', now() - interval '2 days');
insert into auth.sessions (id, user_id, created_at) values
  ('00000000-0000-0000-0000-0000000aa021', '00000000-0000-0000-0000-0000000aa001', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000aa022', '00000000-0000-0000-0000-0000000aa001', now()),
  ('00000000-0000-0000-0000-0000000aa023', '00000000-0000-0000-0000-0000000aa002', now() - interval '2 days');

select ok(not has_function_privilege('authenticated',
  'public.store_apple_credential(uuid,text,text,timestamptz)', 'EXECUTE'), '클라이언트는 토큰을 직접 쓸 수 없다');
select ok(not has_function_privilege('anon',
  'public.apply_apple_account_event(text,text,timestamptz)', 'EXECUTE'), '공개 호출은 DB의 알림 검증 경계를 우회할 수 없다');
select ok(not has_function_privilege('authenticated',
  'public.apple_credentials_for_deletion(uuid)', 'EXECUTE'), '클라이언트는 철회 데이터를 꺼낼 수 없다');
select is(store_apple_credential('00000000-0000-0000-0000-0000000aa002',
  'test-apple-subject', 'foreign-cipher', now()), false, '다른 계정 소유 Apple 신원은 저장하지 않는다');
select is(store_apple_credential('00000000-0000-0000-0000-0000000aa001',
  'test-apple-subject', 'old-cipher', now() - interval '2 days'), true, '연결된 신원에 보관한다');
select is((select count(*)::int from apple_credentials_for_deletion(
  '00000000-0000-0000-0000-0000000aa001')), 0, '삭제가 시작되기 전에는 내보내지 않는다');
select lives_ok($$ select apply_apple_account_event('test-apple-subject',
  'consent-revoked', now() - interval '1 day') $$, 'Apple 철회 알림을 반영한다');
select is((select array_agg(id order by id)::text from auth.sessions where id in (
  '00000000-0000-0000-0000-0000000aa021', '00000000-0000-0000-0000-0000000aa022',
  '00000000-0000-0000-0000-0000000aa023')),
  '{00000000-0000-0000-0000-0000000aa022,00000000-0000-0000-0000-0000000aa023}',
  'Apple 신원 소유자의 알림 이전 세션만 종료한다');
select ok(exists(select 1 from auth.identities where provider_id = 'test-kakao-subject'
  and provider = 'kakao'), '기존 카카오 신원은 유지한다');
select is(store_apple_credential('00000000-0000-0000-0000-0000000aa001',
  'test-apple-subject', 'stale-cipher', now() - interval '36 hours'), false, '철회보다 오래된 토큰을 거부한다');
select is(store_apple_credential('00000000-0000-0000-0000-0000000aa001',
  'test-apple-subject', 'new-cipher', now()), true, '새 Apple 인증 토큰은 저장한다');

do $$
begin
  perform apply_apple_account_event('test-apple-subject', 'consent-revoked', now() - interval '1 day');
  update public.users set deletion_requested_at = now() - interval '31 days', deletion_started_at = now()
    where id = '00000000-0000-0000-0000-0000000aa001';
end;
$$;
select is((select ciphertext from apple_credentials_for_deletion(
  '00000000-0000-0000-0000-0000000aa001')), 'new-cipher', '재전송은 새 인증을 건드리지 않고 최종 정리만 읽는다');
select is(store_apple_credential('00000000-0000-0000-0000-0000000aa001',
  'test-apple-subject', 'late-cipher', now()), false, '최종 삭제가 시작된 계정은 토큰 교체를 막는다');

select * from finish();
rollback;
