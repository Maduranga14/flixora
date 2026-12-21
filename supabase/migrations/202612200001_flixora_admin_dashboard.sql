-- Flixora Phase B: Admin Dashboard Schema Extensions, SSRF-Hardened Validation,
-- Role Detection & Admin RPCs
-- Idempotent migration script. Safe to re-run without dropping existing data.

-- ============================================================================
-- 1. EXTEND provider_configs (PRIORITY & HEALTH MONITORING)
-- ============================================================================

alter table public.provider_configs
  add column if not exists priority integer not null default 100;

alter table public.provider_configs
  add column if not exists last_health_status text not null default 'unknown';

alter table public.provider_configs
  add column if not exists last_health_checked_at timestamptz;

alter table public.provider_configs
  add column if not exists last_error text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'chk_provider_configs_health_status'
  ) then
    alter table public.provider_configs
      add constraint chk_provider_configs_health_status
      check (last_health_status in ('unknown', 'healthy', 'degraded', 'unavailable'));
  end if;
end $$;

create index if not exists idx_provider_configs_priority
  on public.provider_configs (priority asc, id asc);

-- ============================================================================
-- 2. SERVER-SIDE HTTPS & SSRF URL VALIDATION FOR ENDPOINTS
-- ============================================================================

create or replace function public.is_safe_https_endpoint_url(p_url text)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_trimmed text;
  v_rest text;
  v_slash_pos int;
  v_q_pos int;
  v_hash_pos int;
  v_end_pos int;
  v_authority text;
  v_close_bracket int;
  v_host text;
  v_port_str text;
  v_port int;
  v_ip inet;
begin
  if p_url is null then
    return false;
  end if;

  v_trimmed := btrim(p_url);
  if v_trimmed = ''
     or v_trimmed ~ '[[:space:]]'
     or v_trimmed ~ '[[:cntrl:]]'
     or position('\' in v_trimmed) > 0 then
    return false;
  end if;

  -- Require explicit HTTPS scheme.
  if v_trimmed !~* '^https://' then
    return false;
  end if;

  v_rest := substr(v_trimmed, 9);
  v_slash_pos := nullif(position('/' in v_rest), 0);
  v_q_pos := nullif(position('?' in v_rest), 0);
  v_hash_pos := nullif(position('#' in v_rest), 0);
  v_end_pos := least(
    coalesce(v_slash_pos, length(v_rest) + 1),
    coalesce(v_q_pos, length(v_rest) + 1),
    coalesce(v_hash_pos, length(v_rest) + 1)
  );
  v_authority := substr(v_rest, 1, v_end_pos - 1);

  -- Reject empty authority, userinfo (@), percent-encoding (%), or template
  -- placeholders ({, }) inside the authority (placeholders belong in path/query).
  if v_authority = ''
     or position('@' in v_authority) > 0
     or position('%' in v_authority) > 0
     or position('{' in v_authority) > 0
     or position('}' in v_authority) > 0 then
    return false;
  end if;

  -- Case A: Bracketed IPv6 literal ([addr] or [addr]:port)
  if left(v_authority, 1) = '[' then
    v_close_bracket := position(']' in v_authority);
    if v_close_bracket <= 2 then
      return false;
    end if;

    v_host := substr(v_authority, 2, v_close_bracket - 2);
    v_port_str := substr(v_authority, v_close_bracket + 1);

    if v_port_str <> '' then
      if v_port_str !~ '^:[0-9]{1,5}$' then
        return false;
      end if;
      v_port := substr(v_port_str, 2)::int;
      if v_port < 1 or v_port > 65535 then
        return false;
      end if;
    end if;

    begin
      v_ip := v_host::inet;
    exception when invalid_text_representation then
      return false;
    end;

    if family(v_ip) <> 6 then
      return false;
    end if;

    -- Block unspecified, loopback, link-local, unique-local, multicast,
    -- IPv4-mapped/compatible, discard, site-local, and documentation ranges.
    if v_ip <<= inet '::/128'
       or v_ip <<= inet '::1/128'
       or v_ip <<= inet 'fe80::/10'
       or v_ip <<= inet 'fc00::/7'
       or v_ip <<= inet 'ff00::/8'
       or v_ip <<= inet '::ffff:0:0/96'
       or v_ip <<= inet '::/96'
       or v_ip <<= inet '100::/64'
       or v_ip <<= inet 'fec0::/10'
       or v_ip <<= inet '2001:db8::/32' then
      return false;
    end if;

    return true;
  end if;

  -- Reject stray closing brackets in non-bracketed authorities.
  if position(']' in v_authority) > 0 then
    return false;
  end if;

  -- Case B: Hostname or IPv4 literal with optional :port.
  if position(':' in v_authority) > 0 then
    v_host := lower(split_part(v_authority, ':', 1));
    v_port_str := substr(v_authority, length(v_host) + 2);
    if v_port_str !~ '^[0-9]{1,5}$' then
      return false;
    end if;
    v_port := v_port_str::int;
    if v_port < 1 or v_port > 65535 then
      return false;
    end if;
  else
    v_host := lower(v_authority);
  end if;

  if v_host = ''
     or length(v_host) > 253
     or right(v_host, 1) = '.'
     or position('..' in v_host) > 0 then
    return false;
  end if;

  -- IPv4 numeric-looking hosts: reject octal/short forms, validate via inet,
  -- and block all private/loopback/link-local/CGNAT/reserved ranges.
  if v_host ~ '^[0-9]+(\.[0-9]+)*$' then
    if v_host !~ '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$'
       or v_host ~ '(^|\.)0[0-9]+' then
      return false;
    end if;
    begin
      v_ip := v_host::inet;
    exception when invalid_text_representation then
      return false;
    end;

    if family(v_ip) <> 4 then
      return false;
    end if;

    if v_ip <<= inet '0.0.0.0/8'
       or v_ip <<= inet '10.0.0.0/8'
       or v_ip <<= inet '100.64.0.0/10'
       or v_ip <<= inet '127.0.0.0/8'
       or v_ip <<= inet '169.254.0.0/16'
       or v_ip <<= inet '172.16.0.0/12'
       or v_ip <<= inet '192.0.0.0/24'
       or v_ip <<= inet '192.0.2.0/24'
       or v_ip <<= inet '192.168.0.0/16'
       or v_ip <<= inet '198.18.0.0/15'
       or v_ip <<= inet '198.51.100.0/24'
       or v_ip <<= inet '203.0.113.0/24'
       or v_ip <<= inet '224.0.0.0/4'
       or v_ip <<= inet '240.0.0.0/4' then
      return false;
    end if;

    return true;
  end if;

  -- Reject localhost, hex IPv4 labels, and internal/reserved domain suffixes.
  if v_host = 'localhost'
     or v_host ~ '(^|\.)0x[0-9a-f]+'
     or v_host ~ '\.(localhost|local|internal|arpa|home|lan|corp)$' then
    return false;
  end if;

  -- Require valid multi-label DNS hostname (ASCII / Punycode labels).
  if v_host !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$' then
    return false;
  end if;

  return true;
end;
$$;

revoke all on function public.is_safe_https_endpoint_url(text) from public;
grant execute on function public.is_safe_https_endpoint_url(text) to authenticated;

-- Inspect existing authorized_playback_endpoints before adding constraints;
-- fail loudly with record IDs rather than silently altering existing rows.
do $$
declare
  v_bad_count bigint;
  v_bad_ids text;
begin
  select count(*), string_agg(id, ', ' order by id)
    into v_bad_count, v_bad_ids
    from public.authorized_playback_endpoints
   where not public.is_safe_https_endpoint_url(api_base_url)
      or not public.is_safe_https_endpoint_url(embed_url_template)
      or content_type not in ('movie', 'tv', 'anime');

  if v_bad_count > 0 then
    raise exception
      'Cannot add safety constraints to authorized_playback_endpoints: % incompatible record(s) found (ids: %). Clean or update those records explicitly before re-running.',
      v_bad_count,
      v_bad_ids;
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'chk_endpoints_safe_api_base_url'
  ) then
    alter table public.authorized_playback_endpoints
      add constraint chk_endpoints_safe_api_base_url
      check (public.is_safe_https_endpoint_url(api_base_url));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'chk_endpoints_safe_embed_template'
  ) then
    alter table public.authorized_playback_endpoints
      add constraint chk_endpoints_safe_embed_template
      check (public.is_safe_https_endpoint_url(embed_url_template));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'chk_endpoints_content_type'
  ) then
    alter table public.authorized_playback_endpoints
      add constraint chk_endpoints_content_type
      check (content_type in ('movie', 'tv', 'anime'));
  end if;
end $$;

-- ============================================================================
-- 3. GLOBAL APPLICATION SETTINGS (METADATA & SAFE PUBLIC SETTINGS)
-- ============================================================================

create table if not exists public.app_settings (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  is_public boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

alter table public.app_settings enable row level security;

revoke all on public.app_settings from public, anon, authenticated;
grant select on public.app_settings to anon, authenticated;
grant insert, update, delete on public.app_settings to authenticated;

drop policy if exists app_settings_select_public_or_admin on public.app_settings;
create policy app_settings_select_public_or_admin
  on public.app_settings for select to anon, authenticated
  using (is_public = true or public.is_admin());

drop policy if exists app_settings_admin_insert on public.app_settings;
create policy app_settings_admin_insert
  on public.app_settings for insert to authenticated
  with check (public.is_admin());

drop policy if exists app_settings_admin_update on public.app_settings;
create policy app_settings_admin_update
  on public.app_settings for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists app_settings_admin_delete on public.app_settings;
create policy app_settings_admin_delete
  on public.app_settings for delete to authenticated
  using (public.is_admin());

drop trigger if exists audit_app_settings on public.app_settings;
create trigger audit_app_settings
  after insert or update or delete on public.app_settings
  for each row execute function public.log_admin_audit();

-- ============================================================================
-- 4. ROLE DETECTION & ADMIN RPC FUNCTIONS
-- ============================================================================

create or replace function public.get_my_role()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select case
    when auth.uid() is null then 'anon'
    else coalesce(
      (select role from public.user_roles where user_id = auth.uid()),
      'user'
    )
  end;
$$;

revoke all on function public.get_my_role() from public, anon;
grant execute on function public.get_my_role() to authenticated;

create or replace function public.admin_get_dashboard_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_total_users bigint;
  v_admin_count bigint;
  v_total_providers bigint;
  v_enabled_providers bigint;
  v_total_endpoints bigint;
  v_enabled_endpoints bigint;
  v_audit_count bigint;
begin
  if not public.is_admin() then
    raise exception 'forbidden: administrator privileges required'
      using errcode = '42501';
  end if;

  select count(*) into v_total_users from public.profiles;
  select count(*) into v_admin_count from public.user_roles where role = 'admin';
  select count(*), count(*) filter (where enabled)
    into v_total_providers, v_enabled_providers
    from public.provider_configs;
  select count(*), count(*) filter (where enabled)
    into v_total_endpoints, v_enabled_endpoints
    from public.authorized_playback_endpoints;
  select count(*) into v_audit_count from public.audit_logs;

  return jsonb_build_object(
    'total_users', v_total_users,
    'admin_count', v_admin_count,
    'total_providers', v_total_providers,
    'enabled_providers', v_enabled_providers,
    'total_endpoints', v_total_endpoints,
    'enabled_endpoints', v_enabled_endpoints,
    'audit_log_count', v_audit_count
  );
end;
$$;

revoke all on function public.admin_get_dashboard_stats() from public, anon;
grant execute on function public.admin_get_dashboard_stats() to authenticated;

create or replace function public.admin_list_users(
  p_limit integer default 50,
  p_offset integer default 0,
  p_search text default null
)
returns table (
  user_id uuid,
  email text,
  display_name text,
  avatar_url text,
  role text,
  created_at timestamptz,
  last_sign_in_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_limit integer;
  v_offset integer;
  v_query text;
begin
  if not public.is_admin() then
    raise exception 'forbidden: administrator privileges required'
      using errcode = '42501';
  end if;

  v_limit := greatest(1, least(coalesce(p_limit, 50), 100));
  v_offset := greatest(0, coalesce(p_offset, 0));
  v_query := nullif(btrim(coalesce(p_search, '')), '');

  return query
  select
    u.id as user_id,
    u.email::text as email,
    p.display_name,
    p.avatar_url,
    coalesce(r.role, 'user') as role,
    u.created_at,
    u.last_sign_in_at
  from auth.users u
  left join public.profiles p on p.id = u.id
  left join public.user_roles r on r.user_id = u.id
  where v_query is null
     or u.email ilike ('%' || v_query || '%')
     or coalesce(p.display_name, '') ilike ('%' || v_query || '%')
  order by u.created_at desc
  limit v_limit
  offset v_offset;
end;
$$;

revoke all on function public.admin_list_users(integer, integer, text) from public, anon;
grant execute on function public.admin_list_users(integer, integer, text) to authenticated;

create or replace function public.admin_set_user_role(
  p_target_user_id uuid,
  p_role text
)
returns public.user_roles
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_caller uuid;
  v_other_admins bigint;
  v_row public.user_roles;
begin
  if not public.is_admin() then
    raise exception 'forbidden: administrator privileges required'
      using errcode = '42501';
  end if;

  v_caller := auth.uid();
  if p_target_user_id is null then
    raise exception 'invalid_target: p_target_user_id is required'
      using errcode = '22023';
  end if;

  if p_role not in ('user', 'admin') then
    raise exception 'invalid_role: role must be user or admin'
      using errcode = '22023';
  end if;

  if p_target_user_id = v_caller and p_role <> 'admin' then
    raise exception 'self_demotion_forbidden: administrators cannot demote themselves'
      using errcode = '42501';
  end if;

  -- Serialize role mutations across concurrent transactions so two simultaneous
  -- demotions cannot both observe another admin and leave zero administrators.
  perform pg_advisory_xact_lock(hashtext('flixora_user_roles_admin_lock'));

  -- Re-check caller's admin status after acquiring the lock in case they were
  -- demoted by a concurrent transaction while waiting on the lock.
  if not public.is_admin() then
    raise exception 'forbidden: administrator privileges required'
      using errcode = '42501';
  end if;

  if p_role <> 'admin' then
    select count(*)
      into v_other_admins
      from public.user_roles
     where role = 'admin'
       and user_id <> p_target_user_id;

    if v_other_admins = 0 then
      raise exception 'last_admin_protected: cannot remove the last administrator'
        using errcode = '42501';
    end if;
  end if;

  insert into public.user_roles (user_id, role, granted_by)
  values (p_target_user_id, p_role, v_caller)
  on conflict (user_id)
  do update set
    role = excluded.role,
    granted_by = excluded.granted_by
  returning * into v_row;

  return v_row;
end;
$$;

revoke all on function public.admin_set_user_role(uuid, text) from public, anon;
grant execute on function public.admin_set_user_role(uuid, text) to authenticated;
