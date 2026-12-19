-- Flixora Phase 1: Supabase Core Schema, Functions, Triggers, Grants & RLS
-- Idempotent migration script. Safe to re-run without dropping existing data.

-- ============================================================================
-- 1. TABLES (11)
-- ============================================================================

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.user_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'user' check (role in ('user', 'admin')),
  granted_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.watchlist (
  id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  media_type text not null,
  external_id text not null,
  title text not null,
  poster_url text,
  status text not null default 'planned' check (status in ('planned', 'watching', 'completed', 'dropped')),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint uq_watchlist_natural unique (user_id, provider, media_type, external_id)
);

create table if not exists public.favourites (
  id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  media_type text not null,
  external_id text not null,
  title text not null,
  poster_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  constraint uq_favourites_natural unique (user_id, provider, media_type, external_id)
);

create table if not exists public.watch_progress (
  id text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  media_type text not null,
  external_id text not null,
  season_number integer,
  episode_number integer,
  position_seconds integer not null default 0 check (position_seconds >= 0),
  duration_seconds integer not null default 0 check (duration_seconds >= 0),
  completed boolean not null default false,
  progress_epoch integer not null default 0 check (progress_epoch >= 0),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

create unique index if not exists uq_watch_progress_natural
  on public.watch_progress (
    user_id,
    provider,
    media_type,
    external_id,
    (coalesce(season_number, 0)),
    (coalesce(episode_number, 0))
  );

create table if not exists public.watch_history (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null,
  media_type text not null,
  external_id text not null,
  title text not null,
  season_number integer,
  episode_number integer,
  watched_at timestamptz not null default now(),
  duration_watched_seconds integer not null default 0 check (duration_watched_seconds >= 0)
);

create table if not exists public.user_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  preferences_json jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.provider_configs (
  id text primary key,
  name text not null,
  description text not null default '',
  enabled boolean not null default true,
  supported_types text[] not null default '{}',
  supported_formats text[] not null default '{}',
  public_settings jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

create table if not exists public.provider_secrets (
  provider_id text primary key references public.provider_configs(id) on delete cascade,
  encrypted_credentials jsonb not null,
  updated_at timestamptz not null default now()
);

create table if not exists public.authorized_playback_endpoints (
  id text primary key,
  provider_id text not null references public.provider_configs(id) on delete cascade,
  content_type text not null,
  api_base_url text not null,
  embed_url_template text not null,
  feed_endpoints jsonb not null default '{}'::jsonb,
  license_policy text not null,
  enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  target_table text not null,
  target_id text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- ============================================================================
-- 2. SUPPORTING INDEXES
-- ============================================================================

create index if not exists idx_watchlist_user_updated
  on public.watchlist (user_id, updated_at desc);

create index if not exists idx_favourites_user_updated
  on public.favourites (user_id, updated_at desc);

create index if not exists idx_watch_progress_user_updated
  on public.watch_progress (user_id, updated_at desc);

create index if not exists idx_watch_history_user_watched
  on public.watch_history (user_id, watched_at desc);

create index if not exists idx_endpoints_provider_enabled
  on public.authorized_playback_endpoints (provider_id, enabled);

create index if not exists idx_audit_logs_created
  on public.audit_logs (created_at desc);

-- ============================================================================
-- 3. SECURITY HELPER & RPC FUNCTIONS
-- ============================================================================

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.user_roles
    where user_id = auth.uid()
      and role = 'admin'
  );
$$;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

create or replace function public.upsert_watch_progress(
  p_id text,
  p_provider text,
  p_media_type text,
  p_external_id text,
  p_season_number integer,
  p_episode_number integer,
  p_position_seconds integer,
  p_duration_seconds integer,
  p_completed boolean,
  p_progress_epoch integer,
  p_updated_at timestamptz,
  p_deleted_at timestamptz default null
)
returns public.watch_progress
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.watch_progress;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;

  insert into public.watch_progress (
    id, user_id, provider, media_type, external_id,
    season_number, episode_number, position_seconds, duration_seconds,
    completed, progress_epoch, updated_at, deleted_at
  )
  values (
    p_id, v_uid, p_provider, p_media_type, p_external_id,
    p_season_number, p_episode_number, p_position_seconds, p_duration_seconds,
    p_completed, p_progress_epoch, p_updated_at, p_deleted_at
  )
  on conflict (
    user_id,
    provider,
    media_type,
    external_id,
    (coalesce(season_number, 0)),
    (coalesce(episode_number, 0))
  )
  do update set
    position_seconds = excluded.position_seconds,
    duration_seconds = excluded.duration_seconds,
    completed = excluded.completed,
    progress_epoch = excluded.progress_epoch,
    updated_at = excluded.updated_at,
    deleted_at = excluded.deleted_at
  where
    excluded.progress_epoch > watch_progress.progress_epoch
    or (
      excluded.progress_epoch = watch_progress.progress_epoch
      and not watch_progress.completed
      and (
        excluded.completed
        or excluded.updated_at > watch_progress.updated_at + interval '5 seconds'
        or (
          abs(extract(epoch from (excluded.updated_at - watch_progress.updated_at))) <= 5
          and excluded.position_seconds > watch_progress.position_seconds
        )
      )
    )
  returning * into v_row;

  if v_row.id is null then
    select * into v_row
    from public.watch_progress
    where user_id = v_uid
      and provider = p_provider
      and media_type = p_media_type
      and external_id = p_external_id
      and coalesce(season_number, 0) = coalesce(p_season_number, 0)
      and coalesce(episode_number, 0) = coalesce(p_episode_number, 0);
  end if;

  return v_row;
end;
$$;

revoke all on function public.upsert_watch_progress(
  text, text, text, text, integer, integer, integer, integer, boolean, integer, timestamptz, timestamptz
) from public;

grant execute on function public.upsert_watch_progress(
  text, text, text, text, integer, integer, integer, integer, boolean, integer, timestamptz, timestamptz
) to authenticated;

-- ============================================================================
-- 4. TRIGGERS (NEW USER PROFILE + SERVER-SIDE AUDIT LOGGING)
-- ============================================================================

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1))
  )
  on conflict (id) do nothing;

  insert into public.user_roles (user_id, role)
  values (new.id, 'user')
  on conflict (user_id) do nothing;

  return new;
end;
$$;

revoke all on function public.handle_new_user() from public;

drop trigger if exists flixora_on_auth_user_created on auth.users;
create trigger flixora_on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.log_admin_audit()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_target_id text;
  v_meta jsonb;
begin
  if tg_table_name = 'user_roles' then
    if tg_op = 'INSERT' then
      v_target_id := (new.user_id)::text;
      v_meta := jsonb_build_object('old_role', null, 'new_role', new.role);
    elsif tg_op = 'UPDATE' then
      v_target_id := (new.user_id)::text;
      v_meta := jsonb_build_object('old_role', old.role, 'new_role', new.role);
    elsif tg_op = 'DELETE' then
      v_target_id := (old.user_id)::text;
      v_meta := jsonb_build_object('old_role', old.role, 'new_role', null);
    end if;
  else
    if tg_op = 'INSERT' then
      v_target_id := new.id;
      v_meta := jsonb_build_object('enabled', new.enabled);
    elsif tg_op = 'UPDATE' then
      v_target_id := new.id;
      v_meta := jsonb_build_object('enabled', new.enabled);
    elsif tg_op = 'DELETE' then
      v_target_id := old.id;
      v_meta := jsonb_build_object('enabled', old.enabled);
    end if;
  end if;

  insert into public.audit_logs (actor_id, action, target_table, target_id, metadata)
  values (auth.uid(), tg_op, tg_table_name, v_target_id, v_meta);

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

revoke all on function public.log_admin_audit() from public;

drop trigger if exists trg_audit_provider_configs on public.provider_configs;
create trigger trg_audit_provider_configs
  after insert or update or delete on public.provider_configs
  for each row execute function public.log_admin_audit();

drop trigger if exists trg_audit_authorized_endpoints on public.authorized_playback_endpoints;
create trigger trg_audit_authorized_endpoints
  after insert or update or delete on public.authorized_playback_endpoints
  for each row execute function public.log_admin_audit();

drop trigger if exists trg_audit_user_roles on public.user_roles;
create trigger trg_audit_user_roles
  after insert or update or delete on public.user_roles
  for each row execute function public.log_admin_audit();

-- ============================================================================
-- 5. TABLE GRANTS & REVOCATIONS
-- ============================================================================

revoke all on table public.profiles from public, anon, authenticated;
revoke all on table public.user_roles from public, anon, authenticated;
revoke all on table public.watchlist from public, anon, authenticated;
revoke all on table public.favourites from public, anon, authenticated;
revoke all on table public.watch_progress from public, anon, authenticated;
revoke all on table public.watch_history from public, anon, authenticated;
revoke all on table public.user_preferences from public, anon, authenticated;
revoke all on table public.provider_configs from public, anon, authenticated;
revoke all on table public.provider_secrets from public, anon, authenticated;
revoke all on table public.authorized_playback_endpoints from public, anon, authenticated;
revoke all on table public.audit_logs from public, anon, authenticated;

-- User-owned tables (authenticated only; RLS enforces auth.uid() = user_id)
grant select, update on public.profiles to authenticated;
grant select on public.user_roles to authenticated;
grant select, insert, update, delete on public.watchlist to authenticated;
grant select, insert, update, delete on public.favourites to authenticated;
grant select, insert, update, delete on public.watch_progress to authenticated;
grant select, insert, delete on public.watch_history to authenticated;
grant select, insert, update on public.user_preferences to authenticated;

-- Public/Admin-managed provider configs
grant select on public.provider_configs to anon, authenticated;
grant insert, update, delete on public.provider_configs to authenticated;

grant select on public.authorized_playback_endpoints to anon, authenticated;
grant insert, update, delete on public.authorized_playback_endpoints to authenticated;

-- Audit logs (read-only for admins via RLS)
grant select on public.audit_logs to authenticated;

-- provider_secrets: NO grants to anon or authenticated (service_role only)

-- ============================================================================
-- 6. ROW LEVEL SECURITY (ALL 11 TABLES)
-- ============================================================================

alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.watchlist enable row level security;
alter table public.favourites enable row level security;
alter table public.watch_progress enable row level security;
alter table public.watch_history enable row level security;
alter table public.user_preferences enable row level security;
alter table public.provider_configs enable row level security;
alter table public.provider_secrets enable row level security;
alter table public.authorized_playback_endpoints enable row level security;
alter table public.audit_logs enable row level security;

-- profiles
drop policy if exists profiles_select_own_or_admin on public.profiles;
create policy profiles_select_own_or_admin
  on public.profiles for select to authenticated
  using (auth.uid() = id or public.is_admin());

drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own
  on public.profiles for update to authenticated
  using (auth.uid() = id)
  with check (auth.uid() = id);

-- user_roles (strictly auth.uid() = user_id to prevent RLS recursion)
drop policy if exists user_roles_select_own on public.user_roles;
create policy user_roles_select_own
  on public.user_roles for select to authenticated
  using (auth.uid() = user_id);

-- watchlist
drop policy if exists watchlist_select_own on public.watchlist;
create policy watchlist_select_own
  on public.watchlist for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists watchlist_insert_own on public.watchlist;
create policy watchlist_insert_own
  on public.watchlist for insert to authenticated
  with check (auth.uid() = user_id);

drop policy if exists watchlist_update_own on public.watchlist;
create policy watchlist_update_own
  on public.watchlist for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists watchlist_delete_own on public.watchlist;
create policy watchlist_delete_own
  on public.watchlist for delete to authenticated
  using (auth.uid() = user_id);

-- favourites
drop policy if exists favourites_select_own on public.favourites;
create policy favourites_select_own
  on public.favourites for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists favourites_insert_own on public.favourites;
create policy favourites_insert_own
  on public.favourites for insert to authenticated
  with check (auth.uid() = user_id);

drop policy if exists favourites_update_own on public.favourites;
create policy favourites_update_own
  on public.favourites for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists favourites_delete_own on public.favourites;
create policy favourites_delete_own
  on public.favourites for delete to authenticated
  using (auth.uid() = user_id);

-- watch_progress
drop policy if exists watch_progress_select_own on public.watch_progress;
create policy watch_progress_select_own
  on public.watch_progress for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists watch_progress_insert_own on public.watch_progress;
create policy watch_progress_insert_own
  on public.watch_progress for insert to authenticated
  with check (auth.uid() = user_id);

drop policy if exists watch_progress_update_own on public.watch_progress;
create policy watch_progress_update_own
  on public.watch_progress for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists watch_progress_delete_own on public.watch_progress;
create policy watch_progress_delete_own
  on public.watch_progress for delete to authenticated
  using (auth.uid() = user_id);

-- watch_history
drop policy if exists watch_history_select_own on public.watch_history;
create policy watch_history_select_own
  on public.watch_history for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists watch_history_insert_own on public.watch_history;
create policy watch_history_insert_own
  on public.watch_history for insert to authenticated
  with check (auth.uid() = user_id);

drop policy if exists watch_history_delete_own on public.watch_history;
create policy watch_history_delete_own
  on public.watch_history for delete to authenticated
  using (auth.uid() = user_id);

-- user_preferences
drop policy if exists user_preferences_select_own on public.user_preferences;
create policy user_preferences_select_own
  on public.user_preferences for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists user_preferences_insert_own on public.user_preferences;
create policy user_preferences_insert_own
  on public.user_preferences for insert to authenticated
  with check (auth.uid() = user_id);

drop policy if exists user_preferences_update_own on public.user_preferences;
create policy user_preferences_update_own
  on public.user_preferences for update to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- provider_configs
drop policy if exists provider_configs_select_public on public.provider_configs;
create policy provider_configs_select_public
  on public.provider_configs for select to anon, authenticated
  using (true);

drop policy if exists provider_configs_admin_insert on public.provider_configs;
create policy provider_configs_admin_insert
  on public.provider_configs for insert to authenticated
  with check (public.is_admin());

drop policy if exists provider_configs_admin_update on public.provider_configs;
create policy provider_configs_admin_update
  on public.provider_configs for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists provider_configs_admin_delete on public.provider_configs;
create policy provider_configs_admin_delete
  on public.provider_configs for delete to authenticated
  using (public.is_admin());

-- authorized_playback_endpoints
drop policy if exists endpoints_select_enabled_or_admin on public.authorized_playback_endpoints;
create policy endpoints_select_enabled_or_admin
  on public.authorized_playback_endpoints for select to anon, authenticated
  using (enabled = true or public.is_admin());

drop policy if exists endpoints_admin_insert on public.authorized_playback_endpoints;
create policy endpoints_admin_insert
  on public.authorized_playback_endpoints for insert to authenticated
  with check (public.is_admin());

drop policy if exists endpoints_admin_update on public.authorized_playback_endpoints;
create policy endpoints_admin_update
  on public.authorized_playback_endpoints for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists endpoints_admin_delete on public.authorized_playback_endpoints;
create policy endpoints_admin_delete
  on public.authorized_playback_endpoints for delete to authenticated
  using (public.is_admin());

-- audit_logs
drop policy if exists audit_logs_admin_select on public.audit_logs;
create policy audit_logs_admin_select
  on public.audit_logs for select to authenticated
  using (public.is_admin());
