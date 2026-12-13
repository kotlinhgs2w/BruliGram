-- Native Kotlin client access layer. Run after 20261213000100_bruligram_runtime.sql.
create unique index if not exists bruli_one_saved_chat_per_user
on public.chats(owner) where type='saved';

-- All writes are authenticated and scoped to the Supabase Auth identity.
create or replace function public.current_bruli_user_id()
returns bigint language sql stable security definer
set search_path = public
as $$
  select id from public.users where supabase_uid = auth.uid() limit 1
$$;

create or replace function public.is_bruli_admin()
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.admin_roles
    where user_id = public.current_bruli_user_id()
      and role in ('owner','admin','moderator')
  )
$$;

create or replace function public.is_chat_member(p_chat_id bigint)
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.members
    where chat_id = p_chat_id and user_id = public.current_bruli_user_id()
  )
$$;

create or replace function public.is_chat_admin(p_chat_id bigint)
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.chats c
    left join public.members m on m.chat_id = c.id and m.user_id = public.current_bruli_user_id()
    where c.id = p_chat_id
      and (c.owner = public.current_bruli_user_id() or m.role in ('owner','admin'))
  )
$$;

create or replace function public.handle_bruligram_auth_user()
returns trigger language plpgsql security definer
set search_path = public
as $$
declare
  v_login text;
  v_name text;
  v_user_id bigint;
begin
  v_login := lower(coalesce(new.raw_user_meta_data ->> 'login', split_part(coalesce(new.email,''), '@', 1)));
  if v_login !~ '^[a-z][a-z0-9_]{2,31}$' then
    if tg_op='INSERT' and new.raw_user_meta_data ? 'login' then
      raise exception 'Username должен начинаться с латинской буквы и содержать 3–32 символа';
    end if;
    v_login := 'user_' || substr(replace(new.id::text, '-', ''), 1, 12);
  end if;
  if exists (select 1 from public.users where login = v_login and supabase_uid is distinct from new.id) then
    if tg_op='INSERT' and new.raw_user_meta_data ? 'login' then
      raise exception 'Этот username уже занят';
    end if;
    v_login := left(v_login, 22) || '_' || substr(replace(new.id::text, '-', ''), 1, 8);
  end if;
  v_name := left(coalesce(nullif(new.raw_user_meta_data ->> 'name',''), v_login), 64);
  insert into public.users(login, name, email, supabase_uid, stars, created, last_seen)
  values(v_login, v_name, new.email, new.id, 5000, extract(epoch from now())::bigint, extract(epoch from now())::bigint)
  on conflict (supabase_uid) do update set email = excluded.email
  returning id into v_user_id;

  -- The first account created after setup becomes the initial Owner.
  perform pg_advisory_xact_lock(734921);
  if not exists (select 1 from public.admin_roles) then
    insert into public.admin_roles(user_id,role,created,created_by)
    values(v_user_id,'owner',extract(epoch from now())::bigint,null)
    on conflict (user_id) do nothing;
  end if;
  insert into public.chats(type,title,owner,created)
  values('saved','Избранное',v_user_id,extract(epoch from now())::bigint)
  on conflict (owner) where type='saved' do nothing;
  insert into public.members(chat_id,user_id,role)
  select c.id,v_user_id,'owner' from public.chats c
  where c.type='saved' and c.owner=v_user_id
    and not exists(select 1 from public.members m where m.chat_id=c.id and m.user_id=v_user_id);
  return new;
end
$$;

drop trigger if exists bruligram_auth_user_created on auth.users;
create trigger bruligram_auth_user_created
after insert on auth.users
for each row execute function public.handle_bruligram_auth_user();

drop trigger if exists bruligram_auth_user_updated on auth.users;
create trigger bruligram_auth_user_updated
after update of email, raw_user_meta_data on auth.users
for each row execute function public.handle_bruligram_auth_user();

-- Sync accounts registered before this migration, oldest first (initial owner bootstrap).
do $sync$
declare v_auth_user auth.users%rowtype;
begin
  for v_auth_user in select * from auth.users order by created_at loop
    update auth.users set email=v_auth_user.email where id=v_auth_user.id;
  end loop;
end
$sync$;

-- Backfill saved-message chats for existing profiles.
insert into public.chats(type,title,owner,created)
select 'saved','Избранное',u.id,extract(epoch from now())::bigint
from public.users u
where not exists(select 1 from public.chats c where c.type='saved' and c.owner=u.id)
on conflict (owner) where type='saved' do nothing;

insert into public.members(chat_id,user_id,role)
select c.id,c.owner,'owner' from public.chats c
where c.type='saved'
  and not exists(select 1 from public.members m where m.chat_id=c.id and m.user_id=c.owner);

-- If an Auth account/profile already existed before this migration, bootstrap its owner role.
insert into public.admin_roles(user_id,role,created,created_by)
select u.id,'owner',extract(epoch from now())::bigint,null
from public.users u
where not exists(select 1 from public.admin_roles)
order by u.created
limit 1
on conflict (user_id) do nothing;

create or replace function public.open_private_chat(p_other_user_id bigint)
returns bigint language plpgsql security definer
set search_path = public
as $$
declare
  v_me bigint := public.current_bruli_user_id();
  v_chat_id bigint;
  v_title text;
begin
  if v_me is null then raise exception 'Профиль не найден'; end if;
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_other_user_id = v_me or not exists(select 1 from public.users where id=p_other_user_id) then
    raise exception 'Пользователь не найден';
  end if;
  select c.id into v_chat_id
  from public.chats c
  where c.type='private'
    and exists(select 1 from public.members a where a.chat_id=c.id and a.user_id=v_me)
    and exists(select 1 from public.members b where b.chat_id=c.id and b.user_id=p_other_user_id)
  limit 1;
  if v_chat_id is not null then return v_chat_id; end if;
  select name into v_title from public.users where id=p_other_user_id;
  insert into public.chats(type,title,owner,created)
  values('private', coalesce(v_title,''), v_me, extract(epoch from now())::bigint)
  returning id into v_chat_id;
  insert into public.members(chat_id,user_id,role) values
    (v_chat_id,v_me,'owner'),(v_chat_id,p_other_user_id,'member');
  return v_chat_id;
end
$$;

create or replace function public.buy_gift(p_gift_id bigint)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_buyer bigint := public.current_bruli_user_id();
  v_seller bigint;
  v_price bigint;
begin
  if v_buyer is null then raise exception 'Профиль не найден'; end if;
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner, price into v_seller, v_price
  from public.gifts where id=p_gift_id for update;
  if not found or v_price is null or v_price <= 0 then raise exception 'Лот уже недоступен'; end if;
  if v_seller = v_buyer then raise exception 'Нельзя купить собственный NFT'; end if;
  update public.users set stars=stars-v_price where id=v_buyer and stars>=v_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  update public.users set stars=stars+v_price where id=v_seller;
  update public.gifts set owner=v_buyer, price=0, pinned=0 where id=p_gift_id;
  insert into public.tx(user_id,delta,reason,created) values
    (v_buyer,-v_price,'Покупка NFT #'||p_gift_id,extract(epoch from now())::bigint),
    (v_seller,v_price,'Продажа NFT #'||p_gift_id,extract(epoch from now())::bigint);
  insert into public.gift_history(gift_id,from_user,to_user,action,price,created)
  values(p_gift_id,v_seller,v_buyer,'market_sale',v_price,extract(epoch from now())::bigint);
end
$$;

create or replace function public.claim_daily_bruli()
returns bigint language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
  v_now bigint := extract(epoch from now())::bigint;
  v_last bigint;
begin
  select last_daily into v_last from public.users where id=v_user for update;
  if v_user is null then raise exception 'Профиль не найден'; end if;
  if coalesce(v_last,0) > v_now - 86400 then raise exception 'Ежедневный бонус уже получен'; end if;
  update public.users set stars=stars+500,last_daily=v_now where id=v_user;
  insert into public.tx(user_id,delta,reason,created) values(v_user,500,'Ежедневный бонус',v_now);
  return 500;
end
$$;

-- Supabase Data API permissions.
grant usage on schema public to authenticated;
grant select on public.users, public.chats, public.members, public.messages,
  public.scheduled, public.hidden, public.reactions, public.votes, public.files,
  public.folders, public.gifts, public.names, public.stories, public.story_views,
  public.blocks, public.tx, public.gift_history, public.user_badges,
  public.admin_roles, public.freezes, public.audit_log to authenticated;
grant insert on public.chats, public.members, public.messages, public.scheduled,
  public.hidden, public.reactions, public.votes, public.files, public.folders,
  public.stories, public.story_views, public.blocks to authenticated;
grant update(title,about,avatar,username) on public.chats to authenticated;
grant update(role,pinned,muted,archived,last_read) on public.members to authenticated;
grant update(text,edited,pinned) on public.messages to authenticated;
grant update(name,bio,avatar) on public.users to authenticated;
grant update(pinned,hidden) on public.gifts to authenticated;
grant delete on public.messages, public.hidden, public.reactions, public.votes,
  public.folders, public.stories, public.story_views, public.blocks to authenticated;
grant usage, select on all sequences in schema public to authenticated;

revoke all on function public.current_bruli_user_id() from public;
revoke all on function public.is_bruli_admin() from public;
revoke all on function public.is_chat_member(bigint) from public;
revoke all on function public.is_chat_admin(bigint) from public;
revoke all on function public.open_private_chat(bigint) from public;
revoke all on function public.buy_gift(bigint) from public;
revoke all on function public.claim_daily_bruli() from public;
grant execute on function public.current_bruli_user_id() to authenticated;
grant execute on function public.is_bruli_admin() to authenticated;
grant execute on function public.is_chat_member(bigint) to authenticated;
grant execute on function public.is_chat_admin(bigint) to authenticated;
grant execute on function public.open_private_chat(bigint) to authenticated;
grant execute on function public.buy_gift(bigint) to authenticated;
grant execute on function public.claim_daily_bruli() to authenticated;

-- Profile visibility is public to signed-in users; only safe profile fields are writable.
drop policy if exists bruli_users_read on public.users;
create policy bruli_users_read on public.users for select to authenticated using (true);
drop policy if exists bruli_users_update_self on public.users;
create policy bruli_users_update_self on public.users for update to authenticated
using (supabase_uid=auth.uid()) with check (supabase_uid=auth.uid());

drop policy if exists bruli_chats_read on public.chats;
create policy bruli_chats_read on public.chats for select to authenticated
using (public.is_chat_member(id) or (type='channel' and username is not null));
drop policy if exists bruli_chats_create on public.chats;
create policy bruli_chats_create on public.chats for insert to authenticated
with check (owner=public.current_bruli_user_id());
drop policy if exists bruli_chats_update on public.chats;
create policy bruli_chats_update on public.chats for update to authenticated
using (public.is_chat_admin(id)) with check (public.is_chat_admin(id));

drop policy if exists bruli_members_read on public.members;
create policy bruli_members_read on public.members for select to authenticated
using (user_id=public.current_bruli_user_id() or public.is_chat_member(chat_id));
drop policy if exists bruli_members_insert on public.members;
create policy bruli_members_insert on public.members for insert to authenticated
with check (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id));
drop policy if exists bruli_members_update on public.members;
create policy bruli_members_update on public.members for update to authenticated
using (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id))
with check (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id));
drop policy if exists bruli_members_delete on public.members;
create policy bruli_members_delete on public.members for delete to authenticated
using (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id));

drop policy if exists bruli_messages_read on public.messages;
create policy bruli_messages_read on public.messages for select to authenticated
using (public.is_chat_member(chat_id) and not exists(
  select 1 from public.hidden h where h.message_id=id and h.user_id=public.current_bruli_user_id()
));
drop policy if exists bruli_messages_insert on public.messages;
create policy bruli_messages_insert on public.messages for insert to authenticated
with check (sender=public.current_bruli_user_id() and public.is_chat_member(chat_id)
  and (not exists(select 1 from public.chats c where c.id=chat_id and c.type='channel')
       or public.is_chat_admin(chat_id)));
drop policy if exists bruli_messages_update on public.messages;
create policy bruli_messages_update on public.messages for update to authenticated
using (sender=public.current_bruli_user_id() or public.is_chat_admin(chat_id))
with check (sender=public.current_bruli_user_id() or public.is_chat_admin(chat_id));
drop policy if exists bruli_messages_delete on public.messages;
create policy bruli_messages_delete on public.messages for delete to authenticated
using (sender=public.current_bruli_user_id() or public.is_chat_admin(chat_id));

drop policy if exists bruli_scheduled_access on public.scheduled;
create policy bruli_scheduled_access on public.scheduled for all to authenticated
using (sender=public.current_bruli_user_id() and public.is_chat_member(chat_id))
with check (sender=public.current_bruli_user_id() and public.is_chat_member(chat_id));
drop policy if exists bruli_hidden_access on public.hidden;
create policy bruli_hidden_access on public.hidden for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_reactions_access on public.reactions;
create policy bruli_reactions_access on public.reactions for all to authenticated
using (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)))
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
drop policy if exists bruli_votes_access on public.votes;
create policy bruli_votes_access on public.votes for all to authenticated
using (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)))
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));

drop policy if exists bruli_files_read on public.files;
create policy bruli_files_read on public.files for select to authenticated
using (owner=public.current_bruli_user_id() or exists(
  select 1 from public.messages m where m.file_id=id and public.is_chat_member(m.chat_id)
));
drop policy if exists bruli_files_insert on public.files;
create policy bruli_files_insert on public.files for insert to authenticated
with check (owner=public.current_bruli_user_id());
drop policy if exists bruli_files_delete on public.files;
create policy bruli_files_delete on public.files for delete to authenticated
using (owner=public.current_bruli_user_id());

drop policy if exists bruli_folders_access on public.folders;
create policy bruli_folders_access on public.folders for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());

drop policy if exists bruli_gifts_read on public.gifts;
create policy bruli_gifts_read on public.gifts for select to authenticated using (true);
drop policy if exists bruli_gifts_update_self on public.gifts;
create policy bruli_gifts_update_self on public.gifts for update to authenticated
using (owner=public.current_bruli_user_id()) with check (owner=public.current_bruli_user_id());
drop policy if exists bruli_gifts_insert_admin on public.gifts;
create policy bruli_gifts_insert_admin on public.gifts for insert to authenticated
with check (public.is_bruli_admin());

drop policy if exists bruli_names_read on public.names;
create policy bruli_names_read on public.names for select to authenticated using (true);
drop policy if exists bruli_stories_read on public.stories;
create policy bruli_stories_read on public.stories for select to authenticated using (true);
drop policy if exists bruli_stories_insert on public.stories;
create policy bruli_stories_insert on public.stories for insert to authenticated
with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_stories_update on public.stories;
create policy bruli_stories_update on public.stories for update to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_stories_delete on public.stories;
create policy bruli_stories_delete on public.stories for delete to authenticated
using (user_id=public.current_bruli_user_id());

drop policy if exists bruli_story_views_access on public.story_views;
create policy bruli_story_views_access on public.story_views for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_blocks_access on public.blocks;
create policy bruli_blocks_access on public.blocks for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());

drop policy if exists bruli_tx_read on public.tx;
create policy bruli_tx_read on public.tx for select to authenticated
using (user_id=public.current_bruli_user_id());
drop policy if exists bruli_gift_history_read on public.gift_history;
create policy bruli_gift_history_read on public.gift_history for select to authenticated
using (from_user=public.current_bruli_user_id() or to_user=public.current_bruli_user_id()
  or exists(select 1 from public.gifts g where g.id=gift_id and g.owner=public.current_bruli_user_id()));
drop policy if exists bruli_badges_read on public.user_badges;
create policy bruli_badges_read on public.user_badges for select to authenticated using (true);
drop policy if exists bruli_admin_roles_read on public.admin_roles;
create policy bruli_admin_roles_read on public.admin_roles for select to authenticated
using (user_id=public.current_bruli_user_id() or public.is_bruli_admin());
drop policy if exists bruli_freezes_read on public.freezes;
create policy bruli_freezes_read on public.freezes for select to authenticated
using (user_id=public.current_bruli_user_id() or public.is_bruli_admin());
drop policy if exists bruli_audit_read on public.audit_log;
create policy bruli_audit_read on public.audit_log for select to authenticated
using (public.is_bruli_admin());

-- A private media bucket; object names begin with the numeric owner ID.
insert into storage.buckets(id,name,public,file_size_limit)
values('bruligram-media','bruligram-media',false,26214400)
on conflict (id) do update set public=false,file_size_limit=26214400;

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);
drop policy if exists bruli_storage_insert on storage.objects;
create policy bruli_storage_insert on storage.objects for insert to authenticated
with check (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);
drop policy if exists bruli_storage_update on storage.objects;
create policy bruli_storage_update on storage.objects for update to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text)
with check (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);
drop policy if exists bruli_storage_delete on storage.objects;
create policy bruli_storage_delete on storage.objects for delete to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);

-- SQLite allows regular non-collectible gifts to have no serial number.
alter table public.gifts alter column serial drop not null;

do $migrate$
begin
  if not exists (select 1 from pg_constraint where conname='messages_file_id_fkey' and conrelid='public.messages'::regclass) then
    alter table public.messages add constraint messages_file_id_fkey
      foreign key(file_id) references public.files(id) on delete set null;
  end if;
  if not exists (select 1 from pg_constraint where conname='messages_reply_to_fkey' and conrelid='public.messages'::regclass) then
    alter table public.messages add constraint messages_reply_to_fkey
      foreign key(reply_to) references public.messages(id) on delete set null;
  end if;
end
$migrate$;

-- The official shop catalogue is data, not a client-controlled price list.
create table if not exists public.gift_catalog (
  kind text primary key,
  title text not null,
  base_price bigint not null,
  supply bigint not null,
  convert_value bigint not null,
  nft_price bigint not null,
  model integer not null,
  backdrop integer not null,
  symbol integer not null
);
insert into public.gift_catalog(kind,title,base_price,supply,convert_value,nft_price,model,backdrop,symbol)
select kind,title,base_price,supply,convert_value,greatest(100,base_price*2),
       (ordinal-1)%5,((ordinal-1)*7+3)%30,((ordinal-1)*11+5)%30
from (values
 (1,'star','Звёздный коллекционер',50,100000,40),
 (2,'heart','Алмазное сердце',75,50000,60),
 (3,'cake','Хрустальный гриб',100,30000,80),
 (4,'potion','Изумрудный дух',150,15000,120),
 (5,'rocket','Рубиновая комета',250,8000,200),
 (6,'lantern','Мистический фонарь',300,6000,240),
 (7,'cat','Космический кот',500,3000,400),
 (8,'crystal','Кристальный дракон',750,2000,600),
 (9,'planet','Космическая черепаха',1000,1000,800),
 (10,'crown','Ониксовая корона',2500,500,2000),
 (11,'fox','Неоновая лиса',650,3000,500),
 (12,'knight','Пиксельный рыцарь',900,2000,700),
 (13,'bear','Бархатный медведь',550,3500,420),
 (14,'owl','Золотая сова',600,2500,460),
 (15,'robot','Ледяной робот',700,2200,520),
 (16,'clover','Счастливый клевер',300,6000,220),
 (17,'raven','Полуночный ворон',620,2500,480),
 (18,'prince','Солнечный принц',850,1500,650),
 (19,'mask','Королевская маска',750,1800,580),
 (20,'whale','Сапфировый кит',700,2000,520),
 (21,'bunny','Кибер-кролик',480,4000,360),
 (22,'guardian','Лунный страж',800,1600,610),
 (23,'compass','Золотой компас',500,3200,380),
 (24,'panther','Теневая пантера',780,1700,600),
 (25,'phoenix','Рубиновый феникс',950,1200,740),
 (26,'butterfly','Аврора-бабочка',450,4500,330),
 (27,'elephant','Мраморный слон',720,1800,540),
 (28,'ghost','Неоновый призрак',520,3600,390),
 (29,'mushroom','Бархатный гриб',400,5000,300),
 (30,'bruli_dragon','Брюли-дракон',680,2100,510)
) as seed(ordinal,kind,title,base_price,supply,convert_value)
on conflict(kind) do update set title=excluded.title,base_price=excluded.base_price,
 supply=excluded.supply,convert_value=excluded.convert_value,nft_price=excluded.nft_price,
 model=excluded.model,backdrop=excluded.backdrop,symbol=excluded.symbol;

grant select on public.gift_catalog to authenticated;
alter table public.gift_catalog enable row level security;
drop policy if exists bruli_gift_catalog_read on public.gift_catalog;
create policy bruli_gift_catalog_read on public.gift_catalog for select to authenticated using (true);

create or replace function public.purchase_official_nft(p_kind text)
returns bigint language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
  v_offer public.gift_catalog%rowtype;
  v_count bigint;
  v_serial bigint;
  v_id bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select * into v_offer from public.gift_catalog where kind=p_kind;
  if not found then raise exception 'Нет такого предложения'; end if;
  select count(*) into v_count from public.gifts where kind=p_kind;
  if v_count >= v_offer.supply then raise exception 'Тираж исчерпан'; end if;
  update public.users set stars=stars-v_offer.nft_price where id=v_user and stars>=v_offer.nft_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  select coalesce(max(serial),0)+1 into v_serial from public.gifts where kind=p_kind;
  insert into public.gifts(kind,owner,sender,serial,model,backdrop,symbol,created,rarity)
  values(p_kind,v_user,null,v_serial,v_offer.model,v_offer.backdrop,v_offer.symbol,
         extract(epoch from now())::bigint,'Common') returning id into v_id;
  insert into public.tx(user_id,delta,reason,created)
  values(v_user,-v_offer.nft_price,'Официальный NFT «'||v_offer.title||'»',extract(epoch from now())::bigint);
  insert into public.gift_history(gift_id,from_user,to_user,action,price,created)
  values(v_id,null,v_user,'official_purchase',v_offer.nft_price,extract(epoch from now())::bigint);
  return v_id;
end
$$;

create or replace function public.list_gift_for_sale(p_gift_id bigint,p_price bigint)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_price is not null and (p_price < 1 or p_price > 1000000000) then raise exception 'Неверная цена'; end if;
  update public.gifts set price=p_price
  where id=p_gift_id and owner=v_user and serial is not null;
  if not found then raise exception 'Можно выставить только собственный коллекционный NFT'; end if;
end
$$;

create or replace function public.transfer_gift(p_gift_id bigint,p_target_user_id bigint)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
  v_old_owner bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner into v_old_owner from public.gifts
  where id=p_gift_id and owner=v_user and serial is not null for update;
  if not found then raise exception 'Можно передать только собственный коллекционный NFT'; end if;
  if p_target_user_id=v_user or not exists(select 1 from public.users where id=p_target_user_id) then
    raise exception 'Неверный получатель';
  end if;
  update public.users set wear=null where wear=p_gift_id;
  update public.gifts set owner=p_target_user_id,sender=v_user,price=null,pinned=0,hidden=0,anonymous=0,note=''
  where id=p_gift_id;
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(p_gift_id,v_old_owner,p_target_user_id,'transfer',extract(epoch from now())::bigint);
end
$$;

create or replace function public.set_gift_flag(p_gift_id bigint,p_flag text,p_enabled boolean)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_flag='pinned' then
    update public.gifts set pinned=case when p_enabled then 1 else 0 end,
      hidden=case when p_enabled then 0 else hidden end
    where id=p_gift_id and owner=v_user;
  elsif p_flag='hidden' then
    update public.gifts set hidden=case when p_enabled then 1 else 0 end,
      pinned=case when p_enabled then 0 else pinned end
    where id=p_gift_id and owner=v_user;
  else
    raise exception 'Неверный флаг';
  end if;
  if not found then raise exception 'NFT не найден'; end if;
end
$$;

revoke all on function public.purchase_official_nft(text) from public;
revoke all on function public.list_gift_for_sale(bigint,bigint) from public;
revoke all on function public.transfer_gift(bigint,bigint) from public;
revoke all on function public.set_gift_flag(bigint,text,boolean) from public;
grant execute on function public.purchase_official_nft(text) to authenticated;
grant execute on function public.list_gift_for_sale(bigint,bigint) to authenticated;
grant execute on function public.transfer_gift(bigint,bigint) to authenticated;
grant execute on function public.set_gift_flag(bigint,text,boolean) to authenticated;

-- Moderation and wallet operations run in SECURITY DEFINER transactions.
create or replace function public.admin_set_role(p_target bigint,p_role text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is distinct from 'owner' then raise exception 'Только владелец может назначать роли'; end if;
  if p_target=v_actor or not exists(select 1 from public.users where id=p_target) then raise exception 'Нельзя изменить эту учётную запись'; end if;
  if exists(select 1 from public.admin_roles where user_id=p_target and role='owner') then raise exception 'Нельзя изменить владельца'; end if;
  if p_role='none' then delete from public.admin_roles where user_id=p_target;
  elsif p_role in ('admin','moderator') then
    insert into public.admin_roles(user_id,role,created,created_by)
    values(p_target,p_role,extract(epoch from now())::bigint,v_actor)
    on conflict(user_id) do update set role=excluded.role,created=excluded.created,created_by=excluded.created_by;
  else raise exception 'Неверная роль'; end if;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'admin_role',p_target,p_role,extract(epoch from now())::bigint);
end
$$;

create or replace function public.admin_freeze_user(p_target bigint,p_reason text,p_duration bigint default null)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_target_role text; v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is null then raise exception 'Нет доступа'; end if;
  select role into v_target_role from public.admin_roles where user_id=p_target;
  if p_target=v_actor or v_target_role='owner' then raise exception 'Нельзя ограничить этого пользователя'; end if;
  if v_target_role='admin' and v_role<>'owner' then raise exception 'Ограничить администратора может только владелец'; end if;
  if p_reason is null or length(trim(p_reason))=0 or length(p_reason)>300 then raise exception 'Укажи причину ограничения'; end if;
  if p_duration is not null and (p_duration<60 or p_duration>31536000) then raise exception 'Срок должен быть от минуты до года'; end if;
  insert into public.freezes(user_id,reason,expires,created,created_by)
  values(p_target,trim(p_reason),case when p_duration is null then null else v_now+p_duration end,v_now,v_actor)
  on conflict(user_id) do update set reason=excluded.reason,expires=excluded.expires,created=excluded.created,created_by=excluded.created_by;
  insert into public.audit_log(actor,action,target,details,created) values(v_actor,'freeze',p_target,trim(p_reason),v_now);
end
$$;

create or replace function public.admin_unfreeze_user(p_target bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_target_role text;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is null then raise exception 'Нет доступа'; end if;
  select role into v_target_role from public.admin_roles where user_id=p_target;
  if v_target_role='admin' and v_role<>'owner' then raise exception 'Снять ограничение с администратора может только владелец'; end if;
  delete from public.freezes where user_id=p_target;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'unfreeze',p_target,'',extract(epoch from now())::bigint);
end
$$;

create or replace function public.admin_adjust_stars(p_target bigint,p_amount bigint,p_action text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_delta bigint; v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is null then raise exception 'Нет доступа'; end if;
  if p_amount<1 or p_amount>1000000000 then raise exception 'Неверная сумма'; end if;
  if v_role='moderator' and p_amount>1000 then raise exception 'Лимит модератора — 1000 Брюли'; end if;
  if p_action not in ('credit','debit') then raise exception 'Неверная операция'; end if;
  v_delta:=case when p_action='credit' then p_amount else -p_amount end;
  update public.users set stars=stars+v_delta where id=p_target and (v_delta>0 or stars>=p_amount);
  if not found then raise exception 'Пользователь не найден или недостаточно средств'; end if;
  insert into public.tx(user_id,delta,reason,created)
  values(p_target,v_delta,case when v_delta>0 then 'Админ: начисление Брюли' else 'Админ: списание Брюли' end,v_now);
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'balance_'||p_action,p_target,p_amount::text,v_now);
end
$$;

create or replace function public.admin_set_verified(p_target bigint,p_verified boolean)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if coalesce(v_role,'') not in ('owner','admin') then raise exception 'Недостаточно прав'; end if;
  update public.users set verified=case when p_verified then 1 else 0 end where id=p_target;
  if not found then raise exception 'Пользователь не найден'; end if;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'verification',p_target,case when p_verified then 'on' else 'off' end,extract(epoch from now())::bigint);
end
$$;

create or replace function public.admin_set_badge(p_target bigint,p_badge text,p_remove boolean default false)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role not in ('owner','admin') then raise exception 'Недостаточно прав'; end if;
  if p_badge is null or length(trim(p_badge))<1 or length(p_badge)>32 then raise exception 'Неверный значок'; end if;
  if p_remove then delete from public.user_badges where user_id=p_target and badge=trim(p_badge);
  else insert into public.user_badges(user_id,badge,granted_by,created) values(p_target,trim(p_badge),v_actor,v_now) on conflict do nothing; end if;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'badge',p_target,(case when p_remove then 'remove ' else 'grant ' end)||trim(p_badge),v_now);
end
$$;

revoke all on function public.admin_set_role(bigint,text) from public;
revoke all on function public.admin_freeze_user(bigint,text,bigint) from public;
revoke all on function public.admin_unfreeze_user(bigint) from public;
revoke all on function public.admin_adjust_stars(bigint,bigint,text) from public;
revoke all on function public.admin_set_verified(bigint,boolean) from public;
revoke all on function public.admin_set_badge(bigint,text,boolean) from public;
grant execute on function public.admin_set_role(bigint,text) to authenticated;
grant execute on function public.admin_freeze_user(bigint,text,bigint) to authenticated;
grant execute on function public.admin_unfreeze_user(bigint) to authenticated;
grant execute on function public.admin_adjust_stars(bigint,bigint,text) to authenticated;
grant execute on function public.admin_set_verified(bigint,boolean) to authenticated;
grant execute on function public.admin_set_badge(bigint,text,boolean) to authenticated;

-- Apply freezes consistently to direct native-client write paths.
create or replace function public.is_bruli_frozen()
returns boolean language sql stable security definer
set search_path=public
as $$
  select exists(
    select 1 from public.freezes
    where user_id=public.current_bruli_user_id()
      and (expires is null or expires>extract(epoch from now())::bigint)
  )
$$;
revoke all on function public.is_bruli_frozen() from public;
grant execute on function public.is_bruli_frozen() to authenticated;

drop policy if exists bruli_chats_create on public.chats;
create policy bruli_chats_create on public.chats for insert to authenticated
with check (owner=public.current_bruli_user_id() and not public.is_bruli_frozen());

drop policy if exists bruli_messages_insert on public.messages;
create policy bruli_messages_insert on public.messages for insert to authenticated
with check (sender=public.current_bruli_user_id() and not public.is_bruli_frozen()
  and public.is_chat_member(chat_id)
  and (not exists(select 1 from public.chats c where c.id=chat_id and c.type='channel')
       or public.is_chat_admin(chat_id)));

drop policy if exists bruli_files_insert on public.files;
create policy bruli_files_insert on public.files for insert to authenticated
with check (owner=public.current_bruli_user_id() and not public.is_bruli_frozen());

drop policy if exists bruli_stories_insert on public.stories;
create policy bruli_stories_insert on public.stories for insert to authenticated
with check (user_id=public.current_bruli_user_id() and not public.is_bruli_frozen());

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (bucket_id='bruligram-media' and (
  (storage.foldername(name))[1]=public.current_bruli_user_id()::text
  or exists(
    select 1 from public.files f
    join public.messages m on m.file_id=f.id
    where f.path=name and public.is_chat_member(m.chat_id)
  )
));

create or replace function public.admin_mint_gift(
  p_target bigint,p_kind text,p_model integer,p_backdrop integer,p_symbol integer
)
returns bigint language plpgsql security definer set search_path=public
as $$
declare
  v_actor bigint:=public.current_bruli_user_id();
  v_role text;
  v_offer public.gift_catalog%rowtype;
  v_supply bigint;
  v_serial bigint;
  v_model integer:=p_model;
  v_backdrop integer:=p_backdrop;
  v_symbol integer:=p_symbol;
  v_rarity text;
  v_probability numeric;
  v_model_weights integer[]:=array[450,300,150,80,20];
  v_backdrop_weights integer[]:=array[100,95,90,85,80,75,70,65,60,55,50,48,46,44,42,40,38,36,34,32,30,28,26,24,22,20,18,16,14,12];
  v_symbol_weights integer[]:=array[100,96,92,88,84,80,76,72,68,64,60,56,52,48,44,40,36,32,28,24,20,18,16,14,12,10,8,6,4,2];
  v_id bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if coalesce(v_role,'') not in ('owner','admin') then raise exception 'Только владелец или администратор может выпускать NFT'; end if;
  if not exists(select 1 from public.users where id=p_target) then raise exception 'Пользователь не найден'; end if;
  if p_kind='black_edition' then
    v_supply:=100; v_model:=1; v_backdrop:=10; v_symbol:=7; v_rarity:='Black Edition';
  else
    select * into v_offer from public.gift_catalog where kind=p_kind;
    if not found then raise exception 'Неизвестный тип NFT'; end if;
    v_supply:=v_offer.supply;
    if v_model not between 0 and 4 or v_backdrop not between 0 and 29 or v_symbol not between 0 and 29 then
      raise exception 'Неверные traits NFT';
    end if;
  end if;
  if (select count(*) from public.gifts where kind=p_kind)>=v_supply then raise exception 'Тираж исчерпан'; end if;
  select coalesce(max(serial),0)+1 into v_serial from public.gifts where kind=p_kind;
  if p_kind<>'black_edition' then
    v_probability:=(v_model_weights[v_model+1]::numeric/ 1000)
      *(v_backdrop_weights[v_backdrop+1]::numeric/ 1395)
      *(v_symbol_weights[v_symbol+1]::numeric/ 1350);
    v_rarity:=case when v_probability>=0.0025 then 'Common'
      when v_probability>=0.0015 then 'Uncommon'
      when v_probability>=0.0007 then 'Rare'
      when v_probability>=0.0003 then 'Epic'
      when v_probability>=0.0001 then 'Legendary' else 'Mythic' end;
  end if;
  insert into public.gifts(kind,owner,sender,serial,model,backdrop,symbol,created,rarity)
  values(p_kind,p_target,null,v_serial,v_model,v_backdrop,v_symbol,v_now,v_rarity)
  returning id into v_id;
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(v_id,null,p_target,'mint',v_now);
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'mint_collectible',p_target,p_kind||' #'||v_serial||'; traits '||v_model||'/'||v_backdrop||'/'||v_symbol,v_now);
  return v_id;
end
$$;
revoke all on function public.admin_mint_gift(bigint,text,integer,integer,integer) from public;
grant execute on function public.admin_mint_gift(bigint,text,integer,integer,integer) to authenticated;

create or replace function public.bruli_collectible_rarity(p_model integer,p_backdrop integer,p_symbol integer,p_kind text)
returns text language plpgsql immutable
as $$
declare
  v_probability numeric;
  v_model_weights integer[]:=array[450,300,150,80,20];
  v_backdrop_weights integer[]:=array[100,95,90,85,80,75,70,65,60,55,50,48,46,44,42,40,38,36,34,32,30,28,26,24,22,20,18,16,14,12];
  v_symbol_weights integer[]:=array[100,96,92,88,84,80,76,72,68,64,60,56,52,48,44,40,36,32,28,24,20,18,16,14,12,10,8,6,4,2];
begin
  if p_kind='black_edition' then return 'Black Edition'; end if;
  if p_model not between 0 and 4 or p_backdrop not between 0 and 29 or p_symbol not between 0 and 29 then
    raise exception 'Неверные traits NFT';
  end if;
  v_probability:=(v_model_weights[p_model+1]::numeric/1000)
    *(v_backdrop_weights[p_backdrop+1]::numeric/1395)
    *(v_symbol_weights[p_symbol+1]::numeric/1350);
  return case when v_probability>=0.0025 then 'Common'
    when v_probability>=0.0015 then 'Uncommon'
    when v_probability>=0.0007 then 'Rare'
    when v_probability>=0.0003 then 'Epic'
    when v_probability>=0.0001 then 'Legendary' else 'Mythic' end;
end
$$;

create or replace function public.upgrade_gift_to_nft(p_gift_id bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_kind text;
  v_offer public.gift_catalog%rowtype;
  v_serial bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select kind into v_kind from public.gifts
  where id=p_gift_id and owner=v_user and serial is null and sender is not null for update;
  if not found then raise exception 'Этот подарок нельзя улучшить'; end if;
  select * into v_offer from public.gift_catalog where kind=v_kind;
  if not found then raise exception 'Не найден каталог traits'; end if;
  select coalesce(max(serial),0)+1 into v_serial from public.gifts where kind=v_kind;
  update public.gifts set serial=v_serial,model=v_offer.model,backdrop=v_offer.backdrop,
    symbol=v_offer.symbol,rarity=public.bruli_collectible_rarity(v_offer.model,v_offer.backdrop,v_offer.symbol,v_kind)
  where id=p_gift_id;
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(p_gift_id,v_user,v_user,'upgrade',v_now);
end
$$;
revoke all on function public.bruli_collectible_rarity(integer,integer,integer,text) from public;
revoke all on function public.upgrade_gift_to_nft(bigint) from public;
grant execute on function public.bruli_collectible_rarity(integer,integer,integer,text) to authenticated;
grant execute on function public.upgrade_gift_to_nft(bigint) to authenticated;

-- Reactions and poll votes are visible to everyone in the chat; each user can only change their own.
drop policy if exists bruli_reactions_access on public.reactions;
create policy bruli_reactions_read on public.reactions for select to authenticated
using (exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_reactions_insert on public.reactions for insert to authenticated
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_reactions_delete on public.reactions for delete to authenticated
using (user_id=public.current_bruli_user_id());

drop policy if exists bruli_votes_access on public.votes;
create policy bruli_votes_read on public.votes for select to authenticated
using (exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_votes_insert on public.votes for insert to authenticated
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_votes_update on public.votes for update to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
create policy bruli_votes_delete on public.votes for delete to authenticated
using (user_id=public.current_bruli_user_id());

-- Story media is readable by signed-in users while the story is active.
drop policy if exists bruli_files_read on public.files;
create policy bruli_files_read on public.files for select to authenticated
using (owner=public.current_bruli_user_id() or exists(
  select 1 from public.messages m where m.file_id=id and public.is_chat_member(m.chat_id)
) or exists(
  select 1 from public.stories s where s.file_id=id and s.created>extract(epoch from now())::bigint-86400
));

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (bucket_id='bruligram-media' and (
  (storage.foldername(name))[1]=public.current_bruli_user_id()::text
  or exists(
    select 1 from public.files f join public.messages m on m.file_id=f.id
    where f.path=name and public.is_chat_member(m.chat_id)
  )
  or exists(
    select 1 from public.files f join public.stories s on s.file_id=f.id
    where f.path=name and s.created>extract(epoch from now())::bigint-86400
  )
));

drop policy if exists bruli_stories_insert on public.stories;
create policy bruli_stories_insert on public.stories for insert to authenticated
with check (user_id=public.current_bruli_user_id() and not public.is_bruli_frozen()
  and file_id is not null and exists(select 1 from public.files f where f.id=file_id and f.owner=public.current_bruli_user_id()));

-- Username marketplace: all balances and auctions are settled atomically in PostgreSQL.
create or replace function public.buy_name(p_id bigint,p_expected_price bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_owner bigint;
  v_price bigint;
  v_auction bigint;
  v_value text;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner,price,auction_end,value into v_owner,v_price,v_auction,v_value
  from public.names where id=p_id for update;
  if not found or v_price is null or v_auction is not null or v_owner=v_user then raise exception 'Лот недоступен для покупки'; end if;
  if v_price<>p_expected_price then raise exception 'Цена изменилась, обнови маркет'; end if;
  update public.users set stars=stars-v_price where id=v_user and stars>=v_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  if v_owner is not null then
    update public.users set stars=stars+v_price where id=v_owner;
    insert into public.tx(user_id,delta,reason,created) values(v_owner,v_price,'Продажа '||v_value,v_now);
  end if;
  update public.names set owner=v_user,active=0,price=null where id=p_id;
  insert into public.tx(user_id,delta,reason,created) values(v_user,-v_price,'Покупка '||v_value,v_now);
end
$$;

create or replace function public.bid_name(p_id bigint,p_amount bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_owner bigint;
  v_price bigint;
  v_end bigint;
  v_top bigint;
  v_bidder bigint;
  v_value text;
  v_min bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner,price,auction_end,top_bid,bidder,value into v_owner,v_price,v_end,v_top,v_bidder,v_value
  from public.names where id=p_id for update;
  if not found or v_end is null or v_end<=v_now or v_owner=v_user then raise exception 'Аукцион недоступен'; end if;
  v_min:=case when v_top is null then v_price else v_top+greatest(1,v_top/20) end;
  if p_amount<v_min or p_amount>1000000000 then raise exception 'Минимальная ставка: %', v_min; end if;
  if v_bidder is not null then
    update public.users set stars=stars+v_top where id=v_bidder;
    insert into public.tx(user_id,delta,reason,created) values(v_bidder,v_top,'Возврат ставки: '||v_value,v_now);
  end if;
  update public.users set stars=stars-p_amount where id=v_user and stars>=p_amount;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  update public.names set top_bid=p_amount,bidder=v_user where id=p_id;
  insert into public.tx(user_id,delta,reason,created) values(v_user,-p_amount,'Ставка: '||v_value,v_now);
end
$$;

create or replace function public.set_name_sale(p_id bigint,p_price bigint,p_auction_hours integer default null)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_bidder bigint; v_owner bigint; v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner,bidder into v_owner,v_bidder from public.names where id=p_id for update;
  if not found or v_owner is distinct from v_user then raise exception 'Это не твой username'; end if;
  if v_bidder is not null then raise exception 'Уже есть ставки, отменить нельзя'; end if;
  if p_price is not null and (p_price<1 or p_price>1000000000) then raise exception 'Неверная цена'; end if;
  if p_auction_hours is not null and (p_auction_hours<1 or p_auction_hours>168) then raise exception 'Аукцион: от 1 до 168 часов'; end if;
  update public.names set price=p_price,
    auction_end=case when p_price is not null and p_auction_hours is not null then v_now+p_auction_hours*3600 else null end,
    active=case when p_price is null then active else 0 end
  where id=p_id;
end
$$;

create or replace function public.toggle_name(p_id bigint,p_on boolean)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_owner bigint; v_price bigint;
begin
  select owner,price into v_owner,v_price from public.names where id=p_id;
  if not found or v_owner is distinct from v_user or v_price is not null then raise exception 'Сначала сними username с продажи'; end if;
  update public.names set active=case when p_on then 1 else 0 end where id=p_id;
end
$$;

create or replace function public.mint_name(p_value text)
returns bigint language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_value text:=lower(ltrim(trim(coalesce(p_value,'')),'@')); v_id bigint; v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if v_value !~ '^[a-z0-9_]{5,32}$' then raise exception 'Username: 5–32 символа, латиница, цифры и _'; end if;
  if exists(select 1 from public.names where value=v_value) then raise exception 'Username уже занят'; end if;
  update public.users set stars=stars-1000 where id=v_user and stars>=1000;
  if not found then raise exception 'Для выпуска нужно 1000 Брюли'; end if;
  insert into public.names(type,value,owner) values('username',v_value,v_user) returning id into v_id;
  insert into public.tx(user_id,delta,reason,created) values(v_user,-1000,'Выпуск @'||v_value,v_now);
  return v_id;
end
$$;

create or replace function public.settle_name_auctions()
returns void language plpgsql security definer set search_path=public
as $$
declare n record; v_now bigint:=extract(epoch from now())::bigint;
begin
  for n in select * from public.names where auction_end is not null and auction_end<=v_now for update loop
    if n.bidder is not null then
      if n.owner is not null then
        update public.users set stars=stars+n.top_bid where id=n.owner;
        insert into public.tx(user_id,delta,reason,created) values(n.owner,n.top_bid,'Аукцион: '||n.value,v_now);
      end if;
      update public.names set owner=n.bidder,active=0,price=null,auction_end=null,top_bid=null,bidder=null where id=n.id;
    else
      update public.names set auction_end=null,price=case when owner is null then price end where id=n.id;
    end if;
  end loop;
end
$$;

revoke all on function public.buy_name(bigint,bigint) from public;
revoke all on function public.bid_name(bigint,bigint) from public;
revoke all on function public.set_name_sale(bigint,bigint,integer) from public;
revoke all on function public.toggle_name(bigint,boolean) from public;
revoke all on function public.mint_name(text) from public;
revoke all on function public.settle_name_auctions() from public;
grant execute on function public.buy_name(bigint,bigint) to authenticated;
grant execute on function public.bid_name(bigint,bigint) to authenticated;
grant execute on function public.set_name_sale(bigint,bigint,integer) to authenticated;
grant execute on function public.toggle_name(bigint,boolean) to authenticated;
grant execute on function public.mint_name(text) to authenticated;
grant execute on function public.settle_name_auctions() to authenticated;

-- Keep sensitive membership roles and message pin state behind validated RPCs.
revoke update(pinned) on public.messages from authenticated;
grant update(text,edited) on public.messages to authenticated;
revoke update(role) on public.members from authenticated;
grant update(pinned,muted,archived,last_read) on public.members to authenticated;

create or replace function public.pin_message(p_message_id bigint,p_on boolean)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_chat bigint; v_type text;
begin
  select m.chat_id,c.type into v_chat,v_type
  from public.messages m join public.chats c on c.id=m.chat_id
  where m.id=p_message_id;
  if not found or not public.is_chat_member(v_chat) then raise exception 'Сообщение не найдено'; end if;
  if v_type in ('group','channel') and not public.is_chat_admin(v_chat) then
    raise exception 'Закреплять сообщения может только администратор';
  end if;
  update public.messages set pinned=case when p_on then 1 else 0 end where id=p_message_id;
end
$$;

create or replace function public.set_chat_member_role(p_chat_id bigint,p_target_user_id bigint,p_role text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_owner bigint; v_current text;
begin
  if not public.is_chat_admin(p_chat_id) then raise exception 'Недостаточно прав'; end if;
  select owner into v_owner from public.chats where id=p_chat_id;
  select role into v_current from public.members where chat_id=p_chat_id and user_id=p_target_user_id;
  if v_current is null then raise exception 'Участник не найден'; end if;
  if p_target_user_id=v_owner or p_role='owner' then raise exception 'Нельзя менять владельца'; end if;
  if p_role not in ('member','admin') then raise exception 'Неверная роль'; end if;
  if v_user<>v_owner and (p_role='admin' or v_current='admin') then raise exception 'Назначать администраторов может только владелец'; end if;
  update public.members set role=p_role where chat_id=p_chat_id and user_id=p_target_user_id;
end
$$;

revoke all on function public.pin_message(bigint,boolean) from public;
revoke all on function public.set_chat_member_role(bigint,bigint,text) from public;
grant execute on function public.pin_message(bigint,boolean) to authenticated;
grant execute on function public.set_chat_member_role(bigint,bigint,text) to authenticated;

create or replace function public.send_regular_gift(
  p_target_user_id bigint,p_kind text,p_note text default '',p_anonymous boolean default false
)
returns bigint language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_offer public.gift_catalog%rowtype;
  v_gift_id bigint;
  v_chat_id bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_target_user_id=v_user or not exists(select 1 from public.users where id=p_target_user_id) then raise exception 'Получатель не найден'; end if;
  if exists(select 1 from public.blocks where (user_id=v_user and blocked=p_target_user_id) or (user_id=p_target_user_id and blocked=v_user)) then
    raise exception 'Подарок этому пользователю недоступен';
  end if;
  if p_kind='black_edition' then raise exception 'Этот предмет нельзя купить как обычный подарок'; end if;
  select * into v_offer from public.gift_catalog where kind=p_kind;
  if not found then raise exception 'Неизвестный подарок'; end if;
  if (select count(*) from public.gifts where kind=p_kind)>=v_offer.supply then raise exception 'Подарок распродан'; end if;
  if length(coalesce(p_note,''))>128 then raise exception 'Подпись слишком длинная'; end if;
  update public.users set stars=stars-v_offer.base_price where id=v_user and stars>=v_offer.base_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  insert into public.gifts(kind,owner,sender,serial,model,backdrop,symbol,price,note,anonymous,created,rarity)
  values(p_kind,p_target_user_id,v_user,null,0,0,0,0,coalesce(p_note,''),case when p_anonymous then 1 else 0 end,v_now,'Common')
  returning id into v_gift_id;
  insert into public.tx(user_id,delta,reason,created)
  values(v_user,-v_offer.base_price,'Подарок «'||v_offer.title||'»',v_now);
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(v_gift_id,case when p_anonymous then null else v_user end,p_target_user_id,'gift',v_now);
  if not p_anonymous then
    v_chat_id:=public.open_private_chat(p_target_user_id);
    insert into public.messages(chat_id,sender,kind,text,created,extra)
    values(v_chat_id,v_user,'gift',coalesce(p_note,''),v_now,jsonb_build_object('gift_id',v_gift_id)::text);
  end if;
  return v_gift_id;
end
$$;

create or replace function public.convert_regular_gift(p_gift_id bigint)
returns bigint language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_kind text;
  v_value bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  select g.kind,c.convert_value into v_kind,v_value
  from public.gifts g join public.gift_catalog c on c.kind=g.kind
  where g.id=p_gift_id and g.owner=v_user and g.serial is null and g.sender is not null
  for update of g;
  if not found then raise exception 'Этот подарок нельзя обменять'; end if;
  delete from public.gifts where id=p_gift_id;
  update public.users set stars=stars+v_value where id=v_user;
  insert into public.tx(user_id,delta,reason,created)
  values(v_user,v_value,'Обмен подарка на Брюли',v_now);
  return v_value;
end
$$;

revoke all on function public.send_regular_gift(bigint,text,text,boolean) from public;
revoke all on function public.convert_regular_gift(bigint) from public;
grant execute on function public.send_regular_gift(bigint,text,text,boolean) to authenticated;
grant execute on function public.convert_regular_gift(bigint) to authenticated;

create or replace function public.touch_bruligram_presence()
returns void language plpgsql security definer set search_path=public
as $$
begin
  update public.users set last_seen=extract(epoch from now())::bigint
  where id=public.current_bruli_user_id();
end
$$;
revoke all on function public.touch_bruligram_presence() from public;
grant execute on function public.touch_bruligram_presence() to authenticated;
 then
    if tg_op='INSERT' and new.raw_user_meta_data ? 'login' then
      raise exception 'Username должен начинаться с латинской буквы и содержать 3–32 символа';
    end if;
    v_login := 'user_' || substr(replace(new.id::text, '-', ''), 1, 12);
  end if;
  if exists (select 1 from public.users where login = v_login and supabase_uid is distinct from new.id) then
    if tg_op='INSERT' and new.raw_user_meta_data ? 'login' then
      raise exception 'Этот username уже занят';
    end if;
    v_login := left(v_login, 22) || '_' || substr(replace(new.id::text, '-', ''), 1, 8);
  end if;
  v_name := left(coalesce(nullif(new.raw_user_meta_data ->> 'name',''), v_login), 64);
  insert into public.users(login, name, email, supabase_uid, stars, created, last_seen)
  values(v_login, v_name, new.email, new.id, 5000, extract(epoch from now())::bigint, extract(epoch from now())::bigint)
  on conflict (supabase_uid) do update set email = excluded.email
  returning id into v_user_id;

  -- The first account created after setup becomes the initial Owner.
  perform pg_advisory_xact_lock(734921);
  if not exists (select 1 from public.admin_roles) then
    insert into public.admin_roles(user_id,role,created,created_by)
    values(v_user_id,'owner',extract(epoch from now())::bigint,null)
    on conflict (user_id) do nothing;
  end if;
  insert into public.chats(type,title,owner,created)
  values('saved','Избранное',v_user_id,extract(epoch from now())::bigint)
  on conflict (owner) where type='saved' do nothing;
  insert into public.members(chat_id,user_id,role)
  select c.id,v_user_id,'owner' from public.chats c
  where c.type='saved' and c.owner=v_user_id
    and not exists(select 1 from public.members m where m.chat_id=c.id and m.user_id=v_user_id);
  return new;
end
$$;

drop trigger if exists bruligram_auth_user_created on auth.users;
create trigger bruligram_auth_user_created
after insert on auth.users
for each row execute function public.handle_bruligram_auth_user();

drop trigger if exists bruligram_auth_user_updated on auth.users;
create trigger bruligram_auth_user_updated
after update of email, raw_user_meta_data on auth.users
for each row execute function public.handle_bruligram_auth_user();

-- Sync accounts that were registered in Supabase Auth before this migration.
update auth.users set email=email;

-- Backfill saved-message chats for existing profiles.
insert into public.chats(type,title,owner,created)
select 'saved','Избранное',u.id,extract(epoch from now())::bigint
from public.users u
where not exists(select 1 from public.chats c where c.type='saved' and c.owner=u.id)
on conflict (owner) where type='saved' do nothing;

insert into public.members(chat_id,user_id,role)
select c.id,c.owner,'owner' from public.chats c
where c.type='saved'
  and not exists(select 1 from public.members m where m.chat_id=c.id and m.user_id=c.owner);

-- If an Auth account/profile already existed before this migration, bootstrap its owner role.
insert into public.admin_roles(user_id,role,created,created_by)
select u.id,'owner',extract(epoch from now())::bigint,null
from public.users u
where not exists(select 1 from public.admin_roles)
order by u.created
limit 1
on conflict (user_id) do nothing;

create or replace function public.open_private_chat(p_other_user_id bigint)
returns bigint language plpgsql security definer
set search_path = public
as $$
declare
  v_me bigint := public.current_bruli_user_id();
  v_chat_id bigint;
  v_title text;
begin
  if v_me is null then raise exception 'Профиль не найден'; end if;
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_other_user_id = v_me or not exists(select 1 from public.users where id=p_other_user_id) then
    raise exception 'Пользователь не найден';
  end if;
  select c.id into v_chat_id
  from public.chats c
  where c.type='private'
    and exists(select 1 from public.members a where a.chat_id=c.id and a.user_id=v_me)
    and exists(select 1 from public.members b where b.chat_id=c.id and b.user_id=p_other_user_id)
  limit 1;
  if v_chat_id is not null then return v_chat_id; end if;
  select name into v_title from public.users where id=p_other_user_id;
  insert into public.chats(type,title,owner,created)
  values('private', coalesce(v_title,''), v_me, extract(epoch from now())::bigint)
  returning id into v_chat_id;
  insert into public.members(chat_id,user_id,role) values
    (v_chat_id,v_me,'owner'),(v_chat_id,p_other_user_id,'member');
  return v_chat_id;
end
$$;

create or replace function public.buy_gift(p_gift_id bigint)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_buyer bigint := public.current_bruli_user_id();
  v_seller bigint;
  v_price bigint;
begin
  if v_buyer is null then raise exception 'Профиль не найден'; end if;
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner, price into v_seller, v_price
  from public.gifts where id=p_gift_id for update;
  if not found or v_price is null or v_price <= 0 then raise exception 'Лот уже недоступен'; end if;
  if v_seller = v_buyer then raise exception 'Нельзя купить собственный NFT'; end if;
  update public.users set stars=stars-v_price where id=v_buyer and stars>=v_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  update public.users set stars=stars+v_price where id=v_seller;
  update public.gifts set owner=v_buyer, price=0, pinned=0 where id=p_gift_id;
  insert into public.tx(user_id,delta,reason,created) values
    (v_buyer,-v_price,'Покупка NFT #'||p_gift_id,extract(epoch from now())::bigint),
    (v_seller,v_price,'Продажа NFT #'||p_gift_id,extract(epoch from now())::bigint);
  insert into public.gift_history(gift_id,from_user,to_user,action,price,created)
  values(p_gift_id,v_seller,v_buyer,'market_sale',v_price,extract(epoch from now())::bigint);
end
$$;

create or replace function public.claim_daily_bruli()
returns bigint language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
  v_now bigint := extract(epoch from now())::bigint;
  v_last bigint;
begin
  select last_daily into v_last from public.users where id=v_user for update;
  if v_user is null then raise exception 'Профиль не найден'; end if;
  if coalesce(v_last,0) > v_now - 86400 then raise exception 'Ежедневный бонус уже получен'; end if;
  update public.users set stars=stars+500,last_daily=v_now where id=v_user;
  insert into public.tx(user_id,delta,reason,created) values(v_user,500,'Ежедневный бонус',v_now);
  return 500;
end
$$;

-- Supabase Data API permissions.
grant usage on schema public to authenticated;
grant select on public.users, public.chats, public.members, public.messages,
  public.scheduled, public.hidden, public.reactions, public.votes, public.files,
  public.folders, public.gifts, public.names, public.stories, public.story_views,
  public.blocks, public.tx, public.gift_history, public.user_badges,
  public.admin_roles, public.freezes, public.audit_log to authenticated;
grant insert on public.chats, public.members, public.messages, public.scheduled,
  public.hidden, public.reactions, public.votes, public.files, public.folders,
  public.stories, public.story_views, public.blocks to authenticated;
grant update(title,about,avatar,username) on public.chats to authenticated;
grant update(role,pinned,muted,archived,last_read) on public.members to authenticated;
grant update(text,edited,pinned) on public.messages to authenticated;
grant update(name,bio,avatar) on public.users to authenticated;
grant update(pinned,hidden) on public.gifts to authenticated;
grant delete on public.messages, public.hidden, public.reactions, public.votes,
  public.folders, public.stories, public.story_views, public.blocks to authenticated;
grant usage, select on all sequences in schema public to authenticated;

revoke all on function public.current_bruli_user_id() from public;
revoke all on function public.is_bruli_admin() from public;
revoke all on function public.is_chat_member(bigint) from public;
revoke all on function public.is_chat_admin(bigint) from public;
revoke all on function public.open_private_chat(bigint) from public;
revoke all on function public.buy_gift(bigint) from public;
revoke all on function public.claim_daily_bruli() from public;
grant execute on function public.current_bruli_user_id() to authenticated;
grant execute on function public.is_bruli_admin() to authenticated;
grant execute on function public.is_chat_member(bigint) to authenticated;
grant execute on function public.is_chat_admin(bigint) to authenticated;
grant execute on function public.open_private_chat(bigint) to authenticated;
grant execute on function public.buy_gift(bigint) to authenticated;
grant execute on function public.claim_daily_bruli() to authenticated;

-- Profile visibility is public to signed-in users; only safe profile fields are writable.
drop policy if exists bruli_users_read on public.users;
create policy bruli_users_read on public.users for select to authenticated using (true);
drop policy if exists bruli_users_update_self on public.users;
create policy bruli_users_update_self on public.users for update to authenticated
using (supabase_uid=auth.uid()) with check (supabase_uid=auth.uid());

drop policy if exists bruli_chats_read on public.chats;
create policy bruli_chats_read on public.chats for select to authenticated
using (public.is_chat_member(id) or (type='channel' and username is not null));
drop policy if exists bruli_chats_create on public.chats;
create policy bruli_chats_create on public.chats for insert to authenticated
with check (owner=public.current_bruli_user_id());
drop policy if exists bruli_chats_update on public.chats;
create policy bruli_chats_update on public.chats for update to authenticated
using (public.is_chat_admin(id)) with check (public.is_chat_admin(id));

drop policy if exists bruli_members_read on public.members;
create policy bruli_members_read on public.members for select to authenticated
using (user_id=public.current_bruli_user_id() or public.is_chat_member(chat_id));
drop policy if exists bruli_members_insert on public.members;
create policy bruli_members_insert on public.members for insert to authenticated
with check (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id));
drop policy if exists bruli_members_update on public.members;
create policy bruli_members_update on public.members for update to authenticated
using (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id))
with check (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id));
drop policy if exists bruli_members_delete on public.members;
create policy bruli_members_delete on public.members for delete to authenticated
using (user_id=public.current_bruli_user_id() or public.is_chat_admin(chat_id));

drop policy if exists bruli_messages_read on public.messages;
create policy bruli_messages_read on public.messages for select to authenticated
using (public.is_chat_member(chat_id) and not exists(
  select 1 from public.hidden h where h.message_id=id and h.user_id=public.current_bruli_user_id()
));
drop policy if exists bruli_messages_insert on public.messages;
create policy bruli_messages_insert on public.messages for insert to authenticated
with check (sender=public.current_bruli_user_id() and public.is_chat_member(chat_id)
  and (not exists(select 1 from public.chats c where c.id=chat_id and c.type='channel')
       or public.is_chat_admin(chat_id)));
drop policy if exists bruli_messages_update on public.messages;
create policy bruli_messages_update on public.messages for update to authenticated
using (sender=public.current_bruli_user_id() or public.is_chat_admin(chat_id))
with check (sender=public.current_bruli_user_id() or public.is_chat_admin(chat_id));
drop policy if exists bruli_messages_delete on public.messages;
create policy bruli_messages_delete on public.messages for delete to authenticated
using (sender=public.current_bruli_user_id() or public.is_chat_admin(chat_id));

drop policy if exists bruli_scheduled_access on public.scheduled;
create policy bruli_scheduled_access on public.scheduled for all to authenticated
using (sender=public.current_bruli_user_id() and public.is_chat_member(chat_id))
with check (sender=public.current_bruli_user_id() and public.is_chat_member(chat_id));
drop policy if exists bruli_hidden_access on public.hidden;
create policy bruli_hidden_access on public.hidden for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_reactions_access on public.reactions;
create policy bruli_reactions_access on public.reactions for all to authenticated
using (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)))
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
drop policy if exists bruli_votes_access on public.votes;
create policy bruli_votes_access on public.votes for all to authenticated
using (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)))
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));

drop policy if exists bruli_files_read on public.files;
create policy bruli_files_read on public.files for select to authenticated
using (owner=public.current_bruli_user_id() or exists(
  select 1 from public.messages m where m.file_id=id and public.is_chat_member(m.chat_id)
));
drop policy if exists bruli_files_insert on public.files;
create policy bruli_files_insert on public.files for insert to authenticated
with check (owner=public.current_bruli_user_id());
drop policy if exists bruli_files_delete on public.files;
create policy bruli_files_delete on public.files for delete to authenticated
using (owner=public.current_bruli_user_id());

drop policy if exists bruli_folders_access on public.folders;
create policy bruli_folders_access on public.folders for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());

drop policy if exists bruli_gifts_read on public.gifts;
create policy bruli_gifts_read on public.gifts for select to authenticated using (true);
drop policy if exists bruli_gifts_update_self on public.gifts;
create policy bruli_gifts_update_self on public.gifts for update to authenticated
using (owner=public.current_bruli_user_id()) with check (owner=public.current_bruli_user_id());
drop policy if exists bruli_gifts_insert_admin on public.gifts;
create policy bruli_gifts_insert_admin on public.gifts for insert to authenticated
with check (public.is_bruli_admin());

drop policy if exists bruli_names_read on public.names;
create policy bruli_names_read on public.names for select to authenticated using (true);
drop policy if exists bruli_stories_read on public.stories;
create policy bruli_stories_read on public.stories for select to authenticated using (true);
drop policy if exists bruli_stories_insert on public.stories;
create policy bruli_stories_insert on public.stories for insert to authenticated
with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_stories_update on public.stories;
create policy bruli_stories_update on public.stories for update to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_stories_delete on public.stories;
create policy bruli_stories_delete on public.stories for delete to authenticated
using (user_id=public.current_bruli_user_id());

drop policy if exists bruli_story_views_access on public.story_views;
create policy bruli_story_views_access on public.story_views for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
drop policy if exists bruli_blocks_access on public.blocks;
create policy bruli_blocks_access on public.blocks for all to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());

drop policy if exists bruli_tx_read on public.tx;
create policy bruli_tx_read on public.tx for select to authenticated
using (user_id=public.current_bruli_user_id());
drop policy if exists bruli_gift_history_read on public.gift_history;
create policy bruli_gift_history_read on public.gift_history for select to authenticated
using (from_user=public.current_bruli_user_id() or to_user=public.current_bruli_user_id()
  or exists(select 1 from public.gifts g where g.id=gift_id and g.owner=public.current_bruli_user_id()));
drop policy if exists bruli_badges_read on public.user_badges;
create policy bruli_badges_read on public.user_badges for select to authenticated using (true);
drop policy if exists bruli_admin_roles_read on public.admin_roles;
create policy bruli_admin_roles_read on public.admin_roles for select to authenticated
using (user_id=public.current_bruli_user_id() or public.is_bruli_admin());
drop policy if exists bruli_freezes_read on public.freezes;
create policy bruli_freezes_read on public.freezes for select to authenticated
using (user_id=public.current_bruli_user_id() or public.is_bruli_admin());
drop policy if exists bruli_audit_read on public.audit_log;
create policy bruli_audit_read on public.audit_log for select to authenticated
using (public.is_bruli_admin());

-- A private media bucket; object names begin with the numeric owner ID.
insert into storage.buckets(id,name,public,file_size_limit)
values('bruligram-media','bruligram-media',false,26214400)
on conflict (id) do update set public=false,file_size_limit=26214400;

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);
drop policy if exists bruli_storage_insert on storage.objects;
create policy bruli_storage_insert on storage.objects for insert to authenticated
with check (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);
drop policy if exists bruli_storage_update on storage.objects;
create policy bruli_storage_update on storage.objects for update to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text)
with check (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);
drop policy if exists bruli_storage_delete on storage.objects;
create policy bruli_storage_delete on storage.objects for delete to authenticated
using (bucket_id='bruligram-media' and (storage.foldername(name))[1]=public.current_bruli_user_id()::text);

-- SQLite allows regular non-collectible gifts to have no serial number.
alter table public.gifts alter column serial drop not null;

do $migrate$
begin
  if not exists (select 1 from pg_constraint where conname='messages_file_id_fkey' and conrelid='public.messages'::regclass) then
    alter table public.messages add constraint messages_file_id_fkey
      foreign key(file_id) references public.files(id) on delete set null;
  end if;
  if not exists (select 1 from pg_constraint where conname='messages_reply_to_fkey' and conrelid='public.messages'::regclass) then
    alter table public.messages add constraint messages_reply_to_fkey
      foreign key(reply_to) references public.messages(id) on delete set null;
  end if;
end
$migrate$;

-- The official shop catalogue is data, not a client-controlled price list.
create table if not exists public.gift_catalog (
  kind text primary key,
  title text not null,
  base_price bigint not null,
  supply bigint not null,
  convert_value bigint not null,
  nft_price bigint not null,
  model integer not null,
  backdrop integer not null,
  symbol integer not null
);
insert into public.gift_catalog(kind,title,base_price,supply,convert_value,nft_price,model,backdrop,symbol)
select kind,title,base_price,supply,convert_value,greatest(100,base_price*2),
       (ordinal-1)%5,((ordinal-1)*7+3)%30,((ordinal-1)*11+5)%30
from (values
 (1,'star','Звёздный коллекционер',50,100000,40),
 (2,'heart','Алмазное сердце',75,50000,60),
 (3,'cake','Хрустальный гриб',100,30000,80),
 (4,'potion','Изумрудный дух',150,15000,120),
 (5,'rocket','Рубиновая комета',250,8000,200),
 (6,'lantern','Мистический фонарь',300,6000,240),
 (7,'cat','Космический кот',500,3000,400),
 (8,'crystal','Кристальный дракон',750,2000,600),
 (9,'planet','Космическая черепаха',1000,1000,800),
 (10,'crown','Ониксовая корона',2500,500,2000),
 (11,'fox','Неоновая лиса',650,3000,500),
 (12,'knight','Пиксельный рыцарь',900,2000,700),
 (13,'bear','Бархатный медведь',550,3500,420),
 (14,'owl','Золотая сова',600,2500,460),
 (15,'robot','Ледяной робот',700,2200,520),
 (16,'clover','Счастливый клевер',300,6000,220),
 (17,'raven','Полуночный ворон',620,2500,480),
 (18,'prince','Солнечный принц',850,1500,650),
 (19,'mask','Королевская маска',750,1800,580),
 (20,'whale','Сапфировый кит',700,2000,520),
 (21,'bunny','Кибер-кролик',480,4000,360),
 (22,'guardian','Лунный страж',800,1600,610),
 (23,'compass','Золотой компас',500,3200,380),
 (24,'panther','Теневая пантера',780,1700,600),
 (25,'phoenix','Рубиновый феникс',950,1200,740),
 (26,'butterfly','Аврора-бабочка',450,4500,330),
 (27,'elephant','Мраморный слон',720,1800,540),
 (28,'ghost','Неоновый призрак',520,3600,390),
 (29,'mushroom','Бархатный гриб',400,5000,300),
 (30,'bruli_dragon','Брюли-дракон',680,2100,510)
) as seed(ordinal,kind,title,base_price,supply,convert_value)
on conflict(kind) do update set title=excluded.title,base_price=excluded.base_price,
 supply=excluded.supply,convert_value=excluded.convert_value,nft_price=excluded.nft_price,
 model=excluded.model,backdrop=excluded.backdrop,symbol=excluded.symbol;

grant select on public.gift_catalog to authenticated;
alter table public.gift_catalog enable row level security;
drop policy if exists bruli_gift_catalog_read on public.gift_catalog;
create policy bruli_gift_catalog_read on public.gift_catalog for select to authenticated using (true);

create or replace function public.purchase_official_nft(p_kind text)
returns bigint language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
  v_offer public.gift_catalog%rowtype;
  v_count bigint;
  v_serial bigint;
  v_id bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select * into v_offer from public.gift_catalog where kind=p_kind;
  if not found then raise exception 'Нет такого предложения'; end if;
  select count(*) into v_count from public.gifts where kind=p_kind;
  if v_count >= v_offer.supply then raise exception 'Тираж исчерпан'; end if;
  update public.users set stars=stars-v_offer.nft_price where id=v_user and stars>=v_offer.nft_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  select coalesce(max(serial),0)+1 into v_serial from public.gifts where kind=p_kind;
  insert into public.gifts(kind,owner,sender,serial,model,backdrop,symbol,created,rarity)
  values(p_kind,v_user,null,v_serial,v_offer.model,v_offer.backdrop,v_offer.symbol,
         extract(epoch from now())::bigint,'Common') returning id into v_id;
  insert into public.tx(user_id,delta,reason,created)
  values(v_user,-v_offer.nft_price,'Официальный NFT «'||v_offer.title||'»',extract(epoch from now())::bigint);
  insert into public.gift_history(gift_id,from_user,to_user,action,price,created)
  values(v_id,null,v_user,'official_purchase',v_offer.nft_price,extract(epoch from now())::bigint);
  return v_id;
end
$$;

create or replace function public.list_gift_for_sale(p_gift_id bigint,p_price bigint)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_price is not null and (p_price < 1 or p_price > 1000000000) then raise exception 'Неверная цена'; end if;
  update public.gifts set price=p_price
  where id=p_gift_id and owner=v_user and serial is not null;
  if not found then raise exception 'Можно выставить только собственный коллекционный NFT'; end if;
end
$$;

create or replace function public.transfer_gift(p_gift_id bigint,p_target_user_id bigint)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
  v_old_owner bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner into v_old_owner from public.gifts
  where id=p_gift_id and owner=v_user and serial is not null for update;
  if not found then raise exception 'Можно передать только собственный коллекционный NFT'; end if;
  if p_target_user_id=v_user or not exists(select 1 from public.users where id=p_target_user_id) then
    raise exception 'Неверный получатель';
  end if;
  update public.users set wear=null where wear=p_gift_id;
  update public.gifts set owner=p_target_user_id,sender=v_user,price=null,pinned=0,hidden=0,anonymous=0,note=''
  where id=p_gift_id;
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(p_gift_id,v_old_owner,p_target_user_id,'transfer',extract(epoch from now())::bigint);
end
$$;

create or replace function public.set_gift_flag(p_gift_id bigint,p_flag text,p_enabled boolean)
returns void language plpgsql security definer
set search_path = public
as $$
declare
  v_user bigint := public.current_bruli_user_id();
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_flag='pinned' then
    update public.gifts set pinned=case when p_enabled then 1 else 0 end,
      hidden=case when p_enabled then 0 else hidden end
    where id=p_gift_id and owner=v_user;
  elsif p_flag='hidden' then
    update public.gifts set hidden=case when p_enabled then 1 else 0 end,
      pinned=case when p_enabled then 0 else pinned end
    where id=p_gift_id and owner=v_user;
  else
    raise exception 'Неверный флаг';
  end if;
  if not found then raise exception 'NFT не найден'; end if;
end
$$;

revoke all on function public.purchase_official_nft(text) from public;
revoke all on function public.list_gift_for_sale(bigint,bigint) from public;
revoke all on function public.transfer_gift(bigint,bigint) from public;
revoke all on function public.set_gift_flag(bigint,text,boolean) from public;
grant execute on function public.purchase_official_nft(text) to authenticated;
grant execute on function public.list_gift_for_sale(bigint,bigint) to authenticated;
grant execute on function public.transfer_gift(bigint,bigint) to authenticated;
grant execute on function public.set_gift_flag(bigint,text,boolean) to authenticated;

-- Moderation and wallet operations run in SECURITY DEFINER transactions.
create or replace function public.admin_set_role(p_target bigint,p_role text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is distinct from 'owner' then raise exception 'Только владелец может назначать роли'; end if;
  if p_target=v_actor or not exists(select 1 from public.users where id=p_target) then raise exception 'Нельзя изменить эту учётную запись'; end if;
  if exists(select 1 from public.admin_roles where user_id=p_target and role='owner') then raise exception 'Нельзя изменить владельца'; end if;
  if p_role='none' then delete from public.admin_roles where user_id=p_target;
  elsif p_role in ('admin','moderator') then
    insert into public.admin_roles(user_id,role,created,created_by)
    values(p_target,p_role,extract(epoch from now())::bigint,v_actor)
    on conflict(user_id) do update set role=excluded.role,created=excluded.created,created_by=excluded.created_by;
  else raise exception 'Неверная роль'; end if;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'admin_role',p_target,p_role,extract(epoch from now())::bigint);
end
$$;

create or replace function public.admin_freeze_user(p_target bigint,p_reason text,p_duration bigint default null)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_target_role text; v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is null then raise exception 'Нет доступа'; end if;
  select role into v_target_role from public.admin_roles where user_id=p_target;
  if p_target=v_actor or v_target_role='owner' then raise exception 'Нельзя ограничить этого пользователя'; end if;
  if v_target_role='admin' and v_role<>'owner' then raise exception 'Ограничить администратора может только владелец'; end if;
  if p_reason is null or length(trim(p_reason))=0 or length(p_reason)>300 then raise exception 'Укажи причину ограничения'; end if;
  if p_duration is not null and (p_duration<60 or p_duration>31536000) then raise exception 'Срок должен быть от минуты до года'; end if;
  insert into public.freezes(user_id,reason,expires,created,created_by)
  values(p_target,trim(p_reason),case when p_duration is null then null else v_now+p_duration end,v_now,v_actor)
  on conflict(user_id) do update set reason=excluded.reason,expires=excluded.expires,created=excluded.created,created_by=excluded.created_by;
  insert into public.audit_log(actor,action,target,details,created) values(v_actor,'freeze',p_target,trim(p_reason),v_now);
end
$$;

create or replace function public.admin_unfreeze_user(p_target bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_target_role text;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is null then raise exception 'Нет доступа'; end if;
  select role into v_target_role from public.admin_roles where user_id=p_target;
  if v_target_role='admin' and v_role<>'owner' then raise exception 'Снять ограничение с администратора может только владелец'; end if;
  delete from public.freezes where user_id=p_target;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'unfreeze',p_target,'',extract(epoch from now())::bigint);
end
$$;

create or replace function public.admin_adjust_stars(p_target bigint,p_amount bigint,p_action text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_delta bigint; v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role is null then raise exception 'Нет доступа'; end if;
  if p_amount<1 or p_amount>1000000000 then raise exception 'Неверная сумма'; end if;
  if v_role='moderator' and p_amount>1000 then raise exception 'Лимит модератора — 1000 Брюли'; end if;
  if p_action not in ('credit','debit') then raise exception 'Неверная операция'; end if;
  v_delta:=case when p_action='credit' then p_amount else -p_amount end;
  update public.users set stars=stars+v_delta where id=p_target and (v_delta>0 or stars>=p_amount);
  if not found then raise exception 'Пользователь не найден или недостаточно средств'; end if;
  insert into public.tx(user_id,delta,reason,created)
  values(p_target,v_delta,case when v_delta>0 then 'Админ: начисление Брюли' else 'Админ: списание Брюли' end,v_now);
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'balance_'||p_action,p_target,p_amount::text,v_now);
end
$$;

create or replace function public.admin_set_verified(p_target bigint,p_verified boolean)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if coalesce(v_role,'') not in ('owner','admin') then raise exception 'Недостаточно прав'; end if;
  update public.users set verified=case when p_verified then 1 else 0 end where id=p_target;
  if not found then raise exception 'Пользователь не найден'; end if;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'verification',p_target,case when p_verified then 'on' else 'off' end,extract(epoch from now())::bigint);
end
$$;

create or replace function public.admin_set_badge(p_target bigint,p_badge text,p_remove boolean default false)
returns void language plpgsql security definer set search_path=public
as $$
declare v_actor bigint:=public.current_bruli_user_id(); v_role text; v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if v_role not in ('owner','admin') then raise exception 'Недостаточно прав'; end if;
  if p_badge is null or length(trim(p_badge))<1 or length(p_badge)>32 then raise exception 'Неверный значок'; end if;
  if p_remove then delete from public.user_badges where user_id=p_target and badge=trim(p_badge);
  else insert into public.user_badges(user_id,badge,granted_by,created) values(p_target,trim(p_badge),v_actor,v_now) on conflict do nothing; end if;
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'badge',p_target,(case when p_remove then 'remove ' else 'grant ' end)||trim(p_badge),v_now);
end
$$;

revoke all on function public.admin_set_role(bigint,text) from public;
revoke all on function public.admin_freeze_user(bigint,text,bigint) from public;
revoke all on function public.admin_unfreeze_user(bigint) from public;
revoke all on function public.admin_adjust_stars(bigint,bigint,text) from public;
revoke all on function public.admin_set_verified(bigint,boolean) from public;
revoke all on function public.admin_set_badge(bigint,text,boolean) from public;
grant execute on function public.admin_set_role(bigint,text) to authenticated;
grant execute on function public.admin_freeze_user(bigint,text,bigint) to authenticated;
grant execute on function public.admin_unfreeze_user(bigint) to authenticated;
grant execute on function public.admin_adjust_stars(bigint,bigint,text) to authenticated;
grant execute on function public.admin_set_verified(bigint,boolean) to authenticated;
grant execute on function public.admin_set_badge(bigint,text,boolean) to authenticated;

-- Apply freezes consistently to direct native-client write paths.
create or replace function public.is_bruli_frozen()
returns boolean language sql stable security definer
set search_path=public
as $$
  select exists(
    select 1 from public.freezes
    where user_id=public.current_bruli_user_id()
      and (expires is null or expires>extract(epoch from now())::bigint)
  )
$$;
revoke all on function public.is_bruli_frozen() from public;
grant execute on function public.is_bruli_frozen() to authenticated;

drop policy if exists bruli_chats_create on public.chats;
create policy bruli_chats_create on public.chats for insert to authenticated
with check (owner=public.current_bruli_user_id() and not public.is_bruli_frozen());

drop policy if exists bruli_messages_insert on public.messages;
create policy bruli_messages_insert on public.messages for insert to authenticated
with check (sender=public.current_bruli_user_id() and not public.is_bruli_frozen()
  and public.is_chat_member(chat_id)
  and (not exists(select 1 from public.chats c where c.id=chat_id and c.type='channel')
       or public.is_chat_admin(chat_id)));

drop policy if exists bruli_files_insert on public.files;
create policy bruli_files_insert on public.files for insert to authenticated
with check (owner=public.current_bruli_user_id() and not public.is_bruli_frozen());

drop policy if exists bruli_stories_insert on public.stories;
create policy bruli_stories_insert on public.stories for insert to authenticated
with check (user_id=public.current_bruli_user_id() and not public.is_bruli_frozen());

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (bucket_id='bruligram-media' and (
  (storage.foldername(name))[1]=public.current_bruli_user_id()::text
  or exists(
    select 1 from public.files f
    join public.messages m on m.file_id=f.id
    where f.path=name and public.is_chat_member(m.chat_id)
  )
));

create or replace function public.admin_mint_gift(
  p_target bigint,p_kind text,p_model integer,p_backdrop integer,p_symbol integer
)
returns bigint language plpgsql security definer set search_path=public
as $$
declare
  v_actor bigint:=public.current_bruli_user_id();
  v_role text;
  v_offer public.gift_catalog%rowtype;
  v_supply bigint;
  v_serial bigint;
  v_model integer:=p_model;
  v_backdrop integer:=p_backdrop;
  v_symbol integer:=p_symbol;
  v_rarity text;
  v_probability numeric;
  v_model_weights integer[]:=array[450,300,150,80,20];
  v_backdrop_weights integer[]:=array[100,95,90,85,80,75,70,65,60,55,50,48,46,44,42,40,38,36,34,32,30,28,26,24,22,20,18,16,14,12];
  v_symbol_weights integer[]:=array[100,96,92,88,84,80,76,72,68,64,60,56,52,48,44,40,36,32,28,24,20,18,16,14,12,10,8,6,4,2];
  v_id bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  select role into v_role from public.admin_roles where user_id=v_actor;
  if coalesce(v_role,'') not in ('owner','admin') then raise exception 'Только владелец или администратор может выпускать NFT'; end if;
  if not exists(select 1 from public.users where id=p_target) then raise exception 'Пользователь не найден'; end if;
  if p_kind='black_edition' then
    v_supply:=100; v_model:=1; v_backdrop:=10; v_symbol:=7; v_rarity:='Black Edition';
  else
    select * into v_offer from public.gift_catalog where kind=p_kind;
    if not found then raise exception 'Неизвестный тип NFT'; end if;
    v_supply:=v_offer.supply;
    if v_model not between 0 and 4 or v_backdrop not between 0 and 29 or v_symbol not between 0 and 29 then
      raise exception 'Неверные traits NFT';
    end if;
  end if;
  if (select count(*) from public.gifts where kind=p_kind)>=v_supply then raise exception 'Тираж исчерпан'; end if;
  select coalesce(max(serial),0)+1 into v_serial from public.gifts where kind=p_kind;
  if p_kind<>'black_edition' then
    v_probability:=(v_model_weights[v_model+1]::numeric/ 1000)
      *(v_backdrop_weights[v_backdrop+1]::numeric/ 1395)
      *(v_symbol_weights[v_symbol+1]::numeric/ 1350);
    v_rarity:=case when v_probability>=0.0025 then 'Common'
      when v_probability>=0.0015 then 'Uncommon'
      when v_probability>=0.0007 then 'Rare'
      when v_probability>=0.0003 then 'Epic'
      when v_probability>=0.0001 then 'Legendary' else 'Mythic' end;
  end if;
  insert into public.gifts(kind,owner,sender,serial,model,backdrop,symbol,created,rarity)
  values(p_kind,p_target,null,v_serial,v_model,v_backdrop,v_symbol,v_now,v_rarity)
  returning id into v_id;
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(v_id,null,p_target,'mint',v_now);
  insert into public.audit_log(actor,action,target,details,created)
  values(v_actor,'mint_collectible',p_target,p_kind||' #'||v_serial||'; traits '||v_model||'/'||v_backdrop||'/'||v_symbol,v_now);
  return v_id;
end
$$;
revoke all on function public.admin_mint_gift(bigint,text,integer,integer,integer) from public;
grant execute on function public.admin_mint_gift(bigint,text,integer,integer,integer) to authenticated;

create or replace function public.bruli_collectible_rarity(p_model integer,p_backdrop integer,p_symbol integer,p_kind text)
returns text language plpgsql immutable
as $$
declare
  v_probability numeric;
  v_model_weights integer[]:=array[450,300,150,80,20];
  v_backdrop_weights integer[]:=array[100,95,90,85,80,75,70,65,60,55,50,48,46,44,42,40,38,36,34,32,30,28,26,24,22,20,18,16,14,12];
  v_symbol_weights integer[]:=array[100,96,92,88,84,80,76,72,68,64,60,56,52,48,44,40,36,32,28,24,20,18,16,14,12,10,8,6,4,2];
begin
  if p_kind='black_edition' then return 'Black Edition'; end if;
  if p_model not between 0 and 4 or p_backdrop not between 0 and 29 or p_symbol not between 0 and 29 then
    raise exception 'Неверные traits NFT';
  end if;
  v_probability:=(v_model_weights[p_model+1]::numeric/1000)
    *(v_backdrop_weights[p_backdrop+1]::numeric/1395)
    *(v_symbol_weights[p_symbol+1]::numeric/1350);
  return case when v_probability>=0.0025 then 'Common'
    when v_probability>=0.0015 then 'Uncommon'
    when v_probability>=0.0007 then 'Rare'
    when v_probability>=0.0003 then 'Epic'
    when v_probability>=0.0001 then 'Legendary' else 'Mythic' end;
end
$$;

create or replace function public.upgrade_gift_to_nft(p_gift_id bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_kind text;
  v_offer public.gift_catalog%rowtype;
  v_serial bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select kind into v_kind from public.gifts
  where id=p_gift_id and owner=v_user and serial is null and sender is not null for update;
  if not found then raise exception 'Этот подарок нельзя улучшить'; end if;
  select * into v_offer from public.gift_catalog where kind=v_kind;
  if not found then raise exception 'Не найден каталог traits'; end if;
  select coalesce(max(serial),0)+1 into v_serial from public.gifts where kind=v_kind;
  update public.gifts set serial=v_serial,model=v_offer.model,backdrop=v_offer.backdrop,
    symbol=v_offer.symbol,rarity=public.bruli_collectible_rarity(v_offer.model,v_offer.backdrop,v_offer.symbol,v_kind)
  where id=p_gift_id;
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(p_gift_id,v_user,v_user,'upgrade',v_now);
end
$$;
revoke all on function public.bruli_collectible_rarity(integer,integer,integer,text) from public;
revoke all on function public.upgrade_gift_to_nft(bigint) from public;
grant execute on function public.bruli_collectible_rarity(integer,integer,integer,text) to authenticated;
grant execute on function public.upgrade_gift_to_nft(bigint) to authenticated;

-- Reactions and poll votes are visible to everyone in the chat; each user can only change their own.
drop policy if exists bruli_reactions_access on public.reactions;
create policy bruli_reactions_read on public.reactions for select to authenticated
using (exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_reactions_insert on public.reactions for insert to authenticated
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_reactions_delete on public.reactions for delete to authenticated
using (user_id=public.current_bruli_user_id());

drop policy if exists bruli_votes_access on public.votes;
create policy bruli_votes_read on public.votes for select to authenticated
using (exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_votes_insert on public.votes for insert to authenticated
with check (user_id=public.current_bruli_user_id() and exists(select 1 from public.messages m where m.id=message_id and public.is_chat_member(m.chat_id)));
create policy bruli_votes_update on public.votes for update to authenticated
using (user_id=public.current_bruli_user_id()) with check (user_id=public.current_bruli_user_id());
create policy bruli_votes_delete on public.votes for delete to authenticated
using (user_id=public.current_bruli_user_id());

-- Story media is readable by signed-in users while the story is active.
drop policy if exists bruli_files_read on public.files;
create policy bruli_files_read on public.files for select to authenticated
using (owner=public.current_bruli_user_id() or exists(
  select 1 from public.messages m where m.file_id=id and public.is_chat_member(m.chat_id)
) or exists(
  select 1 from public.stories s where s.file_id=id and s.created>extract(epoch from now())::bigint-86400
));

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (bucket_id='bruligram-media' and (
  (storage.foldername(name))[1]=public.current_bruli_user_id()::text
  or exists(
    select 1 from public.files f join public.messages m on m.file_id=f.id
    where f.path=name and public.is_chat_member(m.chat_id)
  )
  or exists(
    select 1 from public.files f join public.stories s on s.file_id=f.id
    where f.path=name and s.created>extract(epoch from now())::bigint-86400
  )
));

drop policy if exists bruli_stories_insert on public.stories;
create policy bruli_stories_insert on public.stories for insert to authenticated
with check (user_id=public.current_bruli_user_id() and not public.is_bruli_frozen()
  and file_id is not null and exists(select 1 from public.files f where f.id=file_id and f.owner=public.current_bruli_user_id()));

-- Username marketplace: all balances and auctions are settled atomically in PostgreSQL.
create or replace function public.buy_name(p_id bigint,p_expected_price bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_owner bigint;
  v_price bigint;
  v_auction bigint;
  v_value text;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner,price,auction_end,value into v_owner,v_price,v_auction,v_value
  from public.names where id=p_id for update;
  if not found or v_price is null or v_auction is not null or v_owner=v_user then raise exception 'Лот недоступен для покупки'; end if;
  if v_price<>p_expected_price then raise exception 'Цена изменилась, обнови маркет'; end if;
  update public.users set stars=stars-v_price where id=v_user and stars>=v_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  if v_owner is not null then
    update public.users set stars=stars+v_price where id=v_owner;
    insert into public.tx(user_id,delta,reason,created) values(v_owner,v_price,'Продажа '||v_value,v_now);
  end if;
  update public.names set owner=v_user,active=0,price=null where id=p_id;
  insert into public.tx(user_id,delta,reason,created) values(v_user,-v_price,'Покупка '||v_value,v_now);
end
$$;

create or replace function public.bid_name(p_id bigint,p_amount bigint)
returns void language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_owner bigint;
  v_price bigint;
  v_end bigint;
  v_top bigint;
  v_bidder bigint;
  v_value text;
  v_min bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner,price,auction_end,top_bid,bidder,value into v_owner,v_price,v_end,v_top,v_bidder,v_value
  from public.names where id=p_id for update;
  if not found or v_end is null or v_end<=v_now or v_owner=v_user then raise exception 'Аукцион недоступен'; end if;
  v_min:=case when v_top is null then v_price else v_top+greatest(1,v_top/20) end;
  if p_amount<v_min or p_amount>1000000000 then raise exception 'Минимальная ставка: %', v_min; end if;
  if v_bidder is not null then
    update public.users set stars=stars+v_top where id=v_bidder;
    insert into public.tx(user_id,delta,reason,created) values(v_bidder,v_top,'Возврат ставки: '||v_value,v_now);
  end if;
  update public.users set stars=stars-p_amount where id=v_user and stars>=p_amount;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  update public.names set top_bid=p_amount,bidder=v_user where id=p_id;
  insert into public.tx(user_id,delta,reason,created) values(v_user,-p_amount,'Ставка: '||v_value,v_now);
end
$$;

create or replace function public.set_name_sale(p_id bigint,p_price bigint,p_auction_hours integer default null)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_bidder bigint; v_owner bigint; v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  select owner,bidder into v_owner,v_bidder from public.names where id=p_id for update;
  if not found or v_owner is distinct from v_user then raise exception 'Это не твой username'; end if;
  if v_bidder is not null then raise exception 'Уже есть ставки, отменить нельзя'; end if;
  if p_price is not null and (p_price<1 or p_price>1000000000) then raise exception 'Неверная цена'; end if;
  if p_auction_hours is not null and (p_auction_hours<1 or p_auction_hours>168) then raise exception 'Аукцион: от 1 до 168 часов'; end if;
  update public.names set price=p_price,
    auction_end=case when p_price is not null and p_auction_hours is not null then v_now+p_auction_hours*3600 else null end,
    active=case when p_price is null then active else 0 end
  where id=p_id;
end
$$;

create or replace function public.toggle_name(p_id bigint,p_on boolean)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_owner bigint; v_price bigint;
begin
  select owner,price into v_owner,v_price from public.names where id=p_id;
  if not found or v_owner is distinct from v_user or v_price is not null then raise exception 'Сначала сними username с продажи'; end if;
  update public.names set active=case when p_on then 1 else 0 end where id=p_id;
end
$$;

create or replace function public.mint_name(p_value text)
returns bigint language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_value text:=lower(ltrim(trim(coalesce(p_value,'')),'@')); v_id bigint; v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if v_value !~ '^[a-z0-9_]{5,32}$' then raise exception 'Username: 5–32 символа, латиница, цифры и _'; end if;
  if exists(select 1 from public.names where value=v_value) then raise exception 'Username уже занят'; end if;
  update public.users set stars=stars-1000 where id=v_user and stars>=1000;
  if not found then raise exception 'Для выпуска нужно 1000 Брюли'; end if;
  insert into public.names(type,value,owner) values('username',v_value,v_user) returning id into v_id;
  insert into public.tx(user_id,delta,reason,created) values(v_user,-1000,'Выпуск @'||v_value,v_now);
  return v_id;
end
$$;

create or replace function public.settle_name_auctions()
returns void language plpgsql security definer set search_path=public
as $$
declare n record; v_now bigint:=extract(epoch from now())::bigint;
begin
  for n in select * from public.names where auction_end is not null and auction_end<=v_now for update loop
    if n.bidder is not null then
      if n.owner is not null then
        update public.users set stars=stars+n.top_bid where id=n.owner;
        insert into public.tx(user_id,delta,reason,created) values(n.owner,n.top_bid,'Аукцион: '||n.value,v_now);
      end if;
      update public.names set owner=n.bidder,active=0,price=null,auction_end=null,top_bid=null,bidder=null where id=n.id;
    else
      update public.names set auction_end=null,price=case when owner is null then price end where id=n.id;
    end if;
  end loop;
end
$$;

revoke all on function public.buy_name(bigint,bigint) from public;
revoke all on function public.bid_name(bigint,bigint) from public;
revoke all on function public.set_name_sale(bigint,bigint,integer) from public;
revoke all on function public.toggle_name(bigint,boolean) from public;
revoke all on function public.mint_name(text) from public;
revoke all on function public.settle_name_auctions() from public;
grant execute on function public.buy_name(bigint,bigint) to authenticated;
grant execute on function public.bid_name(bigint,bigint) to authenticated;
grant execute on function public.set_name_sale(bigint,bigint,integer) to authenticated;
grant execute on function public.toggle_name(bigint,boolean) to authenticated;
grant execute on function public.mint_name(text) to authenticated;
grant execute on function public.settle_name_auctions() to authenticated;

-- Keep sensitive membership roles and message pin state behind validated RPCs.
revoke update(pinned) on public.messages from authenticated;
grant update(text,edited) on public.messages to authenticated;
revoke update(role) on public.members from authenticated;
grant update(pinned,muted,archived,last_read) on public.members to authenticated;

create or replace function public.pin_message(p_message_id bigint,p_on boolean)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_chat bigint; v_type text;
begin
  select m.chat_id,c.type into v_chat,v_type
  from public.messages m join public.chats c on c.id=m.chat_id
  where m.id=p_message_id;
  if not found or not public.is_chat_member(v_chat) then raise exception 'Сообщение не найдено'; end if;
  if v_type in ('group','channel') and not public.is_chat_admin(v_chat) then
    raise exception 'Закреплять сообщения может только администратор';
  end if;
  update public.messages set pinned=case when p_on then 1 else 0 end where id=p_message_id;
end
$$;

create or replace function public.set_chat_member_role(p_chat_id bigint,p_target_user_id bigint,p_role text)
returns void language plpgsql security definer set search_path=public
as $$
declare v_user bigint:=public.current_bruli_user_id(); v_owner bigint; v_current text;
begin
  if not public.is_chat_admin(p_chat_id) then raise exception 'Недостаточно прав'; end if;
  select owner into v_owner from public.chats where id=p_chat_id;
  select role into v_current from public.members where chat_id=p_chat_id and user_id=p_target_user_id;
  if v_current is null then raise exception 'Участник не найден'; end if;
  if p_target_user_id=v_owner or p_role='owner' then raise exception 'Нельзя менять владельца'; end if;
  if p_role not in ('member','admin') then raise exception 'Неверная роль'; end if;
  if v_user<>v_owner and (p_role='admin' or v_current='admin') then raise exception 'Назначать администраторов может только владелец'; end if;
  update public.members set role=p_role where chat_id=p_chat_id and user_id=p_target_user_id;
end
$$;

revoke all on function public.pin_message(bigint,boolean) from public;
revoke all on function public.set_chat_member_role(bigint,bigint,text) from public;
grant execute on function public.pin_message(bigint,boolean) to authenticated;
grant execute on function public.set_chat_member_role(bigint,bigint,text) to authenticated;

create or replace function public.send_regular_gift(
  p_target_user_id bigint,p_kind text,p_note text default '',p_anonymous boolean default false
)
returns bigint language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_offer public.gift_catalog%rowtype;
  v_gift_id bigint;
  v_chat_id bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  if public.is_bruli_frozen() then raise exception 'Аккаунт временно ограничен'; end if;
  if p_target_user_id=v_user or not exists(select 1 from public.users where id=p_target_user_id) then raise exception 'Получатель не найден'; end if;
  if exists(select 1 from public.blocks where (user_id=v_user and blocked=p_target_user_id) or (user_id=p_target_user_id and blocked=v_user)) then
    raise exception 'Подарок этому пользователю недоступен';
  end if;
  if p_kind='black_edition' then raise exception 'Этот предмет нельзя купить как обычный подарок'; end if;
  select * into v_offer from public.gift_catalog where kind=p_kind;
  if not found then raise exception 'Неизвестный подарок'; end if;
  if (select count(*) from public.gifts where kind=p_kind)>=v_offer.supply then raise exception 'Подарок распродан'; end if;
  if length(coalesce(p_note,''))>128 then raise exception 'Подпись слишком длинная'; end if;
  update public.users set stars=stars-v_offer.base_price where id=v_user and stars>=v_offer.base_price;
  if not found then raise exception 'Недостаточно Брюли'; end if;
  insert into public.gifts(kind,owner,sender,serial,model,backdrop,symbol,price,note,anonymous,created,rarity)
  values(p_kind,p_target_user_id,v_user,null,0,0,0,0,coalesce(p_note,''),case when p_anonymous then 1 else 0 end,v_now,'Common')
  returning id into v_gift_id;
  insert into public.tx(user_id,delta,reason,created)
  values(v_user,-v_offer.base_price,'Подарок «'||v_offer.title||'»',v_now);
  insert into public.gift_history(gift_id,from_user,to_user,action,created)
  values(v_gift_id,case when p_anonymous then null else v_user end,p_target_user_id,'gift',v_now);
  if not p_anonymous then
    v_chat_id:=public.open_private_chat(p_target_user_id);
    insert into public.messages(chat_id,sender,kind,text,created,extra)
    values(v_chat_id,v_user,'gift',coalesce(p_note,''),v_now,jsonb_build_object('gift_id',v_gift_id)::text);
  end if;
  return v_gift_id;
end
$$;

create or replace function public.convert_regular_gift(p_gift_id bigint)
returns bigint language plpgsql security definer set search_path=public
as $$
declare
  v_user bigint:=public.current_bruli_user_id();
  v_kind text;
  v_value bigint;
  v_now bigint:=extract(epoch from now())::bigint;
begin
  select g.kind,c.convert_value into v_kind,v_value
  from public.gifts g join public.gift_catalog c on c.kind=g.kind
  where g.id=p_gift_id and g.owner=v_user and g.serial is null and g.sender is not null
  for update of g;
  if not found then raise exception 'Этот подарок нельзя обменять'; end if;
  delete from public.gifts where id=p_gift_id;
  update public.users set stars=stars+v_value where id=v_user;
  insert into public.tx(user_id,delta,reason,created)
  values(v_user,v_value,'Обмен подарка на Брюли',v_now);
  return v_value;
end
$$;

revoke all on function public.send_regular_gift(bigint,text,text,boolean) from public;
revoke all on function public.convert_regular_gift(bigint) from public;
grant execute on function public.send_regular_gift(bigint,text,text,boolean) to authenticated;
grant execute on function public.convert_regular_gift(bigint) to authenticated;

create or replace function public.touch_bruligram_presence()
returns void language plpgsql security definer set search_path=public
as $$
begin
  update public.users set last_seen=extract(epoch from now())::bigint
  where id=public.current_bruli_user_id();
end
$$;
revoke all on function public.touch_bruligram_presence() from public;
grant execute on function public.touch_bruligram_presence() to authenticated;
