-- Flixora Phase B: Admin Backend, RPCs & SSRF Security Verification
-- Wrapped in BEGIN; ... ROLLBACK; so no test fixtures persist.

begin;

-- ============================================================================
-- 1. VERIFY NEW OBJECTS, RLS & SECURITY DEFINER HARDENING
-- ============================================================================
do $$
declare
  v_fn record;
begin
  assert exists (
    select 1 from information_schema.tables
    where table_schema = 'public' and table_name = 'app_settings'
  ), 'app_settings table must exist';

  assert exists (
    select 1 from pg_tables
    where schemaname = 'public' and tablename = 'app_settings' and rowsecurity = true
  ), 'app_settings must have RLS enabled';

  -- Verify all Phase B SECURITY DEFINER functions have fixed search_path and
  -- no PUBLIC execute grant.
  for v_fn in
    select p.proname, p.prosecdef, p.proconfig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'get_my_role',
        'admin_get_dashboard_stats',
        'admin_list_users',
        'admin_set_user_role'
      )
  loop
    assert v_fn.prosecdef = true, v_fn.proname || ' must be SECURITY DEFINER';
    assert v_fn.proconfig is not null
      and exists (
        select 1 from unnest(v_fn.proconfig) cfg where cfg like 'search_path=%'
      ), v_fn.proname || ' must set a fixed search_path';
  end loop;

  assert not has_function_privilege('public', 'public.admin_set_user_role(uuid, text)', 'EXECUTE'),
    'PUBLIC must not execute admin_set_user_role';
  assert not has_function_privilege('anon', 'public.admin_set_user_role(uuid, text)', 'EXECUTE'),
    'anon must not execute admin_set_user_role';
end $$;

-- ============================================================================
-- 2. SEED FIXTURE USERS (User A = standard user, Admin = admin)
-- ============================================================================
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('11111111-1111-1111-1111-111111111111', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'usera@example.test', 'x', now(), '{}'::jsonb, '{"display_name":"User A"}'::jsonb, now(), now()),
  ('33333333-3333-3333-3333-333333333333', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'admin@example.test', 'x', now(), '{}'::jsonb, '{"display_name":"Admin"}'::jsonb, now(), now())
on conflict (id) do nothing;

insert into public.profiles (id, display_name)
values
  ('11111111-1111-1111-1111-111111111111', 'User A'),
  ('33333333-3333-3333-3333-333333333333', 'Admin')
on conflict (id) do nothing;

insert into public.user_roles (user_id, role)
values
  ('11111111-1111-1111-1111-111111111111', 'user'),
  ('33333333-3333-3333-3333-333333333333', 'admin')
on conflict (user_id) do update set role = excluded.role;

-- ============================================================================
-- 3. ANONYMOUS ACCESS RESTRICTIONS
-- ============================================================================
set local role anon;
set local request.jwt.claims = '{}';

do $$
begin
  begin
    perform public.get_my_role();
    raise exception 'anon must not execute get_my_role()';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.admin_get_dashboard_stats();
    raise exception 'anon must not execute admin_get_dashboard_stats()';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.admin_list_users(10, 0, null);
    raise exception 'anon must not execute admin_list_users()';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.provider_secrets;
    raise exception 'anon must not query provider_secrets';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ============================================================================
-- 4. STANDARD USER RESTRICTIONS
-- ============================================================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"11111111-1111-1111-1111-111111111111","role":"authenticated"}';

do $$
declare
  v_role text;
begin
  v_role := public.get_my_role();
  assert v_role = 'user', 'User A get_my_role() must return user';

  begin
    perform public.admin_get_dashboard_stats();
    raise exception 'standard user must not execute admin_get_dashboard_stats()';
  exception when insufficient_privilege then null;
  end;

  begin
    perform * from public.admin_list_users(10, 0, null);
    raise exception 'standard user must not execute admin_list_users()';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.admin_set_user_role('11111111-1111-1111-1111-111111111111', 'admin');
    raise exception 'standard user must not promote themselves via admin_set_user_role()';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.app_settings (key, value, is_public)
    values ('private_cfg', '{"secret":1}'::jsonb, false);
    raise exception 'standard user must not insert app_settings';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.provider_configs (id, name, enabled)
    values ('bad_prov', 'Bad', true);
    raise exception 'standard user must not insert provider_configs';
  exception when insufficient_privilege then null;
  end;
end $$;

-- ============================================================================
-- 5. ADMIN ACCESS, AUDIT LOGS, LAST-ADMIN PROTECTION & SSRF URL VALIDATION
-- ============================================================================
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","role":"authenticated"}';

do $$
declare
  v_role text;
  v_stats jsonb;
  v_users_count integer;
  v_audit_count integer;
begin
  v_role := public.get_my_role();
  assert v_role = 'admin', 'Admin get_my_role() must return admin';

  v_stats := public.admin_get_dashboard_stats();
  assert (v_stats->>'admin_count')::int >= 1, 'admin_count must be >= 1';

  select count(*) into v_users_count from public.admin_list_users(50, 0, 'usera@example.test');
  assert v_users_count = 1, 'admin_list_users search must find User A';

  -- Self-demotion must fail
  begin
    perform public.admin_set_user_role('33333333-3333-3333-3333-333333333333', 'user');
    raise exception 'Admin self-demotion must be rejected';
  exception when insufficient_privilege then null;
  end;

  -- Promote User A to admin, then demote User A back to user, and verify audit_logs
  perform public.admin_set_user_role('11111111-1111-1111-1111-111111111111', 'admin');
  perform public.admin_set_user_role('11111111-1111-1111-1111-111111111111', 'user');

  select count(*)
    into v_audit_count
    from public.audit_logs
   where target_table = 'user_roles'
     and target_id = '11111111-1111-1111-1111-111111111111'
     and actor_id = '33333333-3333-3333-3333-333333333333';
  assert v_audit_count >= 2, 'admin_set_user_role must generate audit_logs entries';

  -- Valid template URLs & hostnames
  assert public.is_safe_https_endpoint_url('https://vidsrc.mov/embed/movie/{tmdb_id}') = true,
    'Valid HTTPS template URL must pass';
  assert public.is_safe_https_endpoint_url('https://example.com:8443/embed/tv/{tmdb_id}/{season}/{episode}') = true,
    'Valid HTTPS URL with explicit port must pass';
  assert public.is_safe_https_endpoint_url('https://a.co/embed') = true,
    'Valid short label hostname must pass';
  assert public.is_safe_https_endpoint_url('https://sub-1.vidsrc.mov/embed') = true,
    'Valid hyphenated subdomain must pass';

  -- Malformed / SSRF URLs must be rejected
  assert public.is_safe_https_endpoint_url('https://{tmdb_id}.com/embed') = false,
    'Placeholder in authority must be rejected';
  assert public.is_safe_https_endpoint_url('https://example.com\evil/embed') = false,
    'Backslash in URL must be rejected';
  assert public.is_safe_https_endpoint_url('https://example.com./embed') = false,
    'Trailing dot in hostname must be rejected';
  assert public.is_safe_https_endpoint_url('https://%6cocalhost/embed') = false,
    'Percent-encoded hostname must be rejected';
  assert public.is_safe_https_endpoint_url('https://example.com:99999/embed') = false,
    'Out-of-range port must be rejected';
  assert public.is_safe_https_endpoint_url('https://-bad.com/embed') = false,
    'Leading hyphen label must be rejected';
  assert public.is_safe_https_endpoint_url('https://bad_host.com/embed') = false,
    'Underscore in hostname must be rejected';
  assert public.is_safe_https_endpoint_url('https://singlelabel/embed') = false,
    'Single-label hostname must be rejected';
  assert public.is_safe_https_endpoint_url('https://[::1]/embed') = false,
    'IPv6 loopback must be rejected';
  assert public.is_safe_https_endpoint_url('https://[fe80::1]/embed') = false,
    'IPv6 link-local must be rejected';
  assert public.is_safe_https_endpoint_url('https://[::ffff:127.0.0.1]/embed') = false,
    'IPv4-mapped IPv6 loopback must be rejected';
  assert public.is_safe_https_endpoint_url('https://[::127.0.0.1]/embed') = false,
    'IPv4-compatible IPv6 loopback must be rejected';
  assert public.is_safe_https_endpoint_url('https://[2001:db8:::1]/embed') = false,
    'Malformed IPv6 must be rejected';
  assert public.is_safe_https_endpoint_url('https://[::1/embed') = false,
    'Unclosed IPv6 bracket must be rejected';
  assert public.is_safe_https_endpoint_url('https://2001:db8::1/embed') = false,
    'Unbracketed IPv6 must be rejected';
  assert public.is_safe_https_endpoint_url('https://100.64.0.1/embed') = false,
    'CGNAT IPv4 must be rejected';
  assert public.is_safe_https_endpoint_url('https://999.1.1.1/embed') = false,
    'Invalid IPv4 literal must be rejected';
  assert public.is_safe_https_endpoint_url('https://0177.0.0.1/embed') = false,
    'Octal IPv4 literal must be rejected';
  assert public.is_safe_https_endpoint_url('https://0x7f.0.0.1/embed') = false,
    'Hex IPv4 literal must be rejected';
  assert public.is_safe_https_endpoint_url('https://0x7f000001/embed') = false,
    'Single hex IPv4 literal must be rejected';
  assert public.is_safe_https_endpoint_url('https://127.1/embed') = false,
    'Short-form IPv4 literal must be rejected';
  assert public.is_safe_https_endpoint_url('https://2130706433/embed') = false,
    'Integer IPv4 literal must be rejected';
  assert public.is_safe_https_endpoint_url('https://user:pass@example.com/embed') = false,
    'Embedded userinfo must be rejected';
  assert public.is_safe_https_endpoint_url('https://example.com:443:443/embed') = false,
    'Double port must be rejected';

  -- Constraint enforcement on authorized_playback_endpoints
  insert into public.provider_configs (id, name, enabled, priority)
  values ('ssrf_test_prov', 'SSRF Test', true, 10);

  begin
    insert into public.authorized_playback_endpoints (
      id, provider_id, content_type, api_base_url, embed_url_template, license_policy, enabled
    ) values (
      'ep_http', 'ssrf_test_prov', 'movie', 'http://example.com', 'https://example.com/embed/{tmdb_id}', 'explicit', true
    );
    raise exception 'http:// URL must be rejected';
  exception when check_violation then null;
  end;

  begin
    insert into public.authorized_playback_endpoints (
      id, provider_id, content_type, api_base_url, embed_url_template, license_policy, enabled
    ) values (
      'ep_ssrf', 'ssrf_test_prov', 'movie', 'https://169.254.169.254', 'https://example.com/embed/{tmdb_id}', 'explicit', true
    );
    raise exception 'metadata IP 169.254.169.254 must be rejected';
  exception when check_violation then null;
  end;

  begin
    insert into public.authorized_playback_endpoints (
      id, provider_id, content_type, api_base_url, embed_url_template, license_policy, enabled
    ) values (
      'ep_local', 'ssrf_test_prov', 'movie', 'https://localhost/api', 'https://example.com/embed/{tmdb_id}', 'explicit', true
    );
    raise exception 'localhost URL must be rejected';
  exception when check_violation then null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Atomic Admin Edge Function RPCs, Rollback on Audit Failure & Grants
-- ---------------------------------------------------------------------------
reset role;

-- 6a. Unauthorized roles (anon & authenticated) must NOT execute atomic RPCs.
do $$
begin
  assert not has_function_privilege(
    'anon',
    'public.admin_manage_provider_secret(uuid, text, text, jsonb)',
    'EXECUTE'
  ), 'anon must not have EXECUTE on admin_manage_provider_secret';

  assert not has_function_privilege(
    'authenticated',
    'public.admin_manage_provider_secret(uuid, text, text, jsonb)',
    'EXECUTE'
  ), 'authenticated must not have EXECUTE on admin_manage_provider_secret';

  assert not has_function_privilege(
    'anon',
    'public.admin_record_provider_health(uuid, text, text, integer, text, timestamptz)',
    'EXECUTE'
  ), 'anon must not have EXECUTE on admin_record_provider_health';

  assert not has_function_privilege(
    'authenticated',
    'public.admin_record_provider_health(uuid, text, text, integer, text, timestamptz)',
    'EXECUTE'
  ), 'authenticated must not have EXECUTE on admin_record_provider_health';

  assert has_function_privilege(
    'service_role',
    'public.admin_manage_provider_secret(uuid, text, text, jsonb)',
    'EXECUTE'
  ), 'service_role must have EXECUTE on admin_manage_provider_secret';

  assert has_function_privilege(
    'service_role',
    'public.admin_record_provider_health(uuid, text, text, integer, text, timestamptz)',
    'EXECUTE'
  ), 'service_role must have EXECUTE on admin_record_provider_health';
end $$;

-- 6b. Successful atomic secret upsert/delete & health check + non-admin actor rejection
insert into public.provider_configs (id, name, enabled, priority)
values ('test_atomic_prov', 'Atomic Test', true, 20)
on conflict (id) do nothing;

set local role service_role;
do $$
declare
  v_res jsonb;
  v_secret_count bigint;
  v_audit_meta jsonb;
  v_health text;
begin

  -- Non-admin actor must be rejected even under service_role.
  begin
    perform public.admin_manage_provider_secret(
      '11111111-1111-1111-1111-111111111111',
      'test_atomic_prov',
      'upsert',
      '{"api_key":"secret-123"}'::jsonb
    );
    raise exception 'Non-admin actor must be rejected by admin_manage_provider_secret';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.admin_record_provider_health(
      '11111111-1111-1111-1111-111111111111',
      'test_atomic_prov',
      'healthy',
      200,
      null,
      now()
    );
    raise exception 'Non-admin actor must be rejected by admin_record_provider_health';
  exception when insufficient_privilege then null;
  end;

  -- Successful secret upsert + audit log (keys only, no secret value).
  v_res := public.admin_manage_provider_secret(
    '33333333-3333-3333-3333-333333333333',
    'test_atomic_prov',
    'upsert',
    '{"api_key":"super-secret-value","token":"tok-999"}'::jsonb
  );
  assert (v_res->>'ok')::boolean = true, 'Secret upsert must return ok=true';
  assert not (v_res::text like '%super-secret-value%'), 'Secret value must never be returned';

  -- Successful secret delete + audit log.
  v_res := public.admin_manage_provider_secret(
    '33333333-3333-3333-3333-333333333333',
    'test_atomic_prov',
    'delete',
    null
  );
  assert (v_res->>'ok')::boolean = true, 'Secret delete must return ok=true';

  -- Successful health check update + TEST_PROVIDER audit log.
  v_res := public.admin_record_provider_health(
    '33333333-3333-3333-3333-333333333333',
    'test_atomic_prov',
    'healthy',
    200,
    null,
    now()
  );
end $$;

reset role;
do $$
declare
  v_secret_count bigint;
  v_audit_meta jsonb;
  v_health text;
begin
  select metadata into v_audit_meta
    from public.audit_logs
   where target_table = 'provider_secrets'
     and target_id = 'test_atomic_prov'
     and action = 'UPSERT_SECRET'
   order by created_at desc
   limit 1;
  assert v_audit_meta->'keys' = '["api_key","token"]'::jsonb,
    'UPSERT_SECRET audit must record key names only';
  assert not (v_audit_meta::text like '%super-secret-value%'),
    'UPSERT_SECRET audit must never store secret values';

  select count(*) into v_secret_count
    from public.provider_secrets
   where provider_id = 'test_atomic_prov';
  assert v_secret_count = 0, 'Secret row must be deleted';

  select last_health_status into v_health
    from public.provider_configs
   where id = 'test_atomic_prov';
  assert v_health = 'healthy', 'provider_configs health status must be updated';
  assert exists (
    select 1 from public.audit_logs
     where target_table = 'provider_configs'
       and target_id = 'test_atomic_prov'
       and action = 'TEST_PROVIDER'
       and metadata->>'health_status' = 'healthy'
  ), 'TEST_PROVIDER audit log must be recorded';
end $$;

-- 6c. Prove audit failure rolls back provider_secrets and provider_configs changes
create or replace function pg_temp.fail_audit_for_rollback_test()
returns trigger
language plpgsql
as $$
begin
  if new.target_id = 'test_atomic_prov' then
    raise exception 'simulated audit_logs insert failure';
  end if;
  return new;
end;
$$;

create trigger trg_test_fail_audit
  before insert on public.audit_logs
  for each row execute function pg_temp.fail_audit_for_rollback_test();

set local role service_role;
do $$
begin
  -- Upsert must roll back if audit_logs insert fails.
  begin
    perform public.admin_manage_provider_secret(
      '33333333-3333-3333-3333-333333333333',
      'test_atomic_prov',
      'upsert',
      '{"api_key":"should-roll-back"}'::jsonb
    );
    raise exception 'Expected audit failure to abort admin_manage_provider_secret';
  exception when raise_exception then null;
  end;

  -- Health update must roll back if audit_logs insert fails.
  begin
    perform public.admin_record_provider_health(
      '33333333-3333-3333-3333-333333333333',
      'test_atomic_prov',
      'unavailable',
      503,
      'HTTP 503',
      now()
    );
    raise exception 'Expected audit failure to abort admin_record_provider_health';
  exception when raise_exception then null;
  end;
end $$;

reset role;
do $$
declare
  v_secret_count bigint;
  v_health text;
begin
  select count(*) into v_secret_count
    from public.provider_secrets
   where provider_id = 'test_atomic_prov';
  assert v_secret_count = 0,
    'provider_secrets upsert must roll back when audit_logs insert fails';

  select last_health_status into v_health
    from public.provider_configs
   where id = 'test_atomic_prov';
  assert v_health = 'healthy',
    'provider_configs health update must roll back when audit_logs insert fails';
end $$;

drop trigger if exists trg_test_fail_audit on public.audit_logs;

rollback;
