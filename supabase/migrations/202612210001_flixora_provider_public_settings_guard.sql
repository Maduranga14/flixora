-- Flixora Phase E2: Additive public_settings Validation Guard for provider_configs
-- Idempotent migration script. Safe to re-run without dropping or modifying
-- existing provider records, RLS policies, or provider_secrets.

create or replace function public.has_forbidden_secret_keys(p_node jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_key text;
  v_val jsonb;
  v_elem jsonb;
  v_lower text;
begin
  if p_node is null then
    return false;
  end if;

  if jsonb_typeof(p_node) = 'object' then
    for v_key, v_val in select key, value from jsonb_each(p_node) loop
      v_lower := lower(btrim(v_key));
      if v_lower like '%authorization%'
         or v_lower like '%cookie%'
         or v_lower like '%api_key%'
         or v_lower like '%apikey%'
         or v_lower like '%secret%'
         or v_lower like '%token%'
         or v_lower like '%password%'
         or v_lower like '%private_key%'
         or v_lower like '%privatekey%'
         or v_lower like '%credential%' then
        return true;
      end if;

      if public.has_forbidden_secret_keys(v_val) then
        return true;
      end if;
    end loop;
  elsif jsonb_typeof(p_node) = 'array' then
    for v_elem in select value from jsonb_array_elements(p_node) loop
      if public.has_forbidden_secret_keys(v_elem) then
        return true;
      end if;
    end loop;
  end if;

  return false;
end;
$$;

create or replace function public.is_safe_provider_public_settings(p_settings jsonb)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_spec_version text;
  v_integration_type text;
  v_auth_mode text;
  v_api_base_url text;
begin
  if p_settings is null then
    return false;
  end if;

  if jsonb_typeof(p_settings) <> 'object' then
    return false;
  end if;

  -- Preserve empty legacy public_settings objects.
  if p_settings = '{}'::jsonb then
    return true;
  end if;

  if public.has_forbidden_secret_keys(p_settings) then
    return false;
  end if;

  v_spec_version := btrim(coalesce(p_settings->>'spec_version', ''));
  if v_spec_version <> '1.0' then
    return false;
  end if;

  v_integration_type := btrim(coalesce(p_settings->>'integration_type', ''));
  if v_integration_type not in ('native', 'dynamic_http_json', 'dynamic_embed_template') then
    return false;
  end if;

  v_auth_mode := btrim(coalesce(p_settings->>'auth_mode', 'none'));
  if v_auth_mode not in ('none', 'server_proxy') then
    return false;
  end if;

  if v_integration_type = 'native' and v_auth_mode <> 'none' then
    return false;
  end if;

  if p_settings ? 'api_base_url' then
    v_api_base_url := btrim(coalesce(p_settings->>'api_base_url', ''));
    if v_api_base_url <> '' and not public.is_safe_https_endpoint_url(v_api_base_url) then
      return false;
    end if;
  end if;

  return true;
end;
$$;

do $$
declare
  v_bad_count int;
begin
  select count(*) into v_bad_count
  from public.provider_configs
  where not public.is_safe_provider_public_settings(public_settings);

  if v_bad_count > 0 then
    raise exception 'Cannot add chk_provider_configs_public_settings_safe: % existing row(s) failed validation', v_bad_count;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'chk_provider_configs_public_settings_safe'
  ) then
    alter table public.provider_configs
      add constraint chk_provider_configs_public_settings_safe
      check (public.is_safe_provider_public_settings(public_settings));
  end if;
end $$;
