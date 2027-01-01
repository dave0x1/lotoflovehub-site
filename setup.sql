-- Safe to run more than once: every statement is idempotent.
create table if not exists public.hosts (user_id uuid primary key references auth.users(id));
create table if not exists public.codes (
  code text primary key default 'LLH-' || upper(substr(replace(gen_random_uuid()::text || gen_random_uuid()::text,'-',''),1,16)),
  amount int not null default 5000,
  status text not null default 'unused' check (status in ('unused','claimed','paid')),
  bank text, account text, account_name text,
  created_at timestamptz not null default now(), claimed_at timestamptz, paid_at timestamptz
);
alter table public.codes add column if not exists paid_at timestamptz;
alter table public.hosts enable row level security;
alter table public.codes enable row level security;

create or replace function public.is_host() returns boolean language sql security definer set search_path='' as
$$ select exists(select 1 from public.hosts where user_id = auth.uid()) $$;

revoke execute on function public.is_host() from public, anon;
grant execute on function public.is_host() to authenticated;

drop policy if exists host_read on public.codes;
create policy host_read on public.codes for select to authenticated using (public.is_host());
drop policy if exists host_add on public.codes;
create policy host_add on public.codes for insert to authenticated with check (public.is_host());
drop policy if exists host_edit on public.codes;
create policy host_edit on public.codes for update to authenticated using (public.is_host()) with check (public.is_host());
drop policy if exists host_delete on public.codes;
create policy host_delete on public.codes for delete to authenticated using (public.is_host());
grant select, insert, update, delete on public.codes to authenticated;

-- Record when a host marked a code paid (and clear it if the status is moved away from paid).
create or replace function public.codes_set_paid_at() returns trigger language plpgsql set search_path='' as $$
begin
  if new.status = 'paid' and old.status is distinct from 'paid' then
    new.paid_at := now();
  elsif new.status <> 'paid' then
    new.paid_at := null;
  end if;
  return new;
end $$;
drop trigger if exists codes_set_paid_at on public.codes;
create trigger codes_set_paid_at before insert or update on public.codes
  for each row execute function public.codes_set_paid_at();

-- Per-client rate limiting for the public functions. No role can read or write
-- this table directly; it is only touched by the security definer helpers below.
create table if not exists public.rpc_throttle (
  bucket text not null,
  client_key text not null,
  window_start timestamptz not null,
  hits int not null,
  primary key (bucket, client_key, window_start)
);
alter table public.rpc_throttle enable row level security;
revoke all on public.rpc_throttle from anon, authenticated;

create or replace function public.client_key() returns text language sql stable security definer set search_path='' as
$$ select md5(coalesce(nullif(btrim(split_part(coalesce(current_setting('request.headers', true), '{}')::jsonb ->> 'x-forwarded-for', ',', 1)), ''), 'unknown')) $$;

create or replace function public.allow_attempt(p_bucket text, p_max int, p_window interval)
returns boolean language plpgsql security definer set search_path='' as $$
declare
  v_start timestamptz := date_bin(p_window, now(), '2000-01-01 00:00:00+00'::timestamptz);
  v_hits int;
begin
  delete from public.rpc_throttle where window_start < v_start - interval '1 day';
  insert into public.rpc_throttle (bucket, client_key, window_start, hits)
  values (p_bucket, public.client_key(), v_start, 1)
  on conflict (bucket, client_key, window_start)
  do update set hits = public.rpc_throttle.hits + 1
  returning hits into v_hits;
  return v_hits <= p_max;
end $$;

revoke execute on function public.client_key() from public, anon, authenticated;
revoke execute on function public.allow_attempt(text, int, interval) from public, anon, authenticated;

-- Recipients can only use these two functions, never read the table.
create or replace function public.check_code(p_code text) returns jsonb language plpgsql security definer set search_path='' as $$
declare v_amount int;
begin
  if not public.allow_attempt('check_code', 30, interval '15 minutes') then
    return jsonb_build_object('ok', false, 'reason', 'throttled');
  end if;
  select amount into v_amount from public.codes
   where code = upper(trim(coalesce(p_code, ''))) and status='unused';
  if found then
    return jsonb_build_object('ok', true, 'amount', v_amount);
  end if;
  return jsonb_build_object('ok', false, 'reason', 'invalid');
end $$;

-- Returns 'ok', 'invalid' (bad details or unknown code), 'used' (code already claimed) or 'throttled'.
drop function if exists public.claim_gift(text, text, text, text);
create function public.claim_gift(p_code text, p_bank text, p_account text, p_name text)
returns text language plpgsql security definer set search_path='' as $$
declare v_code text;
begin
  if not public.allow_attempt('claim_gift', 10, interval '15 minutes') then return 'throttled'; end if;
  if p_code is null or p_bank is null or p_account is null or p_name is null
     or p_account !~ '^[0-9]{10}$' or length(trim(p_bank)) not between 2 and 60
     or length(trim(p_name)) not between 2 and 80 then
    return 'invalid';
  end if;
  v_code := upper(trim(p_code));
  update public.codes set status='claimed', bank=trim(p_bank), account=p_account,
    account_name=trim(p_name), claimed_at=now()
  where code = v_code and status='unused';
  if found then return 'ok'; end if;
  if exists (select 1 from public.codes where code = v_code) then return 'used'; end if;
  return 'invalid';
end $$;
grant execute on function public.check_code(text), public.claim_gift(text,text,text,text) to anon;
