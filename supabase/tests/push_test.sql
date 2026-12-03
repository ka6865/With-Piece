begin;
select plan(22);

-- a·b 커플, c·d 다른 커플
insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a1'), ('00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000c1'), ('00000000-0000-0000-0000-0000000000d1');
update users set nickname = '하나' where id = '00000000-0000-0000-0000-0000000000a1';
insert into couples (id, user_a_id, user_b_id, started_on) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '2026-01-01');
update users set active_couple_id = '10000000-0000-0000-0000-000000000001'
  where id in ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1');
insert into trips (id, couple_id, title, started_on, ended_on, status, source) values
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '속초', '2026-10-03', '2026-10-03', 'confirmed', 'manual');
delete from private.push_outbox;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);

-- 기기 등록
select lives_ok($$ select register_push_device('aa11', 'production') $$, '내 기기 토큰을 등록한다');
select lives_ok($$ select register_push_device('aa11', 'production') $$, '같은 토큰을 다시 등록해도 된다');
select is((select count(*)::int from push_devices), 1, '내 기기만 보인다');
select throws_ok($$ select register_push_device('aa11', 'staging') $$, '23514', null, '환경 값은 두 가지뿐이다');
select throws_ok($$ insert into push_devices (token, user_id, environment)
  values ('zz', '00000000-0000-0000-0000-0000000000b1', 'production') $$,
  '42501', null, '기기 행을 직접 넣지 못한다');

-- 알림 설정
select lives_ok($$ select set_push_muted_kinds(array['photos']) $$, '사진 알림을 끈다');
select is((select muted_kinds from push_settings), array['photos'], '내 설정을 읽는다');
select throws_ok($$ select set_push_muted_kinds(array['ads']) $$, '23514', null, '없는 종류는 거부한다');

-- 사진·댓글은 상대에게만 쌓인다
insert into photos (trip_id, couple_id, object_key, width, height, byte_size) values
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001',
   '10000000-0000-0000-0000-000000000001/30000000-0000-0000-0000-000000000001/a.heic', 1, 1, 1),
  ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001',
   '10000000-0000-0000-0000-000000000001/30000000-0000-0000-0000-000000000001/b.heic', 1, 1, 1);
insert into guestbook_entries (trip_id, couple_id, content)
  values ('30000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', '또 가자');

reset role;
select is((select count(*)::int from private.push_outbox where kind = 'photos'
  and recipient_id = '00000000-0000-0000-0000-0000000000b1'), 2, '사진마다 상대에게 쌓인다');
select is((select count(*)::int from private.push_outbox where kind = 'comments'
  and recipient_id = '00000000-0000-0000-0000-0000000000b1'), 1, '댓글은 상대에게 쌓인다');
select is((select count(*)::int from private.push_outbox
  where recipient_id = '00000000-0000-0000-0000-0000000000a1'), 0, '내 행동은 나에게 알리지 않는다');

-- 함께 간 날: 상대가 먼저 승인한 (날짜, 조각)을 내가 승인하면 상대에게 알린다
insert into photo_days (user_id, day, region_id, photo_count) values
  ('00000000-0000-0000-0000-0000000000a1', '2026-10-03', '32060', 3),
  ('00000000-0000-0000-0000-0000000000b1', '2026-10-03', '32060', 2),
  ('00000000-0000-0000-0000-0000000000b1', '2026-10-04', '32060', 2);
insert into photo_day_shares (couple_id, user_id, day, region_id) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b1', '2026-10-04', '32060');
select is((select count(*)::int from private.push_outbox where kind = 'trips'), 0, '혼자 승인한 날은 알리지 않는다');
insert into photo_day_shares (couple_id, user_id, day, region_id) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000b1', '2026-10-03', '32060');
insert into photo_day_shares (couple_id, user_id, day, region_id) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', '2026-10-03', '32060');
select is((select recipient_id from private.push_outbox where kind = 'trips'),
  '00000000-0000-0000-0000-0000000000b1'::uuid, '겹친 날이 생기면 먼저 승인한 상대에게 알린다');

-- 발송 묶음: 조용한 시간이 지나야 꺼내고, 끈 종류는 버린다
select is((select count(*)::int from claim_push_batch(interval '1 hour')), 0, '방금 쌓인 묶음은 아직 꺼내지 않는다');
insert into push_devices (token, user_id, environment) values ('bb22', '00000000-0000-0000-0000-0000000000b1', 'sandbox');
insert into push_settings (user_id, muted_kinds) values ('00000000-0000-0000-0000-0000000000b1', array['comments']);
select results_eq(
  $$ select kind, event_count::int, actor_name, tokens from claim_push_batch(interval '0') order by kind $$,
  $$ values ('photos', 2, '하나', '[{"token": "bb22", "environment": "sandbox"}]'::jsonb),
            ('trips', 1, '하나', '[{"token": "bb22", "environment": "sandbox"}]'::jsonb) $$,
  '상대 기기로 종류별로 묶어 꺼내고 끈 종류는 뺀다');
select is((select count(*)::int from private.push_outbox), 0, '꺼낸 묶음과 끈 종류는 대기열에서 지운다');

-- 연결과 삭제 요청
insert into couples (id, user_a_id, user_b_id) values
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000d1');
update users set active_couple_id = '10000000-0000-0000-0000-000000000002'
  where id in ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000d1');
select is((select count(*)::int from private.push_outbox where kind = 'joined'
  and recipient_id = '00000000-0000-0000-0000-0000000000c1'), 1, '연결되면 초대한 사람에게 알린다');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
select request_account_deletion();
reset role;
select is((select count(*)::int from private.push_outbox where kind = 'deletion'
  and recipient_id = '00000000-0000-0000-0000-0000000000b1'), 1, '삭제를 요청하면 상대에게 알린다');

-- 잘못된 토큰 정리와 권한
select lives_ok($$ select forget_push_tokens(array['bb22']) $$, '서비스 역할은 만료 토큰을 지운다');
select is((select count(*)::int from push_devices where token = 'bb22'), 0, '만료 토큰이 지워진다');
set local role authenticated;
select throws_ok($$ select * from claim_push_batch(interval '0') $$, '42501', null, '앱은 발송 묶음을 꺼내지 못한다');
select throws_ok($$ select forget_push_tokens(array['aa11']) $$, '42501', null, '앱은 토큰 정리를 부르지 못한다');

select * from finish();
rollback;
