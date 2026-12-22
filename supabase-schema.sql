create table if not exists public.erp_workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 120),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  created_by uuid not null references auth.users (id) on delete cascade,
  updated_at timestamptz not null default now()
);

create table if not exists public.erp_memberships (
  user_id uuid primary key references auth.users (id) on delete cascade,
  workspace_id uuid not null references public.erp_workspaces (id) on delete cascade,
  role text not null check (role in ('owner', 'member')),
  created_at timestamptz not null default now()
);

create table if not exists public.erp_invites (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.erp_workspaces (id) on delete cascade,
  code_hash text not null unique check (code_hash ~ '^[0-9a-f]{64}$'),
  created_by uuid not null references auth.users (id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

alter table public.erp_workspaces enable row level security;
alter table public.erp_memberships enable row level security;
alter table public.erp_invites enable row level security;

drop policy if exists "Members can read their workspace" on public.erp_workspaces;
create policy "Members can read their workspace"
  on public.erp_workspaces for select
  using (
    exists (
      select 1 from public.erp_memberships m
      where m.workspace_id = id and m.user_id = (select auth.uid())
    )
  );

drop policy if exists "Members can update their workspace data" on public.erp_workspaces;
create policy "Members can update their workspace data"
  on public.erp_workspaces for update
  using (
    exists (
      select 1 from public.erp_memberships m
      where m.workspace_id = id and m.user_id = (select auth.uid())
    )
  )
  with check (
    exists (
      select 1 from public.erp_memberships m
      where m.workspace_id = id and m.user_id = (select auth.uid())
    )
  );

drop policy if exists "Users can read their own membership" on public.erp_memberships;
create policy "Users can read their own membership"
  on public.erp_memberships for select
  using (user_id = (select auth.uid()));

revoke all on table public.erp_memberships from public, anon, authenticated;
revoke all on table public.erp_workspaces from public, anon, authenticated;
revoke all on table public.erp_invites from public, anon, authenticated;

grant select on public.erp_memberships to authenticated;
grant select on public.erp_workspaces to authenticated;
grant update (payload, updated_at) on public.erp_workspaces to authenticated;

create or replace function public.create_erp_workspace(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if exists (select 1 from public.erp_memberships where user_id = v_user_id) then
    raise exception 'This account already belongs to an enterprise.';
  end if;
  if p_name is null or pg_catalog.char_length(pg_catalog.btrim(p_name)) not between 1 and 120 then
    raise exception 'Enterprise name must contain 1 to 120 characters.';
  end if;

  insert into public.erp_workspaces (name, created_by)
  values (pg_catalog.btrim(p_name), v_user_id)
  returning id into v_workspace_id;

  insert into public.erp_memberships (user_id, workspace_id, role)
  values (v_user_id, v_workspace_id, 'owner');

  return v_workspace_id;
end;
$$;

create or replace function public.create_erp_invite(p_code_hash text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid invitation code.';
  end if;

  select workspace_id into v_workspace_id
  from public.erp_memberships
  where user_id = v_user_id and role = 'owner';

  if v_workspace_id is null then
    raise exception 'Only the enterprise owner can create invitations.';
  end if;

  insert into public.erp_invites (workspace_id, code_hash, created_by, expires_at)
  values (v_workspace_id, p_code_hash, v_user_id, pg_catalog.now() + interval '7 days');
end;
$$;

create or replace function public.join_erp_workspace(p_code_hash text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_invite_id uuid;
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if exists (select 1 from public.erp_memberships where user_id = v_user_id) then
    raise exception 'This account already belongs to an enterprise.';
  end if;
  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid invitation code.';
  end if;

  select id, workspace_id into v_invite_id, v_workspace_id
  from public.erp_invites
  where code_hash = p_code_hash and expires_at > pg_catalog.now()
  for update;

  if v_invite_id is null then
    raise exception 'Invitation code is invalid, expired, or already used.';
  end if;

  insert into public.erp_memberships (user_id, workspace_id, role)
  values (v_user_id, v_workspace_id, 'member');

  delete from public.erp_invites where id = v_invite_id;
  return v_workspace_id;
end;
$$;

revoke all on function public.create_erp_workspace(text) from public, anon;
revoke all on function public.create_erp_invite(text) from public, anon;
revoke all on function public.join_erp_workspace(text) from public, anon;
grant execute on function public.create_erp_workspace(text) to authenticated;
grant execute on function public.create_erp_invite(text) to authenticated;
grant execute on function public.join_erp_workspace(text) to authenticated;
