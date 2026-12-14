-- Prevent duplicate public.users rows when a legacy profile already owns the email.
create or replace function public.handle_bruligram_auth_user()
returns trigger language plpgsql security definer
set search_path = public
as $$
declare
  v_login text;
  v_name text;
  v_user_id bigint;
begin
  -- Link an existing unlinked profile with this email to the Auth identity.
  if new.email is not null then
    update public.users
       set supabase_uid = new.id
     where lower(email) = lower(new.email)
       and supabase_uid is null
    returning id into v_user_id;
  end if;

  -- Reuse a profile already linked to this Auth identity.
  if v_user_id is null then
    select id into v_user_id
      from public.users
     where supabase_uid = new.id
     limit 1;
    if v_user_id is not null then
      update public.users set email = new.email where id = v_user_id;
    end if;
  end if;

  -- Create a new profile only if no matching profile exists.
  if v_user_id is null then
    v_login := lower(coalesce(new.raw_user_meta_data ->> 'login', split_part(coalesce(new.email,''), '@', 1)));
    if v_login !~ '^[a-z][a-z0-9_]{2,31}$' then
      if tg_op='INSERT' and new.raw_user_meta_data ? 'login' then
        raise exception 'Username должен начинаться с латинской буквы и содержать 3–32 символа';
      end if;
      v_login := 'user_' || substr(replace(new.id::text, '-', ''), 1, 12);
    end if;

    if exists (select 1 from public.users where login = v_login and supabase_uid is distinct from new.id)
       or exists (select 1 from public.chats where username = v_login)
       or exists (select 1 from public.names where value = v_login) then
      if tg_op='INSERT' and new.raw_user_meta_data ? 'login' then
        raise exception 'Этот username уже занят';
      end if;
      v_login := left(v_login, 22) || '_' || substr(replace(new.id::text, '-', ''), 1, 8);
    end if;

    v_name := left(coalesce(nullif(new.raw_user_meta_data ->> 'name',''), v_login), 64);
    insert into public.users(login, name, email, supabase_uid, stars, created, last_seen)
    values(v_login, v_name, new.email, new.id, 5000,
           extract(epoch from now())::bigint, extract(epoch from now())::bigint)
    on conflict (supabase_uid) do update set email = excluded.email
    returning id into v_user_id;
  end if;

  -- Bootstrap owner and create the Saved chat idempotently.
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

-- Fire the update trigger for existing Auth users to link matching legacy profiles.
update auth.users set email = email;
