-- DESTRUCTIVE RESET: this script deletes workspaces, memberships, invitations,
-- and the business data stored in workspace payloads. Supabase Auth users remain.

drop function if exists public.create_erp_workspace(text) cascade;
drop function if exists public.create_erp_workspace(text, text) cascade;
drop function if exists public.create_erp_invite(text) cascade;
drop function if exists public.join_erp_workspace(text) cascade;
drop function if exists public.create_erp_member_invite(text, text) cascade;
drop function if exists public.validate_erp_member_invite(text, text) cascade;
drop function if exists public.claim_erp_member_invite(text) cascade;
drop function if exists public.get_erp_members() cascade;
drop function if exists public.get_erp_setup_status() cascade;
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
  created_by uuid not null unique references auth.users (id) on delete restrict,
  updated_at timestamptz not null default now()
);

create table public.erp_memberships (
  user_id uuid primary key references auth.users (id) on delete cascade,
  workspace_id uuid not null references public.erp_workspaces (id) on delete cascade,
  email text not null,
  role text not null check (role in ('admin', 'member')),
  created_at timestamptz not null default now()
);

create index erp_memberships_workspace_id_idx on public.erp_memberships (workspace_id);
create unique index erp_memberships_email_unique on public.erp_memberships (lower(email));

alter table public.erp_workspaces enable row level security;
alter table public.erp_memberships enable row level security;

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

grant select on public.erp_workspaces to authenticated;
grant update (payload, updated_at) on public.erp_workspaces to authenticated;
grant select on public.erp_memberships to authenticated;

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

revoke all on function public.get_erp_members() from public, anon, authenticated;
revoke all on function public.update_erp_company_email(text) from public, anon, authenticated;

grant execute on function public.get_erp_members() to authenticated;
grant execute on function public.update_erp_company_email(text) to authenticated;
