create table public.hosts (user_id uuid primary key references auth.users(id));
create table public.codes (
  code text primary key default 'LLH-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),
  amount int not null default 5000,
  status text not null default 'unused' check (status in ('unused','claimed','paid')),
  bank text, account text, account_name text,
  created_at timestamptz not null default now(), claimed_at timestamptz
);
alter table public.hosts enable row level security;
alter table public.codes enable row level security;

create function public.is_host() returns boolean language sql security definer set search_path='' as
$$ select exists(select 1 from public.hosts where user_id = auth.uid()) $$;

create policy host_read on public.codes for select to authenticated using (public.is_host());
create policy host_add on public.codes for insert to authenticated with check (public.is_host());
create policy host_edit on public.codes for update to authenticated using (public.is_host()) with check (public.is_host());
grant select, insert, update on public.codes to authenticated;

-- Recipients can only use these two functions, never read the table.
create function public.check_code(p_code text) returns int language sql security definer set search_path='' as
$$ select amount from public.codes where code = upper(trim(p_code)) and status='unused' $$;

create function public.claim_gift(p_code text, p_bank text, p_account text, p_name text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  if p_code is null or p_bank is null or p_account is null or p_name is null then
    return false;
  end if;
  if p_account !~ '^[0-9]{10}$' or length(trim(p_bank)) not between 2 and 60
     or length(trim(p_name)) not between 2 and 80 then return false; end if;
  update public.codes set status='claimed', bank=trim(p_bank), account=p_account,
    account_name=trim(p_name), claimed_at=now()
  where code = upper(trim(p_code)) and status='unused';
  return found;
end $$;
grant execute on function public.check_code(text), public.claim_gift(text,text,text,text) to anon;
