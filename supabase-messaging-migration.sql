create table if not exists public.erp_messages (
  id text primary key check (char_length(id) between 1 and 64),
  workspace_id uuid not null references public.erp_workspaces (id) on delete cascade,
  author text not null check (char_length(author) between 1 and 320),
  content text not null check (char_length(content) between 1 and 4000),
  link text not null default '' check (char_length(link) <= 512),
  ts bigint not null
);

create index if not exists erp_messages_workspace_ts_idx
  on public.erp_messages (workspace_id, ts);

alter table public.erp_messages enable row level security;

drop policy if exists "Workspace members can read messages" on public.erp_messages;
create policy "Workspace members can read messages"
  on public.erp_messages for select to authenticated
  using (
    exists (
      select 1 from public.erp_memberships m
      where m.workspace_id = erp_messages.workspace_id and m.user_id = (select auth.uid())
    )
  );

drop policy if exists "Workspace members can send messages" on public.erp_messages;
create policy "Workspace members can send messages"
  on public.erp_messages for insert to authenticated
  with check (
    exists (
      select 1 from public.erp_memberships m
      where m.workspace_id = erp_messages.workspace_id and m.user_id = (select auth.uid())
    )
    and author = (select auth.jwt() ->> 'email')
  );

revoke all on table public.erp_messages from public, anon, authenticated;
grant select, insert on public.erp_messages to authenticated;
grant all on public.erp_messages to service_role;

do $$
begin
  if exists (select 1 from pg_catalog.pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_catalog.pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'erp_messages'
     ) then
    execute 'alter publication supabase_realtime add table public.erp_messages';
  end if;
end;
$$;
