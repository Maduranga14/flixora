-- Flixora E3.1: Hardened Verification Script for admin_upsert_provider_bundle
-- Wrapped in BEGIN; ... ROLLBACK; so no temporary test fixtures persist.

begin;

-- ============================================================================
-- 1. FUNCTION EXISTENCE, SECURITY DEFINER, SEARCH_PATH & PRIVILEGES
-- ============================================================================
do $$
declare
  v_prosecdef boolean;
  v_proconfig text[];
begin
  select p.prosecdef, p.proconfig
    into v_prosecdef, v_proconfig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname = 'admin_upsert_provider_bundle';

  assert v_prosecdef = true, 'admin_upsert_provider_bundle must be SECURITY DEFINER';
  assert v_proconfig is not null
    and exists (
      select 1 from unnest(v_proconfig) cfg where cfg like 'search_path=%'
    ), 'admin_upsert_provider_bundle must set fixed search_path';

  assert not has_function_privilege(
    'public',
    'public.admin_upsert_provider_bundle(jsonb, jsonb, boolean)',
    'EXECUTE'
  ), 'PUBLIC must not execute admin_upsert_provider_bundle';

  assert not has_function_privilege(
    'anon',
    'public.admin_upsert_provider_bundle(jsonb, jsonb, boolean)',
    'EXECUTE'
  ), 'anon must not execute admin_upsert_provider_bundle';

  assert has_function_privilege(
    'authenticated',
    'public.admin_upsert_provider_bundle(jsonb, jsonb, boolean)',
    'EXECUTE'
  ), 'authenticated must have execute privilege (checked inside via is_admin)';
end $$;

-- ============================================================================
-- 2. SEED TEMPORARY USERS (Standard User + Admin)
-- ============================================================================
insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values
  ('11111111-1111-1111-1111-111111111111', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'user_e31@example.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('33333333-3333-3333-3333-333333333333', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'admin_e31@example.test', 'x', now(), '{}'::jsonb, '{}'::jsonb, now(), now())
on conflict (id) do nothing;

insert into public.user_roles (user_id, role)
values
  ('11111111-1111-1111-1111-111111111111', 'user'),
  ('33333333-3333-3333-3333-333333333333', 'admin')
on conflict (user_id) do update set role = excluded.role;

-- ============================================================================
-- 3. NON-ADMIN REJECTION
-- ============================================================================
do $$
declare
  v_err text;
begin
  perform set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  begin
    perform public.admin_upsert_provider_bundle(
      jsonb_build_object('id', 'p_nonadmin', 'name', 'Blocked'),
      '[]'::jsonb,
      true
    );
    assert false, 'Non-admin call must be rejected';
  exception when others then
    v_err := sqlerrm;
    assert v_err like '%Admin privileges required%', 'Unexpected non-admin error: ' || v_err;
  end;
end $$;

-- ============================================================================
-- 4. ADMIN CREATE, UPDATE, OBSOLETE DISABLE, RETAIN & AUDIT LOG
-- ============================================================================
do $$
declare
  v_res jsonb;
  v_audit_count int;
begin
  perform set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333333', true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  -- Create provider + movie + tv endpoints
  v_res := public.admin_upsert_provider_bundle(
    jsonb_build_object(
      'id', 'e31_test_vod',
      'name', 'E31 Test VOD',
      'enabled', true,
      'priority', 25,
      'supported_types', jsonb_build_array('movie', 'tv'),
      'supported_formats', jsonb_build_array('hls', 'direct_http'),
      'public_settings', jsonb_build_object(
        'spec_version', '1.0',
        'integration_type', 'dynamic_http_json',
        'auth_mode', 'none',
        'api_base_url', 'https://api.example-e31.org'
      )
    ),
    jsonb_build_array(
      jsonb_build_object(
        'id', 'e31_test_vod_movie',
        'provider_id', 'e31_test_vod',
        'content_type', 'movie',
        'api_base_url', 'https://api.example-e31.org',
        'embed_url_template', 'https://api.example-e31.org/m/{tmdb_id}',
        'feed_endpoints', jsonb_build_object(
          'movie_new', jsonb_build_object('path', '/vapi/movie/new/{page}', 'method', 'GET', 'supportsPagination', true)
        ),
        'license_policy', 'explicit',
        'enabled', true
      ),
      jsonb_build_object(
        'id', 'e31_test_vod_tv',
        'provider_id', 'e31_test_vod',
        'content_type', 'tv',
        'api_base_url', 'https://api.example-e31.org',
        'embed_url_template', 'https://api.example-e31.org/tv/{tmdb_id}/{season}/{episode}',
        'license_policy', 'explicit',
        'enabled', true
      )
    ),
    true
  );

  assert jsonb_array_length(v_res->'endpoints') = 2, 'Expected 2 endpoints created';
  assert not (v_res ? 'encrypted_credentials'), 'RPC must never return secrets';

  -- Update provider removing 'tv' -> 'tv' disabled, 'movie' retained & updated
  v_res := public.admin_upsert_provider_bundle(
    jsonb_build_object(
      'id', 'e31_test_vod',
      'name', 'E31 Test VOD Updated',
      'enabled', true,
      'priority', 15,
      'supported_types', jsonb_build_array('movie'),
      'supported_formats', jsonb_build_array('hls'),
      'public_settings', jsonb_build_object(
        'spec_version', '1.0',
        'integration_type', 'dynamic_http_json',
        'auth_mode', 'none',
        'api_base_url', 'https://api.example-e31.org'
      )
    ),
    jsonb_build_array(
      jsonb_build_object(
        'id', 'e31_test_vod_movie',
        'provider_id', 'e31_test_vod',
        'content_type', 'movie',
        'api_base_url', 'https://api.example-e31.org',
        'embed_url_template', 'https://api.example-e31.org/v2/m/{tmdb_id}',
        'license_policy', 'explicit',
        'enabled', true
      )
    ),
    true
  );

  assert (select enabled from public.authorized_playback_endpoints where id = 'e31_test_vod_movie') = true,
    'Retained movie endpoint must stay enabled';
  assert (select enabled from public.authorized_playback_endpoints where id = 'e31_test_vod_tv') = false,
    'Removed tv endpoint must be disabled';

  select count(*) into v_audit_count
    from public.audit_logs
   where action = 'UPSERT_PROVIDER_BUNDLE'
     and target_table = 'provider_configs'
     and target_id = 'e31_test_vod';
  assert v_audit_count = 2, 'Expected 2 audit log records';

  -- Empty endpoint list disables all remaining enabled endpoints when p_disable_obsolete_endpoints=true
  perform public.admin_upsert_provider_bundle(
    jsonb_build_object(
      'id', 'e31_test_vod',
      'name', 'E31 Test VOD Empty Endpoints',
      'enabled', true,
      'priority', 15,
      'supported_types', jsonb_build_array('movie'),
      'supported_formats', jsonb_build_array('hls'),
      'public_settings', '{}'::jsonb
    ),
    '[]'::jsonb,
    true
  );
  assert (select enabled from public.authorized_playback_endpoints where id = 'e31_test_vod_movie') = false,
    'Empty endpoint list must disable remaining endpoints';
end $$;

-- ============================================================================
-- 5. CROSS-PROVIDER OWNERSHIP, VALIDATION & ATOMIC ROLLBACK
-- ============================================================================
do $$
begin
  perform set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333333', true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  -- Cross-provider endpoint ownership conflict must fail and roll back new provider
  begin
    perform public.admin_upsert_provider_bundle(
      jsonb_build_object('id', 'e31_attacker_provider', 'name', 'Attacker'),
      jsonb_build_array(
        jsonb_build_object(
          'id', 'e31_test_vod_movie',
          'provider_id', 'e31_attacker_provider',
          'content_type', 'movie',
          'api_base_url', 'https://api.example-e31.org',
          'embed_url_template', 'https://api.example-e31.org/m/{tmdb_id}',
          'license_policy', 'explicit',
          'enabled', true
        )
      ),
      true
    );
    assert false, 'Cross-provider endpoint ID conflict must fail';
  exception when others then
    null;
  end;
  assert not exists (select 1 from public.provider_configs where id = 'e31_attacker_provider'),
    'Provider insert must roll back on cross-provider endpoint conflict';

  -- Duplicate endpoint IDs in same bundle must fail
  begin
    perform public.admin_upsert_provider_bundle(
      jsonb_build_object('id', 'e31_dup_ep', 'name', 'Dup Ep'),
      jsonb_build_array(
        jsonb_build_object(
          'id', 'dup_1', 'provider_id', 'e31_dup_ep', 'content_type', 'movie',
          'api_base_url', 'https://api.example-e31.org',
          'embed_url_template', 'https://api.example-e31.org/m/{tmdb_id}',
          'license_policy', 'explicit'
        ),
        jsonb_build_object(
          'id', 'dup_1', 'provider_id', 'e31_dup_ep', 'content_type', 'tv',
          'api_base_url', 'https://api.example-e31.org',
          'embed_url_template', 'https://api.example-e31.org/tv/{tmdb_id}',
          'license_policy', 'explicit'
        )
      ),
      true
    );
    assert false, 'Duplicate endpoint IDs in bundle must fail';
  exception when others then
    null;
  end;
  assert not exists (select 1 from public.provider_configs where id = 'e31_dup_ep'),
    'Provider insert must roll back on duplicate endpoint ID';

  -- Invalid supported_types, invalid supported_formats, invalid feed_endpoints, unsafe URL
  begin
    perform public.admin_upsert_provider_bundle(
      jsonb_build_object(
        'id', 'e31_bad_types',
        'name', 'Bad Types',
        'supported_types', jsonb_build_array('podcast')
      ),
      '[]'::jsonb,
      true
    );
    assert false, 'Invalid supported_types must fail';
  exception when others then
    null;
  end;

  begin
    perform public.admin_upsert_provider_bundle(
      jsonb_build_object('id', 'e31_bad_feed', 'name', 'Bad Feed'),
      jsonb_build_array(
        jsonb_build_object(
          'id', 'bf_1', 'provider_id', 'e31_bad_feed', 'content_type', 'movie',
          'api_base_url', 'https://api.example-e31.org',
          'embed_url_template', 'https://api.example-e31.org/m/{tmdb_id}',
          'feed_endpoints', jsonb_build_object('movie_new', jsonb_build_object('path', '/x', 'method', 'DELETE')),
          'license_policy', 'explicit'
        )
      ),
      true
    );
    assert false, 'Invalid feed_endpoints method must fail';
  exception when others then
    null;
  end;
  assert not exists (select 1 from public.provider_configs where id = 'e31_bad_feed'),
    'Provider insert must roll back on invalid feed_endpoints';
end $$;

rollback;
