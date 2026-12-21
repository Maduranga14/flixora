-- Flixora E3.1: Atomic Provider Bundle Persistence RPC (Hardened)
-- Idempotent additive migration. Safe to re-run without altering existing
-- RLS policies, provider_secrets, or unrelated tables.

create or replace function public.admin_upsert_provider_bundle(
  p_provider jsonb,
  p_endpoints jsonb default '[]'::jsonb,
  p_disable_obsolete_endpoints boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor_id uuid := auth.uid();
  v_provider_id text;
  v_name text;
  v_description text;
  v_enabled boolean;
  v_types_json jsonb;
  v_formats_json jsonb;
  v_supported_types text[] := '{}'::text[];
  v_supported_formats text[] := '{}'::text[];
  v_elem text;
  v_public_settings jsonb;
  v_priority integer;
  v_provider_row public.provider_configs;

  v_ep jsonb;
  v_ep_id text;
  v_ep_provider_id text;
  v_existing_provider_id text;
  v_content_type text;
  v_api_base_url text;
  v_embed_url_template text;
  v_feed_endpoints jsonb;
  v_feed_key text;
  v_feed_val jsonb;
  v_feed_method text;
  v_license_policy text;
  v_ep_enabled boolean;
  v_submitted_ids text[] := '{}'::text[];
  v_submitted_types text[] := '{}'::text[];
  v_disabled_count integer := 0;
  v_endpoints_out jsonb;
begin
  if v_actor_id is null or not public.is_admin() then
    raise exception 'Admin privileges required';
  end if;

  if p_provider is null or jsonb_typeof(p_provider) <> 'object' then
    raise exception 'Invalid provider payload';
  end if;

  v_provider_id := btrim(coalesce(p_provider->>'id', ''));
  v_name := btrim(coalesce(p_provider->>'name', ''));
  if v_provider_id = '' or v_name = '' then
    raise exception 'Provider id and name are required';
  end if;

  v_description := coalesce(p_provider->>'description', '');
  v_enabled := coalesce((p_provider->>'enabled')::boolean, true);
  v_priority := coalesce((p_provider->>'priority')::integer, 100);
  if v_priority < 0 or v_priority > 9999 then
    raise exception 'Provider priority must be between 0 and 9999';
  end if;

  v_types_json := coalesce(p_provider->'supported_types', '[]'::jsonb);
  if jsonb_typeof(v_types_json) <> 'array' then
    raise exception 'supported_types must be a JSON array';
  end if;
  for v_elem in select jsonb_array_elements_text(v_types_json) loop
    v_elem := lower(btrim(v_elem));
    if v_elem not in ('movie', 'tv', 'anime') then
      raise exception 'Unsupported content type in supported_types: %', v_elem;
    end if;
    v_supported_types := array_append(v_supported_types, v_elem);
  end loop;

  v_formats_json := coalesce(p_provider->'supported_formats', '[]'::jsonb);
  if jsonb_typeof(v_formats_json) <> 'array' then
    raise exception 'supported_formats must be a JSON array';
  end if;
  for v_elem in select jsonb_array_elements_text(v_formats_json) loop
    v_elem := lower(btrim(v_elem));
    if v_elem not in ('direct_http', 'hls', 'embedded_deferred', 'embed', 'mp4') then
      raise exception 'Unsupported format in supported_formats: %', v_elem;
    end if;
    v_supported_formats := array_append(v_supported_formats, v_elem);
  end loop;

  v_public_settings := coalesce(p_provider->'public_settings', '{}'::jsonb);
  if not public.is_safe_provider_public_settings(v_public_settings) then
    raise exception 'Provider public_settings failed security validation';
  end if;

  if p_endpoints is null or jsonb_typeof(p_endpoints) <> 'array' then
    raise exception 'Endpoints payload must be a JSON array';
  end if;

  insert into public.provider_configs (
    id, name, description, enabled, supported_types, supported_formats,
    public_settings, priority, updated_at, updated_by
  )
  values (
    v_provider_id, v_name, v_description, v_enabled,
    v_supported_types, v_supported_formats,
    v_public_settings, v_priority, now(), v_actor_id
  )
  on conflict (id) do update set
    name = excluded.name,
    description = excluded.description,
    enabled = excluded.enabled,
    supported_types = excluded.supported_types,
    supported_formats = excluded.supported_formats,
    public_settings = excluded.public_settings,
    priority = excluded.priority,
    updated_at = now(),
    updated_by = v_actor_id
  returning * into v_provider_row;

  for v_ep in select value from jsonb_array_elements(p_endpoints) loop
    if jsonb_typeof(v_ep) <> 'object' then
      raise exception 'Each endpoint entry must be a JSON object';
    end if;

    v_ep_id := btrim(coalesce(v_ep->>'id', ''));
    v_ep_provider_id := btrim(coalesce(v_ep->>'provider_id', ''));
    v_content_type := lower(btrim(coalesce(v_ep->>'content_type', '')));
    v_api_base_url := btrim(coalesce(v_ep->>'api_base_url', ''));
    v_embed_url_template := btrim(coalesce(v_ep->>'embed_url_template', ''));
    v_feed_endpoints := coalesce(v_ep->'feed_endpoints', '{}'::jsonb);
    v_license_policy := btrim(coalesce(v_ep->>'license_policy', ''));
    v_ep_enabled := coalesce((v_ep->>'enabled')::boolean, true);

    if v_ep_id = '' or v_ep_provider_id <> v_provider_id then
      raise exception 'Endpoint id is required and provider_id must match provider';
    end if;

    if v_ep_id = any(v_submitted_ids) then
      raise exception 'Duplicate endpoint id in bundle: %', v_ep_id;
    end if;

    -- Verify existing endpoint ownership before ON CONFLICT DO UPDATE.
    select e.provider_id
      into v_existing_provider_id
      from public.authorized_playback_endpoints e
     where e.id = v_ep_id;

    if found and v_existing_provider_id <> v_provider_id then
      raise exception 'Endpoint "%" belongs to another provider', v_ep_id;
    end if;

    if v_content_type not in ('movie', 'tv', 'anime') then
      raise exception 'Invalid endpoint content_type: %', v_content_type;
    end if;

    if v_license_policy = '' then
      raise exception 'Endpoint license_policy is required';
    end if;

    if jsonb_typeof(v_feed_endpoints) <> 'object' then
      raise exception 'feed_endpoints must be a JSON object';
    end if;

    for v_feed_key, v_feed_val in select key, value from jsonb_each(v_feed_endpoints) loop
      if jsonb_typeof(v_feed_val) <> 'object' then
        raise exception 'feed_endpoints.% must be a JSON object', v_feed_key;
      end if;
      if btrim(coalesce(v_feed_val->>'path', '')) = '' then
        raise exception 'feed_endpoints.%.path is required', v_feed_key;
      end if;
      v_feed_method := upper(btrim(coalesce(v_feed_val->>'method', 'GET')));
      if v_feed_method not in ('GET', 'POST') then
        raise exception 'feed_endpoints.%.method must be GET or POST', v_feed_key;
      end if;
    end loop;

    if not public.is_safe_https_endpoint_url(v_api_base_url)
       or not public.is_safe_https_endpoint_url(v_embed_url_template) then
      raise exception 'Endpoint URL failed HTTPS safety validation';
    end if;

    insert into public.authorized_playback_endpoints (
      id, provider_id, content_type, api_base_url, embed_url_template,
      feed_endpoints, license_policy, enabled, updated_at
    )
    values (
      v_ep_id, v_provider_id, v_content_type, v_api_base_url,
      v_embed_url_template, v_feed_endpoints, v_license_policy,
      v_ep_enabled, now()
    )
    on conflict (id) do update set
      content_type = excluded.content_type,
      api_base_url = excluded.api_base_url,
      embed_url_template = excluded.embed_url_template,
      feed_endpoints = excluded.feed_endpoints,
      license_policy = excluded.license_policy,
      enabled = excluded.enabled,
      updated_at = now();

    v_submitted_ids := array_append(v_submitted_ids, v_ep_id);
    v_submitted_types := array_append(v_submitted_types, v_content_type);
  end loop;

  if p_disable_obsolete_endpoints then
    update public.authorized_playback_endpoints
       set enabled = false,
           updated_at = now()
     where provider_id = v_provider_id
       and enabled = true
       and (
         cardinality(v_submitted_ids) = 0
         or (id <> all(v_submitted_ids) and content_type <> all(v_submitted_types))
       );
    get diagnostics v_disabled_count = row_count;
  end if;

  insert into public.audit_logs (
    actor_id, action, target_table, target_id, metadata
  )
  values (
    v_actor_id,
    'UPSERT_PROVIDER_BUNDLE',
    'provider_configs',
    v_provider_id,
    jsonb_build_object(
      'endpoint_count', coalesce(cardinality(v_submitted_ids), 0),
      'disabled_obsolete_count', v_disabled_count,
      'enabled', v_enabled,
      'priority', v_priority
    )
  );

  select coalesce(jsonb_agg(e order by e.id), '[]'::jsonb)
    into v_endpoints_out
    from public.authorized_playback_endpoints e
   where e.provider_id = v_provider_id;

  return jsonb_build_object(
    'provider', to_jsonb(v_provider_row),
    'endpoints', v_endpoints_out
  );
end;
$$;

revoke all on function public.admin_upsert_provider_bundle(jsonb, jsonb, boolean) from public;
grant execute on function public.admin_upsert_provider_bundle(jsonb, jsonb, boolean) to authenticated;
