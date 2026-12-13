-- Bruligram Supabase foundation (PostgreSQL).
-- Run in Supabase SQL Editor. This is a migration scaffold; the current app runtime
-- still uses its bundled SQLite backend until the Supabase adapter is implemented.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text unique not null check (username ~ '^[a-z][a-z0-9_]{2,31}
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
  primary key(chat_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender_id uuid not null references public.profiles(id),
  kind text not null default 'text',
  body text not null default '',
  media_path text,
  reply_to uuid references public.messages(id),
  edited_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_chat_created on public.messages(chat_id,created_at desc);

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
  material text not null,
  backdrop text not null,
  pattern text not null,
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
alter table public.wallets enable row level security;
alter table public.wallet_ledger enable row level security;
alter table public.collectibles enable row level security;
alter table public.collectible_transfers enable row level security;
alter table public.admin_roles enable row level security;
alter table public.account_freezes enable row level security;
alter table public.admin_audit enable row level security;

-- A profile is publicly readable for username discovery; only its owner can edit it.
create policy "profiles readable" on public.profiles for select using (true);
create policy "profiles update own" on public.profiles for update using (auth.uid() = id) with check (auth.uid() = id);

create policy "chat members read own memberships" on public.chat_members for select using (auth.uid() = user_id);
create policy "chats visible to members" on public.chats for select using (
  exists(select 1 from public.chat_members m where m.chat_id = chats.id and m.user_id = auth.uid())
  or (username is not null and kind = 'channel')
);
create policy "messages visible to members" on public.messages for select using (
  exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
);
create policy "members can send messages" on public.messages for insert with check (
  sender_id = auth.uid()
  and exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
  and not exists(select 1 from public.account_freezes f where f.user_id = auth.uid()
                 and (f.expires_at is null or f.expires_at > now()))
);
create policy "wallet own read" on public.wallets for select using (auth.uid() = user_id);
create policy "ledger own read" on public.wallet_ledger for select using (auth.uid() = user_id);
create policy "collectibles visible to owner" on public.collectibles for select using (auth.uid() = owner_id);
create policy "collectible transfer history visible" on public.collectible_transfers for select using (
  auth.uid() = from_user or auth.uid() = to_user
);
create policy "admin roles self read" on public.admin_roles for select using (auth.uid() = user_id);
create policy "freezes self read" on public.account_freezes for select using (auth.uid() = user_id);
create policy "audit admin read" on public.admin_audit for select using (
  exists(select 1 from public.admin_roles r where r.user_id = auth.uid() and r.role in ('owner','admin'))
);

-- No client-side insert/update policies are granted for wallets, ledger, collectibles,
-- admin roles, freezes, or audit. Those operations must be implemented in trusted server code.


-- Create the private `bruligram-media` bucket in Storage. Restrict uploads to each
-- authenticated user's own folder; signed URLs should be used for private chat media.
-- Example Storage policies (apply after creating the bucket):
create policy "media owner upload" on storage.objects for insert to authenticated
with check (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "media owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
),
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
  primary key(chat_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender_id uuid not null references public.profiles(id),
  kind text not null default 'text',
  body text not null default '',
  media_path text,
  reply_to uuid references public.messages(id),
  edited_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_chat_created on public.messages(chat_id,created_at desc);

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
  material text not null,
  backdrop text not null,
  pattern text not null,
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
alter table public.wallets enable row level security;
alter table public.wallet_ledger enable row level security;
alter table public.collectibles enable row level security;
alter table public.collectible_transfers enable row level security;
alter table public.admin_roles enable row level security;
alter table public.account_freezes enable row level security;
alter table public.admin_audit enable row level security;

-- A profile is publicly readable for username discovery; only its owner can edit it.
create policy "profiles readable" on public.profiles for select using (true);
create policy "profiles update own" on public.profiles for update using (auth.uid() = id) with check (auth.uid() = id);

create policy "chat members read own memberships" on public.chat_members for select using (auth.uid() = user_id);
create policy "chats visible to members" on public.chats for select using (
  exists(select 1 from public.chat_members m where m.chat_id = chats.id and m.user_id = auth.uid())
  or (username is not null and kind = 'channel')
);
create policy "messages visible to members" on public.messages for select using (
  exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
);
create policy "members can send messages" on public.messages for insert with check (
  sender_id = auth.uid()
  and exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
  and not exists(select 1 from public.account_freezes f where f.user_id = auth.uid()
                 and (f.expires_at is null or f.expires_at > now()))
);
create policy "wallet own read" on public.wallets for select using (auth.uid() = user_id);
create policy "ledger own read" on public.wallet_ledger for select using (auth.uid() = user_id);
create policy "collectibles visible to owner" on public.collectibles for select using (auth.uid() = owner_id);
create policy "collectible transfer history visible" on public.collectible_transfers for select using (
  auth.uid() = from_user or auth.uid() = to_user
);
create policy "admin roles self read" on public.admin_roles for select using (auth.uid() = user_id);
create policy "freezes self read" on public.account_freezes for select using (auth.uid() = user_id);
create policy "audit admin read" on public.admin_audit for select using (
  exists(select 1 from public.admin_roles r where r.user_id = auth.uid() and r.role in ('owner','admin'))
);

-- No client-side insert/update policies are granted for wallets, ledger, collectibles,
-- admin roles, freezes, or audit. Those operations must be implemented in trusted server code.


-- Create the private `bruligram-media` bucket in Storage. Restrict uploads to each
-- authenticated user's own folder; signed URLs should be used for private chat media.
-- Example Storage policies (apply after creating the bucket):
create policy "media owner upload" on storage.objects for insert to authenticated
with check (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "media owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
),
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
  primary key(chat_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender_id uuid not null references public.profiles(id),
  kind text not null default 'text',
  body text not null default '',
  media_path text,
  reply_to uuid references public.messages(id),
  edited_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_chat_created on public.messages(chat_id,created_at desc);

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
  material text not null,
  backdrop text not null,
  pattern text not null,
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
alter table public.wallets enable row level security;
alter table public.wallet_ledger enable row level security;
alter table public.collectibles enable row level security;
alter table public.collectible_transfers enable row level security;
alter table public.admin_roles enable row level security;
alter table public.account_freezes enable row level security;
alter table public.admin_audit enable row level security;

-- A profile is publicly readable for username discovery; only its owner can edit it.
create policy "profiles readable" on public.profiles for select using (true);
create policy "profiles update own" on public.profiles for update using (auth.uid() = id) with check (auth.uid() = id);

create policy "chat members read own memberships" on public.chat_members for select using (auth.uid() = user_id);
create policy "chats visible to members" on public.chats for select using (
  exists(select 1 from public.chat_members m where m.chat_id = chats.id and m.user_id = auth.uid())
  or (username is not null and kind = 'channel')
);
create policy "messages visible to members" on public.messages for select using (
  exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
);
create policy "members can send messages" on public.messages for insert with check (
  sender_id = auth.uid()
  and exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
  and not exists(select 1 from public.account_freezes f where f.user_id = auth.uid()
                 and (f.expires_at is null or f.expires_at > now()))
);
create policy "wallet own read" on public.wallets for select using (auth.uid() = user_id);
create policy "ledger own read" on public.wallet_ledger for select using (auth.uid() = user_id);
create policy "collectibles visible to owner" on public.collectibles for select using (auth.uid() = owner_id);
create policy "collectible transfer history visible" on public.collectible_transfers for select using (
  auth.uid() = from_user or auth.uid() = to_user
);
create policy "admin roles self read" on public.admin_roles for select using (auth.uid() = user_id);
create policy "freezes self read" on public.account_freezes for select using (auth.uid() = user_id);
create policy "audit admin read" on public.admin_audit for select using (
  exists(select 1 from public.admin_roles r where r.user_id = auth.uid() and r.role in ('owner','admin'))
);

-- No client-side insert/update policies are granted for wallets, ledger, collectibles,
-- admin roles, freezes, or audit. Those operations must be implemented in trusted server code.


-- Create the private `bruligram-media` bucket in Storage. Restrict uploads to each
-- authenticated user's own folder; signed URLs should be used for private chat media.
-- Example Storage policies (apply after creating the bucket):
create policy "media owner upload" on storage.objects for insert to authenticated
with check (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "media owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
),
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
  primary key(chat_id,user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid not null references public.chats(id) on delete cascade,
  sender_id uuid not null references public.profiles(id),
  kind text not null default 'text',
  body text not null default '',
  media_path text,
  reply_to uuid references public.messages(id),
  edited_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_chat_created on public.messages(chat_id,created_at desc);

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
  material text not null,
  backdrop text not null,
  pattern text not null,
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
alter table public.wallets enable row level security;
alter table public.wallet_ledger enable row level security;
alter table public.collectibles enable row level security;
alter table public.collectible_transfers enable row level security;
alter table public.admin_roles enable row level security;
alter table public.account_freezes enable row level security;
alter table public.admin_audit enable row level security;

-- A profile is publicly readable for username discovery; only its owner can edit it.
create policy "profiles readable" on public.profiles for select using (true);
create policy "profiles update own" on public.profiles for update using (auth.uid() = id) with check (auth.uid() = id);

create policy "chat members read own memberships" on public.chat_members for select using (auth.uid() = user_id);
create policy "chats visible to members" on public.chats for select using (
  exists(select 1 from public.chat_members m where m.chat_id = chats.id and m.user_id = auth.uid())
  or (username is not null and kind = 'channel')
);
create policy "messages visible to members" on public.messages for select using (
  exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
);
create policy "members can send messages" on public.messages for insert with check (
  sender_id = auth.uid()
  and exists(select 1 from public.chat_members m where m.chat_id = messages.chat_id and m.user_id = auth.uid())
  and not exists(select 1 from public.account_freezes f where f.user_id = auth.uid()
                 and (f.expires_at is null or f.expires_at > now()))
);
create policy "wallet own read" on public.wallets for select using (auth.uid() = user_id);
create policy "ledger own read" on public.wallet_ledger for select using (auth.uid() = user_id);
create policy "collectibles visible to owner" on public.collectibles for select using (auth.uid() = owner_id);
create policy "collectible transfer history visible" on public.collectible_transfers for select using (
  auth.uid() = from_user or auth.uid() = to_user
);
create policy "admin roles self read" on public.admin_roles for select using (auth.uid() = user_id);
create policy "freezes self read" on public.account_freezes for select using (auth.uid() = user_id);
create policy "audit admin read" on public.admin_audit for select using (
  exists(select 1 from public.admin_roles r where r.user_id = auth.uid() and r.role in ('owner','admin'))
);

-- No client-side insert/update policies are granted for wallets, ledger, collectibles,
-- admin roles, freezes, or audit. Those operations must be implemented in trusted server code.


-- Create the private `bruligram-media` bucket in Storage. Restrict uploads to each
-- authenticated user's own folder; signed URLs should be used for private chat media.
-- Example Storage policies (apply after creating the bucket):
create policy "media owner upload" on storage.objects for insert to authenticated
with check (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "media owner delete" on storage.objects for delete to authenticated
using (bucket_id = 'bruligram-media' and (storage.foldername(name))[1] = auth.uid()::text);
