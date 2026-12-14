-- Allow signed-in users to view only avatar media explicitly published on public profiles.
-- All other private uploads remain restricted to their owner or chat participants.
drop policy if exists bruli_files_read on public.files;
create policy bruli_files_read on public.files for select to authenticated
using (
  owner=public.current_bruli_user_id()
  or exists(select 1 from public.users u where u.avatar=id)
  or exists(select 1 from public.messages m where m.file_id=id and public.is_chat_member(m.chat_id))
);

drop policy if exists bruli_storage_read on storage.objects;
create policy bruli_storage_read on storage.objects for select to authenticated
using (
  bucket_id='bruligram-media'
  and (
    (storage.foldername(name))[1]=public.current_bruli_user_id()::text
    or exists (
      select 1 from public.files f
      join public.users u on u.avatar=f.id
      where f.path='storage:' || name
    )
  )
);
