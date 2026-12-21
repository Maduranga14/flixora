-- Flixora Phase B: Atomic Admin Edge Function RPCs
-- Ensures provider secret mutations and provider health updates execute
-- atomically with their corresponding audit_logs insertions in one transaction.
-- Idempotent migration script.

-- ============================================================================
-- 1. ATOMIC PROVIDER SECRET UPSERT / DELETE + AUDIT LOGGING
-- ============================================================================

create or replace function public.admin_manage_provider_secret(
  p_actor_id uuid,
  p_provider_id text,
  p_action text,
  p_credentials jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_keys jsonb;
begin
  if p_actor_id is null then
    raise exception 'invalid_actor: p_actor_id is required'
      using errcode = '22023';
  end if;

  if not exists (
    select 1
      from public.user_roles
     where user_id = p_actor_id
       and role = 'admin'
  ) then
    raise exception 'forbidden: administrator privileges required'
      using errcode = '42501';
  end if;

  if p_provider_id is null
     or p_provider_id !~ '^[a-z0-9][a-z0-9_-]{0,63}$' then
    raise exception 'invalid_provider_id: invalid provider identifier'
      using errcode = '22023';
  end if;

  if p_action is null or p_action not in ('upsert', 'delete') then
    raise exception 'invalid_action: action must be upsert or delete'
      using errcode = '22023';
  end if;

  if not exists (
    select 1
      from public.provider_configs
     where id = p_provider_id
  ) then
    raise exception 'provider_not_found: provider configuration does not exist'
      using errcode = 'P0002';
  end if;

  if p_action = 'delete' then
    delete from public.provider_secrets
     where provider_id = p_provider_id;

    insert into public.audit_logs (
      actor_id,
      action,
      target_table,
      target_id,
      metadata
    ) values (
      p_actor_id,
      'DELETE_SECRET',
      'provider_secrets',
      p_provider_id,
      '{}'::jsonb
    );

    return jsonb_build_object(
      'ok', true,
      'provider_id', p_provider_id,
      'action', 'delete'
    );
  end if;

  if p_credentials is null
     or jsonb_typeof(p_credentials) <> 'object'
     or (select count(*) from jsonb_object_keys(p_credentials)) = 0 then
    raise exception 'invalid_credentials: non-empty credentials object is required'
      using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(k order by k), '[]'::jsonb)
    into v_keys
    from jsonb_object_keys(p_credentials) as k;

  insert into public.provider_secrets (
    provider_id,
    encrypted_credentials,
    updated_at
  ) values (
    p_provider_id,
    p_credentials,
    now()
  )
  on conflict (provider_id)
  do update set
    encrypted_credentials = excluded.encrypted_credentials,
    updated_at = excluded.updated_at;

  insert into public.audit_logs (
    actor_id,
    action,
    target_table,
    target_id,
    metadata
  ) values (
    p_actor_id,
    'UPSERT_SECRET',
    'provider_secrets',
    p_provider_id,
    jsonb_build_object('keys', v_keys)
  );

  return jsonb_build_object(
    'ok', true,
    'provider_id', p_provider_id,
    'action', 'upsert'
  );
end;
$$;

revoke all on function public.admin_manage_provider_secret(uuid, text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.admin_manage_provider_secret(uuid, text, text, jsonb)
  to service_role;

-- ============================================================================
-- 2. ATOMIC PROVIDER HEALTH UPDATE + TEST_PROVIDER AUDIT LOGGING
-- ============================================================================

create or replace function public.admin_record_provider_health(
  p_actor_id uuid,
  p_provider_id text,
  p_health_status text,
  p_http_status integer default null,
  p_error text default null,
  p_checked_at timestamptz default now()
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_checked_at timestamptz;
begin
  if p_actor_id is null then
    raise exception 'invalid_actor: p_actor_id is required'
      using errcode = '22023';
  end if;

  if not exists (
    select 1
      from public.user_roles
     where user_id = p_actor_id
       and role = 'admin'
  ) then
    raise exception 'forbidden: administrator privileges required'
      using errcode = '42501';
  end if;

  if p_provider_id is null
     or p_provider_id !~ '^[a-z0-9][a-z0-9_-]{0,63}$' then
    raise exception 'invalid_provider_id: invalid provider identifier'
      using errcode = '22023';
  end if;

  if p_health_status is null
     or p_health_status not in ('unknown', 'healthy', 'degraded', 'unavailable') then
    raise exception 'invalid_health_status: invalid provider health status'
      using errcode = '22023';
  end if;

  v_checked_at := coalesce(p_checked_at, now());

  update public.provider_configs
     set last_health_status = p_health_status,
         last_health_checked_at = v_checked_at,
         last_error = p_error,
         updated_at = v_checked_at,
         updated_by = p_actor_id
   where id = p_provider_id;

  if not found then
    raise exception 'provider_not_found: provider configuration does not exist'
      using errcode = 'P0002';
  end if;

  insert into public.audit_logs (
    actor_id,
    action,
    target_table,
    target_id,
    metadata
  ) values (
    p_actor_id,
    'TEST_PROVIDER',
    'provider_configs',
    p_provider_id,
    jsonb_build_object(
      'health_status', p_health_status,
      'http_status', p_http_status,
      'error', p_error
    )
  );

  return jsonb_build_object(
    'provider_id', p_provider_id,
    'health_status', p_health_status,
    'http_status', p_http_status,
    'error', p_error,
    'checked_at', v_checked_at
  );
end;
$$;

revoke all on function public.admin_record_provider_health(uuid, text, text, integer, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.admin_record_provider_health(uuid, text, text, integer, text, timestamptz)
  to service_role;
