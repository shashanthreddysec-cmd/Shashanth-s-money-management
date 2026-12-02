begin;
create table if not exists public.money_pair_sync (
  key_hash bytea primary key,
  revision integer not null default 1,
  payload jsonb not null
);
alter table public.money_pair_sync enable row level security;
revoke all on public.money_pair_sync from public, anon, authenticated;

create or replace function public.money_pair_exchange(pair_key text, expected integer default null, snapshot jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  fingerprint bytea;
  saved public.money_pair_sync%rowtype;
begin
  if pair_key is null or pair_key !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid pairing key';
  end if;
  fingerprint := pg_catalog.sha256(pg_catalog.convert_to(pair_key, 'UTF8'));
  if snapshot is not null then
    if pg_catalog.jsonb_typeof(snapshot) <> 'object' or pg_catalog.octet_length(snapshot::text) > 5000000 then
      raise exception 'Invalid or oversized backup';
    end if;
    if expected = 0 then
      insert into public.money_pair_sync(key_hash,payload) values(fingerprint,snapshot)
        on conflict do nothing returning * into saved;
    elsif expected > 0 then
      update public.money_pair_sync set payload = snapshot, revision = revision + 1
        where key_hash = fingerprint and revision = expected returning * into saved;
    end if;
    if not found or saved.revision is null then
      return jsonb_build_object('conflict',true);
    end if;
    return jsonb_build_object('revision',saved.revision);
  end if;
  select * into saved from public.money_pair_sync where key_hash = fingerprint;
  if not found then return null; end if;
  return jsonb_build_object('revision',saved.revision,'payload',saved.payload);
end;
$$;
revoke all on function public.money_pair_exchange(text,integer,jsonb) from public;
grant execute on function public.money_pair_exchange(text,integer,jsonb) to anon, authenticated;

-- Preserve legacy records for administrator recovery without anonymous access.
do $$
begin
  if to_regclass('public.money_data') is not null then
    revoke all on public.money_data from public, anon, authenticated;
    drop policy if exists "Public sync read" on public.money_data;
    drop policy if exists "Public sync insert" on public.money_data;
    drop policy if exists "Public sync update" on public.money_data;
  end if;
end $$;
commit;
