-- Leaderboard names, for the LIVE database. Safe to run twice.
-- Google puts the person's name in full_name/name, never display_name, so every
-- Google account joined a team under its email.

create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
    insert into public.users (id, email, display_name)
    values (new.id, new.email, coalesce(new.raw_user_meta_data ->> 'display_name',
                                        new.raw_user_meta_data ->> 'full_name',
                                        new.raw_user_meta_data ->> 'name'))
    on conflict (id) do nothing;
    return new;
end $$;

update public.users p
set display_name = coalesce(a.raw_user_meta_data ->> 'full_name', a.raw_user_meta_data ->> 'name')
from auth.users a
where a.id = p.id and p.display_name is null
  and coalesce(a.raw_user_meta_data ->> 'full_name', a.raw_user_meta_data ->> 'name') is not null;

-- Only rows still carrying the email fallback; a name someone set stays.
update org_members m
set display_name = p.display_name
from public.users p
where p.id = m.user_id and p.display_name is not null and m.display_name = p.email;
