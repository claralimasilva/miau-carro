-- Review and test in an authorized environment before enabling MIAU_CARRO_CLOUD.
-- Isolated tables; no changes to existing Miau tables, Auth, storage, billing.
begin;
create table public.miau_carro_backups (
  id uuid primary key,
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at timestamptz not null default clock_timestamp(),
  ciphertext text not null check (length(ciphertext) between 64 and 8388700)
);
create index miau_carro_backups_owner on public.miau_carro_backups(owner_id,created_at desc);
alter table public.miau_carro_backups enable row level security;
revoke all on public.miau_carro_backups from public, anon, authenticated;
grant select, delete on public.miau_carro_backups to authenticated;
grant insert(id,ciphertext) on public.miau_carro_backups to authenticated;
create policy carro_backup_read on public.miau_carro_backups for select to authenticated using ((select auth.uid())=owner_id);
create policy carro_backup_insert on public.miau_carro_backups for insert to authenticated with check ((select auth.uid())=owner_id);
create policy carro_backup_delete on public.miau_carro_backups for delete to authenticated using ((select auth.uid())=owner_id);

-- Same-user serialized save; retain the three latest snapshots. Security invoker.
create function public.miau_carro_save_backup(p_id uuid,p_ciphertext text)
returns void language plpgsql security invoker set search_path='' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'auth required'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uid::text, 48051));
  insert into public.miau_carro_backups(id,ciphertext) values(p_id,p_ciphertext)
    on conflict(id) do nothing;
  delete from public.miau_carro_backups where owner_id=uid and id in (
    select id from public.miau_carro_backups where owner_id=uid
    order by created_at desc,id desc offset 3
  );
end $$;
revoke all on function public.miau_carro_save_backup(uuid,text) from public,anon,authenticated;
grant execute on function public.miau_carro_save_backup(uuid,text) to authenticated;

create table public.miau_carro_shared (
  id uuid primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  member_id uuid not null references auth.users(id) on delete cascade,
  vehicle_id text not null check(length(vehicle_id) between 1 and 120),
  revision bigint not null default 0 check(revision>=0),
  updated_at timestamptz not null default now(),
  payload jsonb not null check(octet_length(payload::text)<=2097152),
  check(owner_id<>member_id),
  unique(owner_id,vehicle_id),
  check((payload->>'schema'='4' and payload->>'activeId'=vehicle_id and
    jsonb_typeof(payload->'vehicles')='array' and jsonb_array_length(payload->'vehicles')=1 and
    payload->'vehicles'->0->>'id'=vehicle_id and jsonb_typeof(payload->'records')='array' and
    not jsonb_path_exists(payload,'$.records[*] ? (@.kind == "document" || @.vehicleId == null || @.attachments.size() > 0)')) is true)
);
create index miau_carro_shared_member on public.miau_carro_shared(member_id);
alter table public.miau_carro_shared enable row level security;
revoke all on public.miau_carro_shared from public, anon, authenticated;
grant select,delete on public.miau_carro_shared to authenticated;
grant insert(id,owner_id,member_id,vehicle_id,revision,payload) on public.miau_carro_shared to authenticated;
grant update(revision,payload) on public.miau_carro_shared to authenticated;
create policy carro_shared_read on public.miau_carro_shared for select to authenticated using ((select auth.uid()) in (owner_id,member_id));
create policy carro_shared_create on public.miau_carro_shared for insert to authenticated with check ((select auth.uid())=owner_id and revision=0);
create policy carro_shared_write on public.miau_carro_shared for update to authenticated
  using ((select auth.uid()) in (owner_id,member_id)) with check ((select auth.uid()) in (owner_id,member_id));
create policy carro_shared_revoke on public.miau_carro_shared for delete to authenticated using ((select auth.uid())=owner_id);
create function public.miau_carro_shared_revision() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if new.revision<>old.revision+1 then raise exception 'revision conflict' using errcode='40001'; end if;
  new.updated_at=now();
  return new;
end $$;
create trigger carro_shared_revision before update on public.miau_carro_shared
  for each row execute function public.miau_carro_shared_revision();
revoke all on function public.miau_carro_shared_revision() from public,anon,authenticated;

-- Keep retention even for direct REST inserts.
create function public.miau_carro_backup_lock() returns trigger language plpgsql security invoker set search_path='' as $body$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.owner_id::text,48051));
  return new;
end $body$;
create trigger carro_backup_lock before insert on public.miau_carro_backups for each row execute function public.miau_carro_backup_lock();
create function public.miau_carro_backup_trim() returns trigger language plpgsql security invoker set search_path='' as $body$
begin
  delete from public.miau_carro_backups where owner_id=new.owner_id and id in (
    select id from public.miau_carro_backups where owner_id=new.owner_id order by created_at desc,id desc offset 3
  );
  return new;
end $body$;
create trigger carro_backup_trim after insert on public.miau_carro_backups for each row execute function public.miau_carro_backup_trim();
revoke all on function public.miau_carro_backup_lock() from public,anon,authenticated;
revoke all on function public.miau_carro_backup_trim() from public,anon,authenticated;
create function public.miau_carro_share_limit() returns trigger language plpgsql security invoker set search_path='' as $body$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.owner_id::text,48052));
  if (select count(*) from public.miau_carro_shared where owner_id=new.owner_id)>=20 then
    raise exception 'sharing limit';
  end if;
  return new;
end $body$;
create trigger carro_share_limit before insert on public.miau_carro_shared for each row execute function public.miau_carro_share_limit();
revoke all on function public.miau_carro_share_limit() from public,anon,authenticated;

commit;
