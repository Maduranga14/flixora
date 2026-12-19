-- Flixora Phase 1: RLS, Privileges, Audit & Conflict-Resolution Verification
--
-- Environment requirements:
--   1. Execute in a privileged PostgreSQL session (e.g., Supabase SQL Editor as
--      `postgres` / `supabase_admin`) so `SET LOCAL ROLE` and `auth.users`
--      fixture inserts are permitted.
--   2. Requires `202612190001_flixora_core_schema.sql` to have been applied.
--   3. Wrapped in `BEGIN; ... ROLLBACK;` so all test fixtures are rolled back.

begin;

-- ============================================================================
-- 1. CONFIRM ALL 11 PUBLIC TABLES EXIST AND HAVE RLS ENABLED
-- ============================================================================
do $$
declare
  v_table_count integer;
  v_rls_disabled integer;
begin
  select
    count(*),
    count(*) filter (where not c.relrowsecurity)
  into v_table_count, v_rls_disabled
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public'
    and c.relkind = 'r'
    and c.relname in (
      'profiles', 'user_roles', 'watchlist', 'favourites',
      'watch_progress', 'watch_history', 'user_preferences',
      'provider_configs', 'provider_secrets',
      'authorized_playback_endpoints', 'audit_logs'
    );

  if v_table_count <> 11 then
    raise exception 'Expected 11 public Flixora tables, found %', v_table_count;
  end if;

  if v_rls_disabled > 0 then
    raise exception 'RLS is not enabled on % required table(s)', v_rls_disabled;
  end if;
end $$;

-- ============================================================================
-- 2. SEED FIXTURE USERS & SECRETS (PRIVILEGED CONTEXT)
-- ============================================================================
insert into auth.users (
  id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data,
  created_at, updated_at
)
values
  (
    '11111111-1111-1111-1111-111111111111',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'usera@flixora.test',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"User A"}',
    now(),
    now()
  ),
  (
    '22222222-2222-2222-2222-222222222222',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'userb@flixora.test',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"User B"}',
    now(),
    now()
  ),
  (
    '33333333-3333-3333-3333-333333333333',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'admin@flixora.test',
    '{"provider":"email","providers":["email"]}',
    '{"display_name":"Admin"}',
    now(),
    now()
  )
on conflict (id) do nothing;

update public.user_roles
set role = 'admin', granted_by = '33333333-3333-3333-3333-333333333333'
where user_id = '33333333-3333-3333-3333-333333333333';

insert into public.provider_configs (id, name, enabled)
values ('demo_prov', 'Demo Provider', true)
on conflict (id) do nothing;

insert into public.provider_secrets (provider_id, encrypted_credentials)
values ('demo_prov', '{"api_secret":"super_secret_value"}')
on conflict (provider_id) do nothing;

-- ============================================================================
-- 3. GUEST (ANON) ACCESS RESTRICTIONS
-- ============================================================================
set local role anon;
do $$
begin
  begin
    perform * from public.watchlist;
    raise exception 'anon must not SELECT watchlist';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.favourites;
    raise exception 'anon must not SELECT favourites';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.watch_progress;
    raise exception 'anon must not SELECT watch_progress';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.watch_history;
    raise exception 'anon must not SELECT watch_history';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.user_preferences;
    raise exception 'anon must not SELECT user_preferences';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.provider_secrets;
    raise exception 'anon must not SELECT provider_secrets';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- ============================================================================
-- 4. USER A: OWN WRITES, PRIVILEGE ESCALATION BLOCKED, PROGRESS RPC TESTS
-- ============================================================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}';

insert into public.watchlist (id, user_id, provider, media_type, external_id, title)
values ('uA:tmdb:movie:550', '11111111-1111-1111-1111-111111111111', 'tmdb', 'movie', '550', 'Fight Club');

insert into public.favourites (id, user_id, provider, media_type, external_id, title)
values ('uA:tmdb:movie:550', '11111111-1111-1111-1111-111111111111', 'tmdb', 'movie', '550', 'Fight Club');

insert into public.watch_history (id, user_id, provider, media_type, external_id, title, duration_watched_seconds)
values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'tmdb', 'movie', '550', 'Fight Club', 180);

insert into public.user_preferences (user_id, preferences_json)
values ('11111111-1111-1111-1111-111111111111', '{"theme":"dark"}');

do $$
declare
  v_row public.watch_progress;
  v_t0 timestamptz := '2026-12-19T10:00:00Z';
begin
  -- Cannot self-promote to admin
  begin
    update public.user_roles set role = 'admin'
    where user_id = '11111111-1111-1111-1111-111111111111';
    raise exception 'User A must not update user_roles';
  exception when insufficient_privilege then null;
  end;

  -- Cannot modify provider_configs
  begin
    insert into public.provider_configs (id, name) values ('evil', 'Evil');
    raise exception 'User A must not insert provider_configs';
  exception when insufficient_privilege then null;
  end;

  -- Cannot read provider_secrets
  begin
    perform * from public.provider_secrets;
    raise exception 'User A must not read provider_secrets';
  exception when insufficient_privilege then null;
  end;

  -- upsert_watch_progress: initial -> 5s tie higher pos -> completed -> stale incomplete rejected -> epoch 1 restart
  v_row := public.upsert_watch_progress('uA:tmdb:movie:550', 'tmdb', 'movie', '550', null, null, 120, 3600, false, 0, v_t0);
  assert v_row.position_seconds = 120, 'initial position must be 120';

  v_row := public.upsert_watch_progress('uA:tmdb:movie:550', 'tmdb', 'movie', '550', null, null, 180, 3600, false, 0, v_t0 - interval '2 seconds');
  assert v_row.position_seconds = 180, '5s tie higher position must win';

  v_row := public.upsert_watch_progress('uA:tmdb:movie:550', 'tmdb', 'movie', '550', null, null, 3600, 3600, true, 0, v_t0 + interval '30 seconds');
  assert v_row.completed = true, 'completed must be true';

  v_row := public.upsert_watch_progress('uA:tmdb:movie:550', 'tmdb', 'movie', '550', null, null, 200, 3600, false, 0, v_t0 + interval '60 seconds');
  assert v_row.completed = true and v_row.position_seconds = 3600, 'completed must not revert in same epoch';

  v_row := public.upsert_watch_progress('uA:tmdb:movie:550', 'tmdb', 'movie', '550', null, null, 0, 3600, false, 1, v_t0 + interval '90 seconds');
  assert v_row.progress_epoch = 1 and v_row.completed = false and v_row.position_seconds = 0, 'epoch 1 restart must succeed';
end $$;

-- ============================================================================
-- 5. USER B ISOLATION (READ, UPDATE, DELETE, SPOOFED INSERT BLOCKED)
-- ============================================================================
set local request.jwt.claims = '{"sub":"22222222-2222-2222-2222-222222222222","role":"authenticated"}';
do $$
declare
  v_count integer;
begin
  -- Zero visibility across all user-scoped tables

  select count(*) into v_count
from public.profiles
where id = '11111111-1111-1111-1111-111111111111';

assert v_count = 0, 'User B must not see User A profile';

select count(*) into v_count
from public.user_roles
where user_id = '11111111-1111-1111-1111-111111111111';

assert v_count = 0, 'User B must not see User A role';

  select count(*) into v_count from public.watchlist where user_id = '11111111-1111-1111-1111-111111111111';
  assert v_count = 0, 'User B must see 0 User A watchlist rows';

  select count(*) into v_count from public.favourites where user_id = '11111111-1111-1111-1111-111111111111';
  assert v_count = 0, 'User B must see 0 User A favourites rows';

  select count(*) into v_count from public.watch_progress where user_id = '11111111-1111-1111-1111-111111111111';
  assert v_count = 0, 'User B must see 0 User A watch_progress rows';

  select count(*) into v_count from public.watch_history where user_id = '11111111-1111-1111-1111-111111111111';
  assert v_count = 0, 'User B must see 0 User A watch_history rows';

  select count(*) into v_count from public.user_preferences where user_id = '11111111-1111-1111-1111-111111111111';
  assert v_count = 0, 'User B must see 0 User A user_preferences rows';

  -- UPDATE against User A's watchlist affects zero rows
  update public.watchlist set title = 'Hacked' where id = 'uA:tmdb:movie:550';
  get diagnostics v_count = row_count;
  assert v_count = 0, 'User B UPDATE on User A watchlist must affect 0 rows';

  -- DELETE against User A's watch_progress affects zero rows
  delete from public.watch_progress where id = 'uA:tmdb:movie:550';
  get diagnostics v_count = row_count;
  assert v_count = 0, 'User B DELETE on User A watch_progress must affect 0 rows';

  -- Spoofed INSERT using User A's user_id must fail RLS
  begin
    insert into public.watchlist (id, user_id, provider, media_type, external_id, title)
    values ('spoof:tmdb:movie:1', '11111111-1111-1111-1111-111111111111', 'tmdb', 'movie', '1', 'Spoof');
    raise exception 'User B must not insert with User A user_id in watchlist';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.favourites (id, user_id, provider, media_type, external_id, title)
    values ('spoof:tmdb:movie:1', '11111111-1111-1111-1111-111111111111', 'tmdb', 'movie', '1', 'Spoof');
    raise exception 'User B must not insert with User A user_id in favourites';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.watch_history (id, user_id, provider, media_type, external_id, title)
    values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '11111111-1111-1111-1111-111111111111', 'tmdb', 'movie', '1', 'Spoof');
    raise exception 'User B must not insert with User A user_id in watch_history';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.user_preferences (user_id, preferences_json)
    values ('11111111-1111-1111-1111-111111111111', '{"hacked":true}');
    raise exception 'User B must not insert with User A user_id in user_preferences';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ============================================================================
-- 6. ADMIN PROVIDER/ENDPOINT MANAGEMENT & AUDIT LOGS (INSERT, UPDATE, DELETE)
-- ============================================================================
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","role":"authenticated"}';

insert into public.provider_configs (id, name, enabled)
values ('admin_prov', 'Admin Provider', true);

update public.provider_configs set enabled = false where id = 'admin_prov';

insert into public.authorized_playback_endpoints (
  id, provider_id, content_type, api_base_url, embed_url_template, license_policy, enabled
)
values (
  'admin_ep', 'admin_prov', 'movie', 'https://example.com', 'https://example.com/embed/movie/{tmdb_id}', 'explicit', true
);

update public.authorized_playback_endpoints set enabled = false where id = 'admin_ep';
delete from public.authorized_playback_endpoints where id = 'admin_ep';
delete from public.provider_configs where id = 'admin_prov';

do $$
declare
  v_cnt integer;
begin
  -- provider_configs INSERT, UPDATE, DELETE
  for v_cnt in
    select count(*)
    from unnest(array['INSERT', 'UPDATE', 'DELETE']) as op(action)
    where not exists (
      select 1 from public.audit_logs a
      where a.action = op.action
        and a.target_table = 'provider_configs'
        and a.target_id = 'admin_prov'
        and a.actor_id = '33333333-3333-3333-3333-333333333333'
    )
  loop
    assert v_cnt = 0, 'audit_logs must record INSERT, UPDATE, DELETE for provider_configs';
  end loop;

  -- authorized_playback_endpoints INSERT, UPDATE, DELETE
  for v_cnt in
    select count(*)
    from unnest(array['INSERT', 'UPDATE', 'DELETE']) as op(action)
    where not exists (
      select 1 from public.audit_logs a
      where a.action = op.action
        and a.target_table = 'authorized_playback_endpoints'
        and a.target_id = 'admin_ep'
        and a.actor_id = '33333333-3333-3333-3333-333333333333'
    )
  loop
    assert v_cnt = 0, 'audit_logs must record INSERT, UPDATE, DELETE for authorized_playback_endpoints';
  end loop;

  -- Even admin client session must not read provider_secrets
  begin
    perform * from public.provider_secrets;
    raise exception 'Even admin client session must not read provider_secrets';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ============================================================================
-- 7. USER_ROLES AUDIT TRIGGER VERIFICATION (PRIVILEGED CONTEXT)
-- ============================================================================
reset role;
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","role":"service_role"}';

update public.user_roles
set role = 'admin', granted_by = '33333333-3333-3333-3333-333333333333'
where user_id = '22222222-2222-2222-2222-222222222222';

delete from public.user_roles
where user_id = '22222222-2222-2222-2222-222222222222';

insert into public.user_roles (user_id, role, granted_by)
values ('22222222-2222-2222-2222-222222222222', 'user', '33333333-3333-3333-3333-333333333333');

do $$
declare
  v_missing integer;
begin
  select count(*) into v_missing
  from unnest(array['INSERT', 'UPDATE', 'DELETE']) as op(action)
  where not exists (
    select 1 from public.audit_logs a
    where a.action = op.action
      and a.target_table = 'user_roles'
      and a.target_id = '22222222-2222-2222-2222-222222222222'
      and a.actor_id = '33333333-3333-3333-3333-333333333333'
  );
  assert v_missing = 0, 'audit_logs must record INSERT, UPDATE, DELETE for user_roles with actor_id';
end $$;

rollback;
