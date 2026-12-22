-- DESTRUCTIVE RESET: this script deletes the existing Nexus ERP company data.
-- Supabase Auth users are preserved; run bootstrap_erp_company for the initial admin.

drop function if exists public.create_erp_workspace(text) cascade;
drop function if exists public.create_erp_invite(text) cascade;
drop function if exists public.join_erp_workspace(text) cascade;
drop function if exists public.create_erp_member_invite(text, text) cascade;
drop function if exists public.validate_erp_member_invite(text, text) cascade;
drop function if exists public.claim_erp_member_invite(text) cascade;
drop function if exists public.get_erp_members() cascade;
drop function if exists public.remove_erp_member(uuid) cascade;
drop function if exists public.update_erp_company_email(text) cascade;
drop function if exists public.bootstrap_erp_company(text, text, text) cascade;

drop table if exists public.erp_member_invites cascade;
drop table if exists public.erp_invites cascade;
drop table if exists public.erp_memberships cascade;
drop table if exists public.erp_workspaces cascade;

create table public.erp_workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 120),
  company_email text not null check (strpos(company_email, '@') > 1),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  created_by uuid not null references auth.users (id) on delete cascade,
  updated_at timestamptz not null default now()
);

create table public.erp_memberships (
  user_id uuid primary key references auth.users (id) on delete cascade,
  workspace_id uuid not null references public.erp_workspaces (id) on delete cascade,
  email text not null,
  role text not null check (role in ('admin', 'member')),
  created_at timestamptz not null default now()
);

create unique index erp_memberships_email_unique on public.erp_memberships (lower(email));

create table public.erp_member_invites (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.erp_workspaces (id) on delete cascade,
  email text not null,
  code_hash text not null unique check (code_hash ~ '^[0-9a-f]{64}$'),
  created_by uuid not null references auth.users (id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

create unique index erp_member_invites_email_unique on public.erp_member_invites (lower(email));

alter table public.erp_workspaces enable row level security;
alter table public.erp_memberships enable row level security;
alter table public.erp_member_invites enable row level security;

create policy "Members can read their workspace"
  on public.erp_workspaces for select
  using (
    exists (
      select 1 from public.erp_memberships m
      where m.workspace_id = id and m.user_id = (select auth.uid())
    )
  );

create policy "Members can update shared company data"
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

create policy "Users can read their own membership"
  on public.erp_memberships for select
  using (user_id = (select auth.uid()));

revoke all on table public.erp_workspaces from public, anon, authenticated;
revoke all on table public.erp_memberships from public, anon, authenticated;
revoke all on table public.erp_member_invites from public, anon, authenticated;

grant select on public.erp_workspaces to authenticated;
grant update (payload, updated_at) on public.erp_workspaces to authenticated;
grant select on public.erp_memberships to authenticated;

create function public.bootstrap_erp_company(
  p_admin_email text,
  p_company_name text,
  p_company_email text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin_id uuid;
  v_admin_email text;
  v_workspace_id uuid;
begin
  if p_admin_email is null or p_company_name is null or p_company_email is null then
    raise exception 'Admin email, company name, and company email are required.';
  end if;
  if pg_catalog.char_length(pg_catalog.btrim(p_company_name)) not between 1 and 120
     or pg_catalog.strpos(p_company_email, '@') <= 1 then
    raise exception 'Company details are invalid.';
  end if;

  select u.id, pg_catalog.lower(u.email)
    into v_admin_id, v_admin_email
  from auth.users u
  where pg_catalog.lower(u.email) = pg_catalog.lower(pg_catalog.btrim(p_admin_email))
  limit 1;

  if v_admin_id is null then
    raise exception 'Create the initial admin Auth user before bootstrapping the company.';
  end if;
  if exists (select 1 from public.erp_memberships where user_id = v_admin_id) then
    raise exception 'This account already belongs to a company.';
  end if;

  insert into public.erp_workspaces (name, company_email, created_by)
  values (
    pg_catalog.btrim(p_company_name),
    pg_catalog.lower(pg_catalog.btrim(p_company_email)),
    v_admin_id
  )
  returning id into v_workspace_id;

  insert into public.erp_memberships (user_id, workspace_id, email, role)
  values (v_admin_id, v_workspace_id, v_admin_email, 'admin');

  return v_workspace_id;
end;
$$;

create function public.validate_erp_member_invite(p_email text, p_code_hash text)
returns boolean
language sql
security definer
set search_path = ''
as $$
  select coalesce(
    p_email is not null
    and p_code_hash ~ '^[0-9a-f]{64}$'
    and exists (
      select 1
      from public.erp_member_invites i
      where pg_catalog.lower(i.email) = pg_catalog.lower(pg_catalog.btrim(p_email))
        and i.code_hash = p_code_hash
        and i.expires_at > pg_catalog.now()
    ),
    false
  );
$$;

create function public.create_erp_member_invite(p_email text, p_code_hash text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_workspace_id uuid;
  v_email text := pg_catalog.lower(pg_catalog.btrim(p_email));
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  select workspace_id into v_workspace_id
  from public.erp_memberships
  where user_id = v_user_id and role = 'admin';
  if v_workspace_id is null then
    raise exception 'Only the company admin can assign member accounts.';
  end if;
  if v_email is null or pg_catalog.char_length(v_email) > 320
     or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+$'
     or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Member email or activation code is invalid.';
  end if;
  if exists (
    select 1 from public.erp_memberships
    where pg_catalog.lower(email) = v_email
  ) then
    raise exception 'This email already belongs to a company member.';
  end if;
  delete from public.erp_member_invites
  where expires_at <= pg_catalog.now();
  if exists (
    select 1 from public.erp_member_invites
    where pg_catalog.lower(email) = v_email and workspace_id <> v_workspace_id
  ) then
    raise exception 'This email already has a pending company invitation.';
  end if;

  delete from public.erp_member_invites
  where workspace_id = v_workspace_id and pg_catalog.lower(email) = v_email;

  insert into public.erp_member_invites (workspace_id, email, code_hash, created_by, expires_at)
  values (v_workspace_id, v_email, p_code_hash, v_user_id, pg_catalog.now() + interval '7 days');
end;
$$;

create function public.claim_erp_member_invite(p_code_hash text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_invite_id uuid;
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'Sign in is required.';
  end if;
  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Activation code is invalid.';
  end if;

  select pg_catalog.lower(email) into v_email
  from auth.users
  where id = v_user_id;

  if v_email is null then
    raise exception 'The signed-in account has no email address.';
  end if;
  if exists (select 1 from public.erp_memberships where user_id = v_user_id) then
    raise exception 'This account already belongs to a company.';
  end if;

  select id, workspace_id into v_invite_id, v_workspace_id
  from public.erp_member_invites
  where pg_catalog.lower(email) = v_email
    and code_hash = p_code_hash
    and expires_at > pg_catalog.now()
  for update;

  if v_invite_id is null then
    raise exception 'The activation code does not match this email, has expired, or was already used.';
  end if;

  insert into public.erp_memberships (user_id, workspace_id, email, role)
  values (v_user_id, v_workspace_id, v_email, 'member');

  delete from public.erp_member_invites where id = v_invite_id;
  return v_workspace_id;
end;
$$;

create function public.get_erp_members()
returns table(member_id uuid, email text, role text, created_at timestamptz)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_workspace_id uuid;
begin
  select workspace_id into v_workspace_id
  from public.erp_memberships
  where user_id = auth.uid() and role = 'admin';
  if v_workspace_id is null then
    raise exception 'Only the company admin can view the member list.';
  end if;

  return query
  select m.user_id, m.email, m.role, m.created_at
  from public.erp_memberships m
  where m.workspace_id = v_workspace_id
  order by case when m.role = 'admin' then 0 else 1 end, m.created_at;
end;
$$;

create function public.remove_erp_member(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_workspace_id uuid;
begin
  select workspace_id into v_workspace_id
  from public.erp_memberships
  where user_id = auth.uid() and role = 'admin';
  if v_workspace_id is null then
    raise exception 'Only the company admin can remove members.';
  end if;
  if p_member_id = auth.uid() then
    raise exception 'The admin cannot remove their own account.';
  end if;

  delete from public.erp_memberships
  where user_id = p_member_id and workspace_id = v_workspace_id and role = 'member';
  if not found then
    raise exception 'Member not found.';
  end if;
end;
$$;

create function public.update_erp_company_email(p_email text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_workspace_id uuid;
  v_email text := pg_catalog.lower(pg_catalog.btrim(p_email));
begin
  select workspace_id into v_workspace_id
  from public.erp_memberships
  where user_id = auth.uid() and role = 'admin';
  if v_workspace_id is null then
    raise exception 'Only the company admin can change the company email.';
  end if;
  if v_email is null or pg_catalog.char_length(v_email) > 320
     or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+$' then
    raise exception 'Company email is invalid.';
  end if;

  update public.erp_workspaces
  set company_email = v_email, updated_at = pg_catalog.now()
  where id = v_workspace_id;
end;
$$;

revoke all on function public.bootstrap_erp_company(text, text, text) from public, anon, authenticated;
revoke all on function public.validate_erp_member_invite(text, text) from public, anon, authenticated;
revoke all on function public.create_erp_member_invite(text, text) from public, anon, authenticated;
revoke all on function public.claim_erp_member_invite(text) from public, anon, authenticated;
revoke all on function public.get_erp_members() from public, anon, authenticated;
revoke all on function public.remove_erp_member(uuid) from public, anon, authenticated;
revoke all on function public.update_erp_company_email(text) from public, anon, authenticated;

grant execute on function public.validate_erp_member_invite(text, text) to anon, authenticated;
grant execute on function public.create_erp_member_invite(text, text) to authenticated;
grant execute on function public.claim_erp_member_invite(text) to authenticated;
grant execute on function public.get_erp_members() to authenticated;
grant execute on function public.remove_erp_member(uuid) to authenticated;
grant execute on function public.update_erp_company_email(text) to authenticated;
