begin;

insert into auth.users(id,aud,role,email,created_at,updated_at) values
('f0000000-0000-4000-8000-000000000001','authenticated','authenticated','carro-rls-owner@example.invalid',now(),now()),
('f0000000-0000-4000-8000-000000000002','authenticated','authenticated','carro-rls-member@example.invalid',now(),now()),
('f0000000-0000-4000-8000-000000000003','authenticated','authenticated','carro-rls-outsider@example.invalid',now(),now());
set local role authenticated;
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"f0000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $body$ begin
  for i in 1..4 loop
    perform public.miau_carro_save_backup(('f1000000-0000-4000-8000-00000000000'||i)::uuid,repeat('A',100));
  end loop;
  if (select count(*) from public.miau_carro_backups)<>3 then raise exception 'retention failed'; end if;
  insert into public.miau_carro_backups(id,ciphertext) values('f1000000-0000-4000-8000-000000000005',repeat('B',100));
  if (select count(*) from public.miau_carro_backups)<>3 then raise exception 'direct retention failed'; end if;
  insert into public.miau_carro_shared(id,owner_id,member_id,vehicle_id,revision,payload) values
  ('f2000000-0000-4000-8000-000000000001','f0000000-0000-4000-8000-000000000001','f0000000-0000-4000-8000-000000000002','v',0,
  '{"schema":4,"activeId":"v","vehicles":[{"id":"v"}],"records":[],"careTasks":[],"careHistory":[],"expenses":[],"welcomed":true}');
  begin
    update public.miau_carro_shared set revision=1,payload=jsonb_set(payload,'{records}','[{"kind":"document","vehicleId":"v","attachments":[]}]');
    raise exception 'private document accepted';
  exception when check_violation then null; end;
  begin
    update public.miau_carro_shared set revision=1,payload=jsonb_set(payload,'{records}','[{"kind":"repair","vehicleId":"v","attachments":[{"id":"x"}]}]');
    raise exception 'attachment accepted';
  exception when check_violation then null; end;
end $body$;
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"f0000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $body$ begin
  if (select count(*) from public.miau_carro_backups)<>0 then raise exception 'backup leaked'; end if;
  if (select count(*) from public.miau_carro_shared)<>1 then raise exception 'member cannot read'; end if;
  update public.miau_carro_shared set revision=1 where revision=0;
  if not found then raise exception 'member cannot update'; end if;
  begin
    update public.miau_carro_shared set revision=3;
    raise exception 'CAS failed';
  exception when serialization_failure then null; end;
  begin
    update public.miau_carro_shared set owner_id='f0000000-0000-4000-8000-000000000002';
    raise exception 'owner mutable';
  exception when insufficient_privilege then null; end;
  delete from public.miau_carro_shared;
  if found then raise exception 'member can revoke'; end if;
end $body$;
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims','{"sub":"f0000000-0000-4000-8000-000000000003","role":"authenticated"}',true);
do $body$ begin
  if (select count(*) from public.miau_carro_shared)<>0 then raise exception 'outsider read'; end if;
  update public.miau_carro_shared set revision=2;
  if found then raise exception 'outsider update'; end if;
end $body$;
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"f0000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $body$ begin
  delete from public.miau_carro_shared;
  if not found then raise exception 'owner revoke failed'; end if;
end $body$;
select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"f0000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $body$ begin
  if (select count(*) from public.miau_carro_shared)<>0 then raise exception 'revocation failed'; end if;
end $body$;
reset role;

rollback;
select 'RLS, retention, CAS and revocation passed' as result;
