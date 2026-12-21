-- Flixora Phase E2 Verification Script
-- Verifies is_safe_provider_public_settings() and chk_provider_configs_public_settings_safe.

do $$
begin
  assert public.is_safe_provider_public_settings('{}'::jsonb),
    'Empty public_settings should remain valid for legacy/native rows';

  assert public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '1.0',
    'integration_type', 'dynamic_http_json',
    'auth_mode', 'none',
    'api_base_url', 'https://api.example-vod.org'
  )), 'Valid dynamic_http_json public_settings should pass';

  assert public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '1.0',
    'integration_type', 'dynamic_http_json',
    'auth_mode', 'server_proxy',
    'api_base_url', 'https://api.example-vod.org'
  )), 'Valid dynamic_http_json with server_proxy should pass';

  assert not public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '2.0',
    'integration_type', 'dynamic_http_json'
  )), 'Unsupported spec_version must be rejected';

  assert not public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '1.0',
    'integration_type', 'native',
    'auth_mode', 'server_proxy'
  )), 'Native provider with server_proxy must be rejected';

  assert not public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '1.0',
    'integration_type', 'dynamic_http_json',
    'request', jsonb_build_object('headers', jsonb_build_object('Authorization', 'Bearer secret'))
  )), 'Nested secret-like keys must be rejected';

  assert not public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '1.0',
    'integration_type', 'dynamic_http_json',
    'request', jsonb_build_object('headers', jsonb_build_object('X-PrivateKey', 'abc'))
  )), 'CamelCase privateKey secret-like keys must be rejected';

  assert not public.is_safe_provider_public_settings(jsonb_build_object(
    'spec_version', '1.0',
    'integration_type', 'dynamic_http_json',
    'api_base_url', 'http://127.0.0.1:8080'
  )), 'Unsafe api_base_url must be rejected';

  assert exists (
    select 1 from pg_constraint
    where conname = 'chk_provider_configs_public_settings_safe'
  ), 'Constraint chk_provider_configs_public_settings_safe must exist';
end $$;
