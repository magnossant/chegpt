-- CHEGPT: initial schema, roles, RLS, atomic one-request workflow and private storage.
create extension if not exists pgcrypto;
create type public.app_role as enum ('user','admin');
create type public.conversation_status as enum ('pending','in_progress','answered','archived');
create table public.profiles (
 id uuid primary key references auth.users(id) on delete cascade,
 role public.app_role not null default 'user',
 created_at timestamptz not null default now()
);
create table public.conversations (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null references public.profiles(id) on delete cascade,
 title text not null default 'Nueva conversación' check (char_length(title)<=100),
 status public.conversation_status not null default 'pending',
 request_used boolean not null default false,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table public.messages (
 id uuid primary key default gen_random_uuid(),
 conversation_id uuid not null references public.conversations(id) on delete cascade,
 author_id uuid not null references public.profiles(id),
 content text not null default '' check (char_length(content)<=20000),
 created_at timestamptz not null default now(),
 edited_at timestamptz,
 constraint message_has_body check (char_length(content)>0 or exists (select 1 from public.attachments where message_id=id))
);
-- Constraint above cannot reference a later table in PostgreSQL CHECK, so attachments-only messages are validated at API/RPC layer.
alter table public.messages drop constraint message_has_body;
create table public.attachments (
 id uuid primary key default gen_random_uuid(),
 message_id uuid not null references public.messages(id) on delete cascade,
 storage_path text not null unique,
 file_name text not null check (char_length(file_name)<=255),
 mime_type text not null,
 size_bytes bigint not null check (size_bytes>0 and size_bytes<=10485760),
 created_at timestamptz not null default now()
);
create table public.reactions (
 message_id uuid not null references public.messages(id) on delete cascade,
 user_id uuid not null references public.profiles(id) on delete cascade,
 value text not null check (value in ('like','dislike')),
 created_at timestamptz not null default now(),
 primary key(message_id,user_id)
);
create table public.terms_acceptances (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 terms_version text not null,
 accepted_at timestamptz not null default now()
);
create index conversations_owner_updated on public.conversations(owner_id,updated_at desc);
create index messages_conversation_created on public.messages(conversation_id,created_at);

create function public.touch_conversation() returns trigger language plpgsql set search_path=public as $$
begin update public.conversations set updated_at=now() where id=coalesce(new.conversation_id,old.conversation_id); return coalesce(new,old); end $$;
create trigger messages_touch_conversation after insert or update or delete on public.messages for each row execute function public.touch_conversation();
create function public.new_profile() returns trigger language plpgsql security definer set search_path=public as $$
begin insert into public.profiles(id,role) values(new.id,'user') on conflict(id) do nothing; return new; end $$;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.new_profile();

create function public.is_admin() returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles where id=auth.uid() and role='admin') $$;
create function public.create_conversation() returns public.conversations language plpgsql security definer set search_path=public as $$
declare c public.conversations;
begin if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role='user') then raise exception 'not authorized'; end if; insert into public.conversations(owner_id) values(auth.uid()) returning * into c; return c; end $$;
create function public.rename_conversation(p_conversation_id uuid,p_title text) returns void language plpgsql security definer set search_path=public as $$
begin if char_length(trim(p_title))<1 or char_length(p_title)>100 then raise exception 'invalid title'; end if; update public.conversations set title=trim(p_title),updated_at=now() where id=p_conversation_id and owner_id=auth.uid() and exists(select 1 from public.profiles where id=auth.uid() and role='user'); if not found then raise exception 'not authorized'; end if; end $$;
create function public.delete_conversation(p_conversation_id uuid) returns void language plpgsql security definer set search_path=public as $$
begin delete from public.conversations where id=p_conversation_id and owner_id=auth.uid() and exists(select 1 from public.profiles where id=auth.uid() and role='user'); if not found then raise exception 'not authorized'; end if; end $$;
create function public.submit_user_request(p_conversation_id uuid,p_content text,p_attachments jsonb default '[]'::jsonb) returns public.messages language plpgsql security definer set search_path=public as $$
declare c public.conversations; m public.messages; a jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles where id=auth.uid() and role='user') then raise exception 'not authorized'; end if;
 if char_length(trim(coalesce(p_content,'')))=0 and (p_attachments is null or jsonb_array_length(p_attachments)=0) then raise exception 'empty request'; end if;
 if char_length(p_content)>20000 or jsonb_array_length(coalesce(p_attachments,'[]'::jsonb))>5 then raise exception 'request too large'; end if;
 select * into c from public.conversations where id=p_conversation_id and owner_id=auth.uid() for update;
 if not found or c.request_used then raise exception 'one request per conversation'; end if;
 if not exists(select 1 from public.terms_acceptances where user_id=auth.uid()) then raise exception 'terms must be accepted'; end if;
 update public.conversations set request_used=true,status='pending',updated_at=now() where id=c.id;
 insert into public.messages(conversation_id,author_id,content) values(c.id,auth.uid(),coalesce(p_content,'')) returning * into m;
 for a in select * from jsonb_array_elements(coalesce(p_attachments,'[]'::jsonb)) loop
  if (a->>'path') not like auth.uid()::text||'/%' or (a->>'type') not in ('image/jpeg','image/png','image/webp','application/pdf','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/plain') or (a->>'size')::bigint>10485760 then raise exception 'invalid attachment'; end if;
  insert into public.attachments(message_id,storage_path,file_name,mime_type,size_bytes) values(m.id,a->>'path',left(a->>'name',255),a->>'type',(a->>'size')::bigint);
 end loop;
 return m;
end $$;

alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.attachments enable row level security;
alter table public.reactions enable row level security;
alter table public.terms_acceptances enable row level security;
create policy profile_self_read on public.profiles for select to authenticated using(id=auth.uid() or public.is_admin());
create policy conversations_read on public.conversations for select to authenticated using(owner_id=auth.uid() or public.is_admin());
create policy conversations_admin_update on public.conversations for update to authenticated using(public.is_admin()) with check(public.is_admin());
create policy messages_read on public.messages for select to authenticated using(exists(select 1 from public.conversations c where c.id=conversation_id and (c.owner_id=auth.uid() or public.is_admin())));
create policy messages_admin_insert on public.messages for insert to authenticated with check(public.is_admin() and author_id=auth.uid());
create policy messages_admin_update on public.messages for update to authenticated using(public.is_admin()) with check(public.is_admin());
create policy messages_admin_delete on public.messages for delete to authenticated using(public.is_admin());
create policy attachments_read on public.attachments for select to authenticated using(exists(select 1 from public.messages m join public.conversations c on c.id=m.conversation_id where m.id=message_id and (c.owner_id=auth.uid() or public.is_admin())));
create policy attachments_admin_insert on public.attachments for insert to authenticated with check(public.is_admin());
create policy reactions_read on public.reactions for select to authenticated using(user_id=auth.uid() or public.is_admin());
create policy reactions_self_insert on public.reactions for insert to authenticated with check(user_id=auth.uid() and exists(select 1 from public.messages m join public.conversations c on c.id=m.conversation_id where m.id=message_id and c.owner_id=auth.uid() and m.author_id<>auth.uid()));
create policy reactions_self_update on public.reactions for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
create policy terms_self_read on public.terms_acceptances for select to authenticated using(user_id=auth.uid() or public.is_admin());
create policy terms_self_insert on public.terms_acceptances for insert to authenticated with check(user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='user'));
create policy terms_self_update on public.terms_acceptances for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
-- Grant only operations required by policies; no client inserts or updates to request_used/owner/role.
grant select on public.profiles,public.conversations,public.messages,public.attachments,public.reactions,public.terms_acceptances to authenticated;
grant update(status) on public.conversations to authenticated;
grant insert,update,delete on public.messages to authenticated;
grant insert on public.attachments to authenticated;
grant select,insert,update on public.reactions,public.terms_acceptances to authenticated;
grant execute on function public.create_conversation(),public.rename_conversation(uuid,text),public.delete_conversation(uuid),public.submit_user_request(uuid,text,jsonb) to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('private-files','private-files',false,10485760,array['image/jpeg','image/png','image/webp','application/pdf','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet','text/plain']) on conflict(id) do nothing;
create policy private_file_insert on storage.objects for insert to authenticated with check(bucket_id='private-files' and (storage.foldername(name))[1]=auth.uid()::text);
create policy private_file_read on storage.objects for select to authenticated using(bucket_id='private-files' and ((storage.foldername(name))[1]=auth.uid()::text or public.is_admin()));
create policy private_file_delete on storage.objects for delete to authenticated using(bucket_id='private-files' and public.is_admin());
-- Realtime replication; if publication already contains a table, skip that addition.
do $$ begin
  alter publication supabase_realtime add table public.conversations;
exception when duplicate_object then null; when others then if sqlerrm not ilike '%already member%' then raise; end if;
end $$;
do $$ begin
  alter publication supabase_realtime add table public.messages;
exception when duplicate_object then null; when others then if sqlerrm not ilike '%already member%' then raise; end if;
end $$;
