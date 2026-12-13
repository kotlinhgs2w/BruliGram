-- BruliGram PostgreSQL foundation.
-- IMPORTANT: server.py still uses SQLite for application data. This schema alone
-- does not migrate the runtime; do not treat deployment as production-ready yet.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique check (username ~ '^[a-z][a-z0-9_]{2,31}$'),
  display_name text not null default '',
  bio text not null default '',
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.chats (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('private','group','channel')),
  title text not null default '',
  about text not null default '',
  username text unique,
  owner_id uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create table if not exists public.chat_members (
  chat_id uuid not null references public.chats(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  joined_at timestamptz not null default now(),
  last_read_at timestamptz,
  primary key (chat_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender_id uuid not null references public.profiles(id),
  kind text not null default 'text',
  body text not null default '',
  media_path text,
  reply_to uuid references public.messages(id) on delete set null,
  edited_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_chat_created on public.messages(chat_id,created_at desc);

create table if not exists public.message_reactions (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  emoji text not null,
  created_at timestamptz not null default now(),
  primary key(message_id,user_id,emoji)
);

create table if not exists public.stories (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  media_path text not null,
  caption text not null default '',
  expires_at timestamptz not null default (now() + interval '24 hours'),
  created_at timestamptz not null default now()
);

create table if not exists public.wallets (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  balance bigint not null default 0 check (balance >= 0)
);
create table if not exists public.wallet_ledger (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id),
  delta bigint not null check (delta <> 0),
  reason text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.collectibles (
  id uuid primary key default gen_random_uuid(),
  serial bigint generated always as identity unique,
  owner_id uuid not null references public.profiles(id),
  base_model text not null,
  material text not null default '',
  backdrop text not null default '',
  pattern text not null default '',
  rarity text not null check (rarity in ('Common','Uncommon','Rare','Epic','Legendary','Mythic','Black Edition')),
  traits jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create table if not exists public.collectible_transfers (
  id uuid primary key default gen_random_uuid(),
  collectible_id uuid not null references public.collectibles(id),
  from_user uuid references public.profiles(id),
  to_user uuid not null references public.profiles(id),
  price_bruli bigint check (price_bruli is null or price_bruli >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.admin_roles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  role text not null check (role in ('owner','admin','moderator')),
  created_at timestamptz not null default now()
);
create table if not exists public.account_freezes (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  reason text not null,
  expires_at timestamptz,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);
create table if not exists public.admin_audit (
  id bigint generated always as identity primary key,
  actor uuid not null references public.profiles(id),
  action text not null,
  target uuid references public.profiles(id),
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.chats enable row level security;
alter table public.chat_members enable row level security;
alter table public.messages enable row level security;
alter table public.message_reactions enable row level security;
alter table public.stories enable row level security;
alter table public.wallets enable row level security;
alter table public.wallet_ledger enable row level security;
alter table public.collectibles enable row level security;
alter table public.collectible_transfers enable row level security;
alter table public.admin_roles enable row level security;
alter table public.account_freezes enable row level security;
alter table public.admin_audit enable row level security;

drop policy if exists "profiles readable" on public.profiles;
create policy "profiles readable" on public.profiles for select to authenticated using (true);
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

drop policy if exists "members read own memberships" on public.chat_members;
create policy "members read own memberships" on public.chat_members for select to authenticated using (auth.uid() = user_id);
drop policy if exists "chats visible to members" on public.chats;
create policy "chats visible to members" on public.chats for select to authenticated using (
  exists (select 1 from public.chat_members m where m.chat_id = chats.id and m.user_id = auth.uid())
  or (username is not null and kind = 'channel')
);
drop policy if exists "messages visible to members" on public.messages;
create policy "messages visible to members" on public.messages for select to authenticated using (
  exists (select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
);
drop policy if exists "members can send messages" on public.messages;
create policy "members can send messages" on public.messages for insert to authenticated with check (
  sender_id = auth.uid()
  and exists (select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
  and not exists (select 1 from public.account_freezes f where f.user_id = auth.uid()
                  and (f.expires_at is null or f.expires_at > now()))
);
drop policy if exists "reactions visible to chat members" on public.message_reactions;
create policy "reactions visible to chat members" on public.message_reactions for select to authenticated using (
  exists (select 1 from public.messages msg join public.chat_members m on m.chat_id=msg.chat_id
          where msg.id=message_reactions.message_id and m.user_id=auth.uid())
);
drop policy if exists "stories readable" on public.stories;
create policy "stories readable" on public.stories for select to authenticated using (expires_at > now());
drop policy if exists "stories owner manage" on public.stories;
create policy "stories owner manage" on public.stories for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);

drop policy if exists "wallet own read" on public.wallets;
create policy "wallet own read" on public.wallets for select to authenticated using (auth.uid()=user_id);
drop policy if exists "ledger own read" on public.wallet_ledger;
create policy "ledger own read" on public.wallet_ledger for select to authenticated using (auth.uid()=user_id);
drop policy if exists "collectibles visible to owner" on public.collectibles;
create policy "collectibles visible to owner" on public.collectibles for select to authenticated using (auth.uid()=owner_id);
drop policy if exists "collectible transfer history visible" on public.collectible_transfers;
create policy "collectible transfer history visible" on public.collectible_transfers for select to authenticated using (auth.uid()=from_user or auth.uid()=to_user);
drop policy if exists "admin roles self read" on public.admin_roles;
create policy "admin roles self read" on public.admin_roles for select to authenticated using (auth.uid()=user_id);
drop policy if exists "freezes self read" on public.account_freezes;
create policy "freezes self read" on public.account_freezes for select to authenticated using (auth.uid()=user_id);
drop policy if exists "audit admin read" on public.admin_audit;
create policy "audit admin read" on public.admin_audit for select to authenticated using (
  exists (select 1 from public.admin_roles r where r.user_id=auth.uid() and r.role in ('owner','admin'))
);

-- Create a private Storage bucket named bruligram-media in the Supabase dashboard.
-- Upload/delete policies scope each user's folder to their auth UUID.
drop policy if exists "media owner upload" on storage.objects;
create policy "media owner upload" on storage.objects for insert to authenticated
with check (bucket_id='bruligram-media' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "media owner delete" on storage.objects;
create policy "media owner delete" on storage.objects for delete to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=auth.uid()::text);
