-- 상대에게 보내는 푸시 알림(설계 12.3). 행동이 생기면 트리거가 대기열에 쌓고,
-- pg_cron이 30초마다 push-dispatch 함수를 불러 조용해진 묶음만 꺼내 APNs로 보낸다.
-- 알림 본문에는 종류와 상대 닉네임, 장수만 넣는다. 지역 이름과 댓글 본문은 Apple 서버를 거치지 않는다.
-- 함수 URL은 환경별로 Vault에 넣는다. 인증은 daily-cleanup과 같은 Vault 토큰을 쓴다:
--   select vault.create_secret('https://<ref>.supabase.co/functions/v1/push-dispatch', 'push_dispatch_url');

create table public.push_devices (
  token text primary key,
  user_id uuid not null references public.users (id) on delete cascade,
  environment text not null check (environment in ('sandbox', 'production')),
  updated_at timestamptz not null default now()
);
create index push_devices_user_idx on public.push_devices (user_id);
alter table public.push_devices enable row level security;
grant select, delete on public.push_devices to authenticated;
create policy push_devices_select on public.push_devices
  for select to authenticated using (user_id = (select auth.uid()));
create policy push_devices_delete on public.push_devices
  for delete to authenticated using (user_id = (select auth.uid()));

create table public.push_settings (
  user_id uuid primary key references public.users (id) on delete cascade,
  muted_kinds text[] not null default '{}'
    check (muted_kinds <@ array['joined', 'photos', 'comments', 'trips', 'deletion'])
);
alter table public.push_settings enable row level security;
grant select on public.push_settings to authenticated;
create policy push_settings_select on public.push_settings
  for select to authenticated using (user_id = (select auth.uid()));

create table private.push_outbox (
  id bigint generated always as identity primary key,
  recipient_id uuid not null references public.users (id) on delete cascade,
  actor_id uuid references public.users (id) on delete set null,
  kind text not null check (kind in ('joined', 'photos', 'comments', 'trips', 'deletion')),
  created_at timestamptz not null default now()
);
create index push_outbox_group_idx on private.push_outbox (recipient_id, kind, created_at);
alter table private.push_outbox enable row level security;

-- 한 기기는 마지막으로 로그인한 계정 하나에만 속한다
create function public.register_push_device(p_token text, p_environment text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  insert into public.push_devices (token, user_id, environment)
  values (p_token, auth.uid(), p_environment)
  on conflict (token) do update
    set user_id = excluded.user_id, environment = excluded.environment, updated_at = now();
end $$;
revoke execute on function public.register_push_device(text, text) from public, anon;
grant execute on function public.register_push_device(text, text) to authenticated;

create function public.set_push_muted_kinds(p_kinds text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  insert into public.push_settings (user_id, muted_kinds) values (auth.uid(), p_kinds)
  on conflict (user_id) do update set muted_kinds = excluded.muted_kinds;
end $$;
revoke execute on function public.set_push_muted_kinds(text[]) from public, anon;
grant execute on function public.set_push_muted_kinds(text[]) to authenticated;

-- 커플의 다른 한 사람에게 쌓는다. 활성 커플이 아니면 쌓지 않는다
create function private.enqueue_push(p_couple_id uuid, p_actor_id uuid, p_kind text) returns void
language sql security definer set search_path = '' as $$
  insert into private.push_outbox (recipient_id, actor_id, kind)
  select case when c.user_a_id = p_actor_id then c.user_b_id else c.user_a_id end, p_actor_id, p_kind
  from public.couples c
  where c.id = p_couple_id and c.status = 'active' and p_actor_id in (c.user_a_id, c.user_b_id);
$$;

create function private.push_on_couple() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- 초대를 받아들인 사람이 user_b다(join_couple)
  perform private.enqueue_push(new.id, new.user_b_id, 'joined');
  return null;
end $$;
create trigger couples_push after insert on public.couples
  for each row execute function private.push_on_couple();

create function private.push_on_photo() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.enqueue_push(new.couple_id, new.uploaded_by, 'photos');
  return null;
end $$;
create trigger photos_push after insert on public.photos
  for each row execute function private.push_on_photo();

create function private.push_on_comment() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform private.enqueue_push(new.couple_id, new.author_id, 'comments');
  return null;
end $$;
create trigger guestbook_entries_push after insert on public.guestbook_entries
  for each row execute function private.push_on_comment();
create trigger photo_comments_push after insert on public.photo_comments
  for each row execute function private.push_on_comment();

-- 상대가 이미 승인한 (날짜, 조각)을 내가 승인해 교집합이 새로 생기면 상대에게 알린다
create function private.push_on_share() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.photo_day_shares s
             where s.couple_id = new.couple_id and s.user_id <> new.user_id
               and s.day = new.day and s.region_id = new.region_id) then
    perform private.enqueue_push(new.couple_id, new.user_id, 'trips');
  end if;
  return null;
end $$;
create trigger photo_day_shares_push after insert on public.photo_day_shares
  for each row execute function private.push_on_share();

-- request_account_deletion은 요청 시각을 먼저 쓰고 커플을 아카이브하므로 이 시점엔 아직 활성이다
create function private.push_on_deletion() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.deletion_requested_at is null and new.deletion_requested_at is not null
     and new.active_couple_id is not null then
    perform private.enqueue_push(new.active_couple_id, new.id, 'deletion');
  end if;
  return null;
end $$;
create trigger users_push_deletion after update of deletion_requested_at on public.users
  for each row execute function private.push_on_deletion();

-- 받는 사람·종류별로 마지막 행동 뒤 p_quiet만큼 조용해진 묶음을 꺼내며 지운다.
-- 사진 여러 장을 올리는 동안 알림이 여러 번 가지 않게 한다. 꺼낸 뒤 발송이 실패해도 다시 보내지 않는다
create function public.claim_push_batch(p_quiet interval)
returns table (recipient_id uuid, kind text, event_count bigint, actor_name text, tokens jsonb)
language plpgsql security definer set search_path = '' as $$
begin
  return query
  with ready as (
    select o.recipient_id, o.kind from private.push_outbox o
    group by o.recipient_id, o.kind
    having max(o.created_at) <= now() - p_quiet
  ), taken as (
    delete from private.push_outbox o using ready r
    where o.recipient_id = r.recipient_id and o.kind = r.kind
    returning o.recipient_id, o.kind, o.actor_id, o.created_at
  ), grouped as (
    select t.recipient_id, t.kind, count(*) as event_count,
      (array_agg(t.actor_id order by t.created_at desc))[1] as actor_id
    from taken t group by t.recipient_id, t.kind
  )
  select g.recipient_id, g.kind, g.event_count, u.nickname,
    jsonb_agg(jsonb_build_object('token', d.token, 'environment', d.environment) order by d.token)
  from grouped g
  join public.push_devices d on d.user_id = g.recipient_id
  left join public.users u on u.id = g.actor_id
  left join public.push_settings s on s.user_id = g.recipient_id
  where not (g.kind = any (coalesce(s.muted_kinds, '{}')))
  group by g.recipient_id, g.kind, g.event_count, u.nickname;
end $$;
revoke execute on function public.claim_push_batch(interval) from public, anon, authenticated;
grant execute on function public.claim_push_batch(interval) to service_role;

-- APNs가 더 이상 유효하지 않다고 답한 토큰을 지운다
create function public.forget_push_tokens(p_tokens text[]) returns void
language sql security definer set search_path = '' as $$
  delete from public.push_devices where token = any (p_tokens);
$$;
revoke execute on function public.forget_push_tokens(text[]) from public, anon, authenticated;
grant execute on function public.forget_push_tokens(text[]) to service_role;

-- 대기열이 비어 있거나 Vault 설정이 없는 환경(로컬)에서는 함수를 부르지 않는다
select cron.schedule('push-dispatch', '30 seconds', $job$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'push_dispatch_url'),
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (
        select decrypted_secret from vault.decrypted_secrets where name = 'daily_cleanup_token')
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 25000
  )
  where exists (select 1 from private.push_outbox)
    and exists (select 1 from vault.decrypted_secrets where name = 'push_dispatch_url')
    and exists (select 1 from vault.decrypted_secrets where name = 'daily_cleanup_token');
$job$);
