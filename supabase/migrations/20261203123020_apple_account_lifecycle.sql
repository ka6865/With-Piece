create schema if not exists private;

create table private.apple_account_credentials (
  user_id uuid not null references auth.users(id) on delete cascade,
  apple_subject text not null,
  ciphertext text,
  authorized_at timestamptz,
  revoked_at timestamptz,
  primary key (user_id, apple_subject)
);
alter table private.apple_account_credentials enable row level security;
revoke all on private.apple_account_credentials from public, anon, authenticated, service_role;

-- Apple이 응답한 식별자를 연결한 사용자만 같은 행을 갱신할 수 있다.
create function public.store_apple_credential(
  p_user_id uuid, p_subject text, p_ciphertext text, p_authorized_at timestamptz
) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.users u
  where u.id = p_user_id and u.deletion_started_at is null
  for update;
  if not found or not exists (
    select 1 from auth.identities i
    where i.user_id = p_user_id and i.provider = 'apple' and i.provider_id = p_subject
  ) then
    return false;
  end if;

  insert into private.apple_account_credentials as old
    (user_id, apple_subject, ciphertext, authorized_at)
  values (p_user_id, p_subject, p_ciphertext, p_authorized_at)
  on conflict (user_id, apple_subject) do update
    set ciphertext = excluded.ciphertext, authorized_at = excluded.authorized_at
    where (old.authorized_at is null or old.authorized_at <= excluded.authorized_at)
      and (old.revoked_at is null or old.revoked_at < excluded.authorized_at);
  return found;
end;
$$;

create function public.apple_credentials_for_deletion(p_user_id uuid)
returns table (apple_subject text, ciphertext text)
language sql stable security definer set search_path = '' as $$
  select c.apple_subject, c.ciphertext
  from private.apple_account_credentials c
  join public.users u on u.id = c.user_id
  where c.user_id = p_user_id and c.ciphertext is not null
    and u.deletion_started_at is not null
    and u.deletion_requested_at <= now() - interval '30 days'
    and not exists (
      select 1 from auth.identities i
      where i.provider = 'apple' and i.provider_id = c.apple_subject and i.user_id <> p_user_id
    )
$$;

-- 앱 삭제 요청은 별개다. Apple의 철회는 기존 세션을 끝내고 카카오 신원과 기록은 보존한다.
create function public.apply_apple_account_event(
  p_subject text, p_event_type text, p_occurred_at timestamptz
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid;
begin
  if p_event_type not in ('consent-revoked', 'account-deleted') then
    return;
  end if;

  select u.id into owner_id
  from public.users u
  join auth.identities i on i.user_id = u.id
  where i.provider = 'apple' and i.provider_id = p_subject
    and i.created_at <= p_occurred_at
  for update of u;
  if not found then
    return;
  end if;

  insert into private.apple_account_credentials as old (user_id, apple_subject, revoked_at)
  values (owner_id, p_subject, p_occurred_at)
  on conflict (user_id, apple_subject) do update
    set revoked_at = excluded.revoked_at,
        ciphertext = case when old.authorized_at > excluded.revoked_at then old.ciphertext end
    where old.revoked_at is null or old.revoked_at < excluded.revoked_at;

  if found then
    delete from auth.sessions s
    where s.user_id = owner_id and s.created_at <= p_occurred_at;
  end if;
end;
$$;

revoke execute on function public.store_apple_credential(uuid, text, text, timestamptz)
  from public, anon, authenticated;
revoke execute on function public.apple_credentials_for_deletion(uuid)
  from public, anon, authenticated;
revoke execute on function public.apply_apple_account_event(text, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.store_apple_credential(uuid, text, text, timestamptz) to service_role;
grant execute on function public.apple_credentials_for_deletion(uuid) to service_role;
grant execute on function public.apply_apple_account_event(text, text, timestamptz) to service_role;
