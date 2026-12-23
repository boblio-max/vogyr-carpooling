create function private.vogyr_club_staff_ids(p_club text) returns table(user_id uuid) language sql stable security definer set search_path='' as $$
  select s.id from public.users s where private.vogyr_can_see_club(auth.uid(), p_club) and s.club=p_club and s.role in ('coach','admin') $$;
create function public.vogyr_club_staff_ids(p_club text) returns table(user_id uuid) language sql stable security invoker set search_path='' as $$
  select s.user_id from private.vogyr_club_staff_ids(p_club) s $$;
revoke all on function private.vogyr_club_staff_ids(text), public.vogyr_club_staff_ids(text) from public, anon;
grant execute on function private.vogyr_club_staff_ids(text), public.vogyr_club_staff_ids(text) to authenticated, service_role;
