-- Additive hardening on top of 009. WARNING: re-running 009 removes these.
create function private.vogyr_is_client() returns boolean language sql stable set search_path='' as $$
  select auth.uid() is not null and coalesce(current_setting('vogyr.internal', true),'') <> 'on' $$;

-- 1. Club membership is assigned by admins only
create function private.vogyr_lock_club() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if private.vogyr_is_client() and not private.vogyr_is_admin(auth.uid()) then
    if tg_op='INSERT' then new.club := ''; else new.club := old.club; end if;
  end if;
  return new;
end $$;
create trigger trg_z_lock_club before insert or update on public.users for each row execute function private.vogyr_lock_club();

create function private.vogyr_ride_club() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if private.vogyr_is_client() and not private.vogyr_is_admin(auth.uid()) then
    new.club := coalesce((select u.club from public.users u where u.id=auth.uid()),'');
  end if;
  return new;
end $$;
create trigger trg_z_ride_club before insert on public.rides for each row execute function private.vogyr_ride_club();

create function private.vogyr_lock_player() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if private.vogyr_is_client() and not private.vogyr_is_admin(auth.uid())
     and not private.vogyr_is_staff_of_club(auth.uid(), old.club) then
    new.club := old.club; new.team := old.team; new.user_id := old.user_id; new.is_active := old.is_active;
  end if;
  return new;
end $$;
create trigger trg_z_lock_player before update on public.players for each row execute function private.vogyr_lock_player();

-- 2. Reads
create function private.vogyr_has_request(p_ride uuid, uid uuid) returns boolean language sql stable security definer set search_path='' as $$
  select uid is not null and exists (select 1 from public.requests r where r.ride_id=p_ride and r.rider_id=uid) $$;

alter policy rides_select_auth on public.rides using (
  driver_id = auth.uid() or private.vogyr_is_admin(auth.uid())
  or private.vogyr_can_see_club(auth.uid(), club) or private.vogyr_has_request(id, auth.uid()));
alter policy users_select_visible on public.users using (
  id = auth.uid() or private.vogyr_is_admin(auth.uid()) or private.vogyr_is_staff_of_club(auth.uid(), club));
alter policy players_select_club_or_self on public.players using (
  user_id = auth.uid() or private.vogyr_is_admin(auth.uid()) or private.vogyr_is_staff_of_club(auth.uid(), club));

-- 3. Requests: club boundary, approval reset on reassignment, no joining started trips
create function private.vogyr_requests_harden() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then
    if private.vogyr_is_client() and not private.vogyr_is_admin(auth.uid())
       and not exists (select 1 from public.rides rd where rd.id=new.ride_id and private.vogyr_can_see_club(auth.uid(), rd.club)) then
      raise exception 'Ride not found';
    end if;
    return new;
  end if;
  if new.ride_id is distinct from old.ride_id or new.driver_id is distinct from old.driver_id then
    if old.parent_approval_status is distinct from 'not_required' then
      new.parent_approval_status := 'pending';
      new.parent_approved_at := null;
    end if;
  end if;
  if new.status='accepted' and (old.status is distinct from 'accepted' or new.ride_id is distinct from old.ride_id)
     and exists (select 1 from public.trips t where t.ride_id=new.ride_id and t.status <> 'scheduled') then
    raise exception 'Trip has already started or finished';
  end if;
  return new;
end $$;
create trigger trg_z_requests_harden before insert or update on public.requests for each row execute function private.vogyr_requests_harden();

-- 4. Trip gate: applies to RPCs and direct writes
create function private.vogyr_trip_gate() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='INSERT' then
    if auth.uid() is not null and new.status is distinct from 'scheduled' then raise exception 'Invalid trip status transition'; end if;
    return new;
  end if;
  if new.status is distinct from old.status then
    if auth.uid() is not null and not coalesce(
         (old.status='scheduled' and new.status in ('en_route','cancelled'))
      or (old.status='en_route' and new.status in ('arrived','cancelled'))
      or (old.status='arrived' and new.status in ('completed','cancelled')), false) then
      raise exception 'Invalid trip status transition';
    end if;
    if new.status='en_route' and exists (select 1 from public.requests r where r.ride_id=new.ride_id and r.status='accepted'
         and coalesce(r.parent_approval_status,'') not in ('approved','not_required')) then
      raise exception 'Trip cannot start: a rider is missing parent approval';
    end if;
  end if;
  return new;
end $$;
create trigger trg_z_trip_gate before insert or update on public.trips for each row execute function private.vogyr_trip_gate();

-- 5. Temporary signup block until club approval exists
create function private.vogyr_block_signup() returns trigger language plpgsql set search_path='' as $$
begin
  if coalesce(current_setting('vogyr.allow_signup', true),'') <> 'on' then
    raise exception 'Signups are temporarily disabled';
  end if;
  return new;
end $$;
create trigger trg_vogyr_block_signup before insert on auth.users for each row execute function private.vogyr_block_signup();

revoke all on function private.vogyr_is_client(), private.vogyr_lock_club(), private.vogyr_ride_club(), private.vogyr_lock_player(),
  private.vogyr_has_request(uuid,uuid), private.vogyr_requests_harden(), private.vogyr_trip_gate(), private.vogyr_block_signup()
  from public, anon, authenticated;
grant execute on function private.vogyr_has_request(uuid,uuid) to authenticated, service_role;
