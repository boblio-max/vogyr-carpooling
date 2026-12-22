
-- ===== PART 1 =====

-- ============================================================
-- Migration 009: Strict RLS, phone privacy, server authority
--
-- Replaces every legacy/duplicate public policy with strict,
-- authenticated-only policies. All SECURITY DEFINER logic lives
-- in the non-exposed `private` schema; public API RPC names are
-- SECURITY INVOKER wrappers.
--
-- Phone numbers (users.phone, rides.driver_phone,
-- requests.rider_phone) are not selectable directly by
-- anon/authenticated. They are readable only:
--   * by the owner of the profile (own phone via vogyr_my_phone())
--     and own trusted_contacts
--   * by request participants through vogyr_get_request_contact()
--     after BOTH conditions:
--       1. requests.status = 'accepted'           (driver accepted)
--       2. requests.parent_approval_status IN ('approved','not_required')
--
-- Safe to re-run.
-- ============================================================

-- 0. Drop triggers that depend on old public functions ----------------
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
DROP TRIGGER IF EXISTS trg_force_reverify ON public.driver_verifications;
DROP TRIGGER IF EXISTS on_trust_score_change ON public.user_trust_scores;
DROP TRIGGER IF EXISTS trg_protect_trust_scores ON public.user_trust_scores;

-- 1. Drop every existing policy in public -----------------------------
DO $drop_policies$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', r.policyname, r.schemaname, r.tablename);
  END LOOP;
END
$drop_policies$;

-- 2. Drop old public functions and private schema ---------------------
DROP SCHEMA IF EXISTS private CASCADE;

DROP FUNCTION IF EXISTS public.handle_new_user() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_accept_request(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_calculate_trust_score(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_can_see_club(uuid, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_can_see_user(uuid, uuid, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_cancel_ride(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_claim_admin(text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_decline_request(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_force_reverify() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_handle_new_user() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_is_admin(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_is_admin_of_club(uuid, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_is_staff_of_club(uuid, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_is_user_visible(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_my_role(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_notify(uuid, text, text, uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_parent_approval(uuid, boolean) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_protect_trust_scores() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_set_admin_code(text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_set_user_role(uuid, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_trip_transition(uuid, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_update_trust_level() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_get_request_contact(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_get_verified_drivers() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_my_phone() CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_recalculate_trust(uuid) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_review_verification_doc(uuid, text, text) CASCADE;
DROP FUNCTION IF EXISTS public.vogyr_upload_verification_doc(text, text, text) CASCADE;

-- 3. Private schema + helpers -----------------------------------------
CREATE SCHEMA private;
REVOKE ALL ON SCHEMA private FROM PUBLIC;
REVOKE ALL ON SCHEMA private FROM anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE FUNCTION private.vogyr_my_role(uid uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT u.role FROM public.users u WHERE u.id = uid
$$;

CREATE FUNCTION private.vogyr_is_admin(uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.users u WHERE u.id = uid AND u.role = 'admin'
  )
$$;

CREATE FUNCTION private.vogyr_is_staff_of_club(uid uuid, p_club text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND p_club IS NOT NULL AND p_club <> '' AND EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.id = uid AND u.role IN ('coach', 'admin') AND u.club = p_club
  )
$$;

CREATE FUNCTION private.vogyr_is_admin_of_club(uid uuid, p_club text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND p_club IS NOT NULL AND p_club <> '' AND EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.id = uid AND u.role = 'admin' AND u.club = p_club
  )
$$;

-- A club's data is visible to authenticated users who belong to that
-- same non-empty club (staff included). Cross-club browsing is closed.
CREATE FUNCTION private.vogyr_can_see_club(uid uuid, p_club text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND p_club IS NOT NULL AND p_club <> '' AND EXISTS (
    SELECT 1 FROM public.users u WHERE u.id = uid AND u.club = p_club
  )
$$;

CREATE FUNCTION private.vogyr_can_see_user(uid uuid, target_id uuid, target_club text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND (
    uid = target_id
    OR private.vogyr_is_admin(uid)
    OR (
      target_id IS NOT NULL
      AND target_club IS NOT NULL AND target_club <> ''
      AND EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.id = uid AND u.club IS NOT NULL AND u.club <> '' AND u.club = target_club
      )
    )
  )
$$;

CREATE FUNCTION private.vogyr_is_user_visible(target_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT COALESCE(
    (SELECT ts.trust_level IN ('trusted', 'unverified')
     FROM public.user_trust_scores ts WHERE ts.user_id = target_id),
    true
  )
$$;

CREATE FUNCTION private.vogyr_request_visible(req_id uuid, uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.requests rq
    LEFT JOIN public.rides rd ON rd.id = rq.ride_id
    WHERE rq.id = req_id AND (
      rq.rider_id = uid
      OR rq.driver_id = uid
      OR rd.driver_id = uid
      OR private.vogyr_is_admin(uid)
      OR (rd.club IS NOT NULL AND private.vogyr_is_staff_of_club(uid, rd.club))
    )
  )
$$;

CREATE FUNCTION private.vogyr_ride_participant(ride_id uuid, uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.rides rd
    WHERE rd.id = ride_id AND (
      rd.driver_id = uid
      OR private.vogyr_is_admin(uid)
      OR (rd.club IS NOT NULL AND private.vogyr_is_staff_of_club(uid, rd.club))
      OR EXISTS (
        SELECT 1 FROM public.requests rq
        WHERE rq.ride_id = rd.id AND rq.rider_id = uid AND rq.status = 'accepted'
      )
    )
  )
$$;

CREATE FUNCTION private.vogyr_can_manage_trip(ride_id uuid, uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.rides rd
    WHERE rd.id = ride_id AND (
      rd.driver_id = uid
      OR private.vogyr_is_admin(uid)
      OR (rd.club IS NOT NULL AND private.vogyr_is_staff_of_club(uid, rd.club))
    )
  )
$$;

CREATE FUNCTION private.vogyr_trip_visible(trip_id uuid, uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.trips t
    WHERE t.id = trip_id AND (
      t.driver_id = uid
      OR private.vogyr_ride_participant(t.ride_id, uid)
    )
  )
$$;

CREATE FUNCTION private.vogyr_attendance_visible(p_practice_id uuid, p_player_id uuid, uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.practices p
    JOIN public.players pl ON pl.id = p_player_id
    WHERE p.id = p_practice_id
      AND p.club IS NOT NULL AND p.club <> ''
      AND pl.club = p.club
      AND (
        private.vogyr_is_admin(uid)
        OR private.vogyr_is_staff_of_club(uid, p.club)
        OR (pl.user_id IS NOT NULL AND pl.user_id = uid)
      )
  )
$$;


-- ===== PART 2 =====

-- 4. Trigger functions (all SECURITY DEFINER, private schema) ---------

-- 4a. Auto-create profile row + trust row on auth.users insert.
CREATE FUNCTION private.vogyr_handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_role text;
  v_name text;
  v_avatar text;
BEGIN
  v_role := COALESCE(NEW.raw_user_meta_data->>'role', 'parent');
  IF v_role NOT IN ('parent', 'rider', 'driver') THEN
    v_role := 'parent';
  END IF;

  v_name := COALESCE(
    NULLIF(NEW.raw_user_meta_data->>'full_name', ''),
    NULLIF(NEW.raw_user_meta_data->>'name', ''),
    NULLIF(split_part(COALESCE(NEW.email, ''), '@', 1), ''),
    'User'
  );
  v_avatar := COALESCE(
    NULLIF(NEW.raw_user_meta_data->>'avatar_url', ''),
    NULLIF(NEW.raw_user_meta_data->>'picture', ''),
    ''
  );

  INSERT INTO public.users (id, email, "fullName", role, avatar, phone, address, club, team)
  VALUES (NEW.id, COALESCE(NEW.email, ''), v_name, v_role, v_avatar, '', '', '', '')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.user_trust_scores (user_id, trust_level, trust_score, email_verified)
  VALUES (NEW.id, 'unverified', 20, (NEW.email IS NOT NULL AND NEW.email <> ''))
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

-- 4b. Freeze privileged trust-score columns for non-admin clients.
CREATE FUNCTION private.vogyr_protect_trust_scores()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF current_setting('vogyr.internal', true) = 'on'
     OR auth.uid() IS NULL
     OR private.vogyr_is_admin(auth.uid()) THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  NEW.trust_score := OLD.trust_score;
  NEW.trust_level := OLD.trust_level;
  NEW.id_document_uploaded := OLD.id_document_uploaded;
  NEW.id_document_verified := OLD.id_document_verified;
  NEW.admin_review_status := OLD.admin_review_status;
  NEW.admin_note := OLD.admin_note;
  NEW.background_check_status := OLD.background_check_status;
  NEW.email_verified := OLD.email_verified;
  NEW.phone_verified := OLD.phone_verified;
  NEW.profile_complete := OLD.profile_complete;
  NEW.verified_at := OLD.verified_at;
  NEW.flagged_reasons := OLD.flagged_reasons;
  NEW.user_id := OLD.user_id;
  NEW.created_at := OLD.created_at;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- 4c. Driver verification: non-admin submissions always land pending.
CREATE FUNCTION private.vogyr_force_reverify()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF current_setting('vogyr.internal', true) = 'on'
     OR auth.uid() IS NULL
     OR private.vogyr_is_admin(auth.uid()) THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;
  NEW.user_id := OLD.user_id;
  NEW.status := 'pending';
  NEW.verified_at := NULL;
  NEW.admin_note := OLD.admin_note;
  NEW.created_at := OLD.created_at;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

CREATE FUNCTION private.vogyr_guard_verification_insert()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF current_setting('vogyr.internal', true) = 'on'
     OR auth.uid() IS NULL
     OR private.vogyr_is_admin(auth.uid()) THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;
  NEW.user_id := auth.uid();
  NEW.status := 'pending';
  NEW.verified_at := NULL;
  NEW.admin_note := '';
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- 4d. Rides guard: derive driver + phone server-side; lock identity cols.
CREATE FUNCTION private.vogyr_guard_ride_write()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF current_setting('vogyr.internal', true) = 'on' OR v_uid IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.driver_id := v_uid;
    NEW.driver_phone := COALESCE((SELECT u.phone FROM public.users u WHERE u.id = v_uid), '');
    NEW.status := 'active';
    NEW.seats := GREATEST(COALESCE(NEW.seats, 1), 1);
    NEW.seats_available := NEW.seats;
    RETURN NEW;
  END IF;

  -- UPDATE: identity, club snapshot and phone snapshot are immutable
  -- from clients (admins use service_role / vogyr_* RPCs).
  NEW.driver_id := OLD.driver_id;
  NEW.driver_phone := OLD.driver_phone;
  NEW.driver_name := OLD.driver_name;
  NEW.driver_avatar := OLD.driver_avatar;
  NEW.club := OLD.club;
  NEW.created_at := OLD.created_at;
  IF NEW.status IS NULL OR NEW.status NOT IN ('active', 'completed', 'cancelled') THEN
    NEW.status := OLD.status;
  END IF;
  NEW.seats := GREATEST(COALESCE(NEW.seats, OLD.seats), 1);
  NEW.seats_available := LEAST(GREATEST(COALESCE(NEW.seats_available, OLD.seats_available), 0), NEW.seats);
  RETURN NEW;
END;
$$;

-- 4e. Requests guard: server derives driver + rider phone; restricts
-- direct client updates to the safe transition each party may perform.
CREATE FUNCTION private.vogyr_guard_request_write()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_ride public.rides%ROWTYPE;
  v_newride public.rides%ROWTYPE;
  v_new_status text;
  v_new_parent text;
BEGIN
  IF current_setting('vogyr.internal', true) = 'on' OR v_uid IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
    SELECT * INTO v_ride FROM public.rides rd WHERE rd.id = NEW.ride_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ride not found'; END IF;
    IF v_ride.status IN ('cancelled', 'completed') THEN RAISE EXCEPTION 'Ride is not open'; END IF;
    IF v_ride.driver_id = v_uid THEN RAISE EXCEPTION 'You cannot request a seat on your own ride'; END IF;
    IF COALESCE(v_ride.seats_available, 0) <= 0 THEN RAISE EXCEPTION 'No seats remaining'; END IF;

    NEW.rider_id := v_uid;
    NEW.driver_id := v_ride.driver_id;
    NEW.status := 'pending';
    NEW.parent_approved_at := NULL;
    IF NEW.parent_approval_status NOT IN ('pending', 'not_required') THEN
      NEW.parent_approval_status := 'pending';
    END IF;

    SELECT COALESCE(NULLIF(u.phone, ''), ''),
           COALESCE(NULLIF(u."fullName", ''), 'Rider'),
           COALESCE(u.avatar, '')
      INTO NEW.rider_phone, NEW.rider_name, NEW.rider_avatar
      FROM public.users u WHERE u.id = v_uid;

    NEW.rider_count := LEAST(GREATEST(COALESCE(NEW.rider_count, 1), 1), GREATEST(v_ride.seats_available, 1));
    RETURN NEW;
  END IF;

  -- UPDATE
  SELECT * INTO v_ride FROM public.rides rd WHERE rd.id = OLD.ride_id;

  IF private.vogyr_is_admin(v_uid) THEN
    NEW.id := OLD.id;
    NEW.created_at := OLD.created_at;
    RETURN NEW;
  END IF;

  IF OLD.rider_id = v_uid THEN
    v_new_parent := NEW.parent_approval_status;
    NEW := OLD;
    IF v_ride.id IS NOT NULL AND OLD.status = 'accepted' AND v_new_parent IN ('approved', 'denied') THEN
      NEW.parent_approval_status := v_new_parent;
      NEW.parent_approved_at := CASE WHEN v_new_parent = 'approved' THEN now() ELSE NULL END;
    END IF;
    RETURN NEW;
  END IF;

  IF v_ride.id IS NOT NULL AND (v_ride.driver_id = v_uid OR OLD.driver_id = v_uid) THEN
    v_new_status := NEW.status;
    IF OLD.status = 'pending' AND v_new_status IN ('declined', 'cancelled') THEN
      NEW := OLD;
      NEW.status := v_new_status;
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'This request can only be updated through the ride actions';
  END IF;

  IF v_ride.id IS NOT NULL AND v_ride.club IS NOT NULL
     AND private.vogyr_is_staff_of_club(v_uid, v_ride.club) THEN
    IF NEW.ride_id IS DISTINCT FROM OLD.ride_id THEN
      SELECT * INTO v_newride FROM public.rides rd WHERE rd.id = NEW.ride_id;
      IF NOT FOUND THEN RAISE EXCEPTION 'Destination ride not found'; END IF;
      IF v_newride.status IN ('cancelled', 'completed') THEN RAISE EXCEPTION 'Destination ride is not open'; END IF;
      IF NOT (v_newride.club IS NOT NULL AND private.vogyr_is_staff_of_club(v_uid, v_newride.club)) THEN
        RAISE EXCEPTION 'Not allowed for that club';
      END IF;
      IF NEW.status IS DISTINCT FROM OLD.status THEN
        RAISE EXCEPTION 'Cannot change status while reassigning';
      END IF;
      NEW := OLD;
      NEW.ride_id := v_newride.id;
      NEW.driver_id := v_newride.driver_id;
      RETURN NEW;
    END IF;
    v_new_status := NEW.status;
    IF v_new_status = OLD.status OR (OLD.status = 'pending' AND v_new_status IN ('declined', 'cancelled')) THEN
      NEW := OLD;
      NEW.status := v_new_status;
      RETURN NEW;
    END IF;
    NEW := OLD;
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'Not allowed to update this request';
END;
$$;

-- 4f. Trips guard: state machine + parent-approval gate.
CREATE FUNCTION private.vogyr_guard_trip_write()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_ride public.rides%ROWTYPE;
  v_pending integer;
BEGIN
  IF current_setting('vogyr.internal', true) = 'on' OR v_uid IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF v_uid IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
    SELECT * INTO v_ride FROM public.rides rd WHERE rd.id = NEW.ride_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ride not found'; END IF;
    IF v_ride.driver_id <> v_uid THEN RAISE EXCEPTION 'Only the driver can create a trip'; END IF;
    NEW.driver_id := v_uid;
    NEW.status := 'scheduled';
    NEW.started_at := NULL;
    NEW.arrived_at := NULL;
    NEW.completed_at := NULL;
    NEW.cancelled_at := NULL;
    RETURN NEW;
  END IF;

  NEW.ride_id := OLD.ride_id;
  NEW.driver_id := OLD.driver_id;
  NEW.created_at := OLD.created_at;
  IF NEW.status IS NULL OR NEW.status = OLD.status THEN
    NEW.status := OLD.status;
    NEW.started_at := OLD.started_at;
    NEW.arrived_at := OLD.arrived_at;
    NEW.completed_at := OLD.completed_at;
    NEW.cancelled_at := OLD.cancelled_at;
    RETURN NEW;
  END IF;

  IF OLD.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Trip already finished';
  END IF;
  IF NOT (
    (OLD.status = 'scheduled' AND NEW.status IN ('en_route', 'cancelled'))
    OR (OLD.status = 'en_route' AND NEW.status IN ('arrived', 'cancelled'))
    OR (OLD.status = 'arrived' AND NEW.status IN ('completed', 'cancelled'))
  ) THEN
    RAISE EXCEPTION 'Invalid trip status transition';
  END IF;

  IF NEW.status = 'en_route' THEN
    SELECT count(*) INTO v_pending FROM public.requests rq
      WHERE rq.ride_id = OLD.ride_id AND rq.status = 'accepted' AND rq.parent_approval_status = 'pending';
    IF v_pending > 0 THEN RAISE EXCEPTION 'Waiting for parent approval'; END IF;
    NEW.started_at := COALESCE(OLD.started_at, now());
    NEW.arrived_at := OLD.arrived_at;
    NEW.completed_at := OLD.completed_at;
    NEW.cancelled_at := OLD.cancelled_at;
  ELSIF NEW.status = 'arrived' THEN
    NEW.started_at := OLD.started_at;
    NEW.arrived_at := now();
    NEW.completed_at := OLD.completed_at;
    NEW.cancelled_at := OLD.cancelled_at;
  ELSIF NEW.status = 'completed' THEN
    NEW.started_at := OLD.started_at;
    NEW.arrived_at := OLD.arrived_at;
    NEW.completed_at := now();
    NEW.cancelled_at := OLD.cancelled_at;
  ELSIF NEW.status = 'cancelled' THEN
    NEW.started_at := OLD.started_at;
    NEW.arrived_at := OLD.arrived_at;
    NEW.completed_at := OLD.completed_at;
    NEW.cancelled_at := now();
  END IF;
  RETURN NEW;
END;
$$;


-- ===== PART 3 =====

-- 5. Private business logic helpers -----------------------------------

-- Keep academy attendance in sync with an accepted/declined request.
CREATE FUNCTION private.vogyr_sync_attendance(p_request_id uuid, p_status text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_req public.requests%ROWTYPE;
  v_ride public.rides%ROWTYPE;
  v_rider public.users%ROWTYPE;
  v_player public.players%ROWTYPE;
  v_practice public.practices%ROWTYPE;
  v_att public.attendance%ROWTYPE;
BEGIN
  SELECT * INTO v_req FROM public.requests WHERE id = p_request_id;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT * INTO v_ride FROM public.rides WHERE id = v_req.ride_id;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT * INTO v_rider FROM public.users WHERE id = v_req.rider_id;
  IF NOT FOUND THEN RETURN; END IF;
  IF COALESCE(v_rider.club, '') = '' THEN RETURN; END IF;

  SELECT * INTO v_player FROM public.players pl
    WHERE pl.club = v_rider.club AND pl.is_active = true
      AND (
        pl.user_id = v_rider.id
        OR lower(pl.name) = lower(COALESCE(v_rider."fullName", ''))
      )
    ORDER BY (pl.user_id = v_rider.id) DESC
    LIMIT 1;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT * INTO v_practice FROM public.practices p
    WHERE p.club = v_rider.club AND p.date = v_ride.date
      AND (
        COALESCE(v_rider.team, '') = ''
        OR COALESCE(p.team, '') = ''
        OR p.team = v_rider.team
      )
    ORDER BY (p.team = v_rider.team) DESC
    LIMIT 1;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT * INTO v_att FROM public.attendance a
    WHERE a.practice_id = v_practice.id AND a.player_id = v_player.id;
  IF NOT FOUND THEN
    INSERT INTO public.attendance (practice_id, player_id, status, source, updated_at)
    VALUES (v_practice.id, v_player.id, p_status, 'ride', now());
  ELSIF v_att.status IS DISTINCT FROM p_status THEN
    IF COALESCE(v_att.source, '') <> 'manual' OR p_status = 'attending' THEN
      UPDATE public.attendance
        SET status = p_status, source = 'ride', updated_at = now()
        WHERE id = v_att.id;
    END IF;
  END IF;
END;
$$;

CREATE FUNCTION private.vogyr_ensure_trust_row(uid uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = ''
AS $$
  INSERT INTO public.user_trust_scores (user_id, trust_level, trust_score, email_verified)
  SELECT uid, 'unverified', 20, COALESCE(u.email, '') <> ''
  FROM public.users u
  WHERE u.id = uid
  ON CONFLICT (user_id) DO NOTHING
$$;

CREATE FUNCTION private.vogyr_calculate_trust_score(target_user_id uuid)
RETURNS integer LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  score integer := 0;
  u public.users%ROWTYPE;
  ts public.user_trust_scores%ROWTYPE;
  created_at timestamptz;
  report_count integer;
  ride_count integer;
BEGIN
  SELECT * INTO u FROM public.users WHERE id = target_user_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  SELECT * INTO ts FROM public.user_trust_scores WHERE user_id = target_user_id;
  SELECT au.created_at INTO created_at FROM auth.users au WHERE au.id = target_user_id;

  -- Email verified (+20): Supabase has mailer autoconfirm enabled.
  IF u.email IS NOT NULL AND u.email <> '' THEN
    score := score + 20;
  END IF;
  -- Phone present (+15)
  IF COALESCE(u.phone, '') <> '' THEN score := score + 15; END IF;
  -- Profile complete (+15)
  IF COALESCE(u."fullName", '') <> '' AND COALESCE(u.phone, '') <> ''
     AND COALESCE(u.address, '') <> '' AND COALESCE(u.club, '') <> '' THEN
    score := score + 15;
  END IF;
  -- ID document uploaded (+15)
  IF ts.user_id IS NOT NULL AND ts.id_document_uploaded THEN score := score + 15; END IF;
  -- Account older than 7 days (+10)
  IF created_at IS NOT NULL AND created_at < now() - interval '7 days' THEN score := score + 10; END IF;
  -- No reports against user (+10)
  SELECT count(*) INTO report_count FROM public.reports rp WHERE rp.subject_id = target_user_id;
  IF report_count = 0 THEN score := score + 10; END IF;
  -- At least one completed ride as driver or accepted rider (+15)
  SELECT count(*) INTO ride_count FROM public.rides rd
    WHERE rd.driver_id = target_user_id AND rd.status = 'completed';
  IF ride_count = 0 THEN
    SELECT count(*) INTO ride_count
      FROM public.requests rq
      JOIN public.rides rd ON rd.id = rq.ride_id
      WHERE rq.rider_id = target_user_id AND rq.status = 'accepted' AND rd.status = 'completed';
  END IF;
  IF ride_count > 0 THEN score := score + 15; END IF;

  RETURN LEAST(score, 100);
END;
$$;

CREATE FUNCTION private.vogyr_recalculate_trust(target_user_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  v_score integer;
  v_level text;
  v_review text;
  v_user public.users%ROWTYPE;
BEGIN
  IF caller IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not authenticated');
  END IF;
  IF caller <> target_user_id AND NOT private.vogyr_is_admin(caller) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not allowed');
  END IF;
  SELECT * INTO v_user FROM public.users WHERE id = target_user_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Profile not found');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  PERFORM private.vogyr_ensure_trust_row(target_user_id);
  SELECT trust_level, admin_review_status INTO v_level, v_review
    FROM public.user_trust_scores WHERE user_id = target_user_id;

  v_score := private.vogyr_calculate_trust_score(target_user_id);
  v_level := CASE
    WHEN v_score >= 70 THEN 'trusted'
    WHEN v_score >= 40 THEN 'unverified'
    ELSE 'untrusted'
  END;
  IF v_review = 'rejected' THEN v_level := 'flagged'; END IF;

  UPDATE public.user_trust_scores
     SET trust_score = v_score,
         trust_level = v_level,
         email_verified = (COALESCE(v_user.email, '') <> ''),
         phone_verified = (COALESCE(v_user.phone, '') <> ''),
         profile_complete = (
           COALESCE(v_user."fullName", '') <> '' AND COALESCE(v_user.phone, '') <> ''
           AND COALESCE(v_user.address, '') <> '' AND COALESCE(v_user.club, '') <> ''
         ),
         updated_at = now()
   WHERE user_id = target_user_id;

  RETURN jsonb_build_object('ok', true, 'score', v_score, 'trustLevel', v_level);
END;
$$;

CREATE FUNCTION private.vogyr_upload_verification_doc(p_doc_type text, p_file_url text, p_file_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  v_id uuid;
  v_result jsonb;
BEGIN
  IF caller IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not authenticated');
  END IF;
  IF COALESCE(trim(p_doc_type), '') = '' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Document type required');
  END IF;
  IF COALESCE(trim(p_file_url), '') = '' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'File required');
  END IF;
  IF char_length(p_file_url) > 4000000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'File too large');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  INSERT INTO public.verification_docs (user_id, doc_type, file_url, file_name, review_status, review_note)
  VALUES (caller, left(trim(p_doc_type), 40), p_file_url, left(COALESCE(p_file_name, ''), 200), 'pending', '')
  RETURNING id INTO v_id;

  PERFORM private.vogyr_ensure_trust_row(caller);
  UPDATE public.user_trust_scores
     SET id_document_uploaded = true, updated_at = now()
   WHERE user_id = caller;

  v_result := private.vogyr_recalculate_trust(caller);
  RETURN v_result || jsonb_build_object('doc_id', v_id);
END;
$$;

CREATE FUNCTION private.vogyr_review_verification_doc(p_doc_id uuid, p_review_status text, p_review_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  v_user uuid;
BEGIN
  IF caller IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not authenticated');
  END IF;
  IF NOT private.vogyr_is_admin(caller) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Admins only');
  END IF;
  IF p_review_status NOT IN ('approved', 'rejected') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Invalid review status');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.verification_docs
     SET review_status = p_review_status,
         review_note = COALESCE(p_review_note, ''),
         reviewed_at = now(),
         reviewed_by = caller
   WHERE id = p_doc_id
   RETURNING user_id INTO v_user;
  IF v_user IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Document not found');
  END IF;

  PERFORM private.vogyr_ensure_trust_row(v_user);
  UPDATE public.user_trust_scores
     SET id_document_uploaded = true,
         id_document_verified = (p_review_status = 'approved'),
         admin_review_status = p_review_status,
         admin_note = COALESCE(p_review_note, ''),
         updated_at = now()
   WHERE user_id = v_user;

  RETURN private.vogyr_recalculate_trust(v_user);
END;
$$;

CREATE FUNCTION private.vogyr_my_phone()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT COALESCE((SELECT u.phone FROM public.users u WHERE u.id = auth.uid()), '')
$$;

CREATE FUNCTION private.vogyr_get_verified_drivers()
RETURNS TABLE(user_id uuid) LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT dv.user_id FROM public.driver_verifications dv WHERE dv.status = 'verified'
$$;


-- ===== PART 4 =====

-- 6. Private RPC implementations (authorization enforced here) -------

CREATE FUNCTION private.vogyr_request_party(
  p_rider uuid, p_driver uuid, p_ride_id uuid, uid uuid
)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND (
    p_rider = uid
    OR p_driver = uid
    OR private.vogyr_is_admin(uid)
    OR EXISTS (
      SELECT 1 FROM public.rides rd
      WHERE rd.id = p_ride_id AND (
        rd.driver_id = uid
        OR (rd.club IS NOT NULL AND rd.club <> ''
            AND private.vogyr_is_staff_of_club(uid, rd.club))
      )
    )
  )
$$;

CREATE FUNCTION private.vogyr_chat_participant(req_id uuid, uid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT uid IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.requests rq
    JOIN public.rides rd ON rd.id = rq.ride_id
    WHERE rq.id = req_id AND (
      rq.rider_id = uid OR rq.driver_id = uid OR rd.driver_id = uid
    )
  )
$$;

CREATE FUNCTION private.vogyr_notify_internal(
  target_id uuid, ntype text, nmessage text, ref_id uuid DEFAULT NULL
)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF target_id IS NULL OR ntype IS NULL OR nmessage IS NULL THEN
    RETURN false;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users au WHERE au.id = target_id) THEN
    RETURN false;
  END IF;
  INSERT INTO public.notifications (user_id, type, message, reference_id, read)
  VALUES (target_id, left(ntype, 40), left(nmessage, 500), ref_id, false);
  RETURN true;
EXCEPTION WHEN OTHERS THEN
  RETURN false;
END;
$$;

CREATE FUNCTION private.vogyr_can_notify(caller uuid, target_id uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  c public.users%ROWTYPE;
  t public.users%ROWTYPE;
BEGIN
  IF caller IS NULL OR target_id IS NULL THEN RETURN false; END IF;
  IF caller = target_id THEN RETURN true; END IF;

  SELECT * INTO c FROM public.users WHERE id = caller;
  SELECT * INTO t FROM public.users WHERE id = target_id;
  IF NOT FOUND OR c.id IS NULL THEN RETURN false; END IF;

  IF c.role = 'admin' THEN RETURN true; END IF;

  -- Members may notify their own club's coaches/admins.
  IF t.role IN ('coach', 'admin') AND COALESCE(t.club, '') <> '' THEN
    IF COALESCE(c.club, '') = t.club THEN RETURN true; END IF;
    IF EXISTS (
      SELECT 1 FROM public.requests rq
      JOIN public.rides rd ON rd.id = rq.ride_id
      WHERE rd.club = t.club
        AND (rq.rider_id = caller OR rq.driver_id = caller OR rd.driver_id = caller)
    ) THEN RETURN true; END IF;
    IF EXISTS (
      SELECT 1 FROM public.players pl
      WHERE pl.user_id = caller AND pl.club = t.club
    ) THEN RETURN true; END IF;
  END IF;

  -- Club staff may notify members and participants of their club's rides.
  IF c.role IN ('coach', 'admin') AND COALESCE(c.club, '') <> '' THEN
    IF COALESCE(t.club, '') = c.club THEN RETURN true; END IF;
    IF EXISTS (
      SELECT 1 FROM public.requests rq
      JOIN public.rides rd ON rd.id = rq.ride_id
      WHERE rd.club = c.club
        AND (rq.rider_id = target_id OR rq.driver_id = target_id OR rd.driver_id = target_id)
    ) THEN RETURN true; END IF;
    IF EXISTS (
      SELECT 1 FROM public.players pl
      WHERE pl.user_id = target_id AND pl.club = c.club
    ) THEN RETURN true; END IF;
  END IF;

  -- Parties sharing a ride request may notify each other.
  IF EXISTS (
    SELECT 1 FROM public.requests rq
    JOIN public.rides rd ON rd.id = rq.ride_id
    WHERE (rq.rider_id = caller AND (rq.driver_id = target_id OR rd.driver_id = target_id))
       OR (rq.rider_id = target_id AND (rq.driver_id = caller OR rd.driver_id = caller))
  ) THEN RETURN true; END IF;

  RETURN false;
END;
$$;

CREATE FUNCTION private.vogyr_notify(
  target_id uuid, ntype text, nmessage text, ref_id uuid DEFAULT NULL
)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF target_id IS NULL OR ntype IS NULL OR nmessage IS NULL THEN RETURN false; END IF;
  IF NOT private.vogyr_can_notify(caller, target_id) THEN RETURN false; END IF;
  RETURN private.vogyr_notify_internal(target_id, ntype, nmessage, ref_id);
END;
$$;

CREATE FUNCTION private.vogyr_get_request_contact(p_request_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  rq public.requests%ROWTYPE;
  rd public.rides%ROWTYPE;
  v_rider_phone text;
  v_driver_phone text;
BEGIN
  IF caller IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not authenticated');
  END IF;
  SELECT * INTO rq FROM public.requests WHERE id = p_request_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Request not found');
  END IF;
  SELECT * INTO rd FROM public.rides WHERE id = rq.ride_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Ride not found');
  END IF;
  IF caller <> rq.rider_id AND caller <> rq.driver_id AND caller <> rd.driver_id THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not allowed');
  END IF;

  -- Phone numbers are hidden until BOTH gates have passed:
  --   1. driver accepted the request
  --   2. parent approval is approved (or not required for adults)
  IF rq.status <> 'accepted'
     OR rq.parent_approval_status NOT IN ('approved', 'not_required') THEN
    RETURN jsonb_build_object(
      'ok', false,
      'error', 'Contact details are hidden until the driver accepts and parent approval is complete.'
    );
  END IF;

  v_rider_phone := COALESCE(
    NULLIF(rq.rider_phone, ''),
    (SELECT COALESCE(u.phone, '') FROM public.users u WHERE u.id = rq.rider_id),
    ''
  );
  v_driver_phone := COALESCE(
    NULLIF(rd.driver_phone, ''),
    (SELECT COALESCE(u.phone, '') FROM public.users u WHERE u.id = rd.driver_id),
    ''
  );

  RETURN jsonb_build_object(
    'ok', true,
    'request_id', rq.id,
    'ride_id', rq.ride_id,
    'rider_id', rq.rider_id,
    'driver_id', rd.driver_id,
    'rider_name', rq.rider_name,
    'driver_name', rd.driver_name,
    'rider_phone', v_rider_phone,
    'driver_phone', v_driver_phone,
    'rider_count', GREATEST(COALESCE(rq.rider_count, 1), 1)
  );
END;
$$;

CREATE FUNCTION private.vogyr_accept_request(req_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  r public.requests%ROWTYPE;
  ride public.rides%ROWTYPE;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO r FROM public.requests WHERE id = req_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Request not found'); END IF;
  SELECT * INTO ride FROM public.rides WHERE id = r.ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT private.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only the driver can accept this request');
  END IF;
  IF r.status <> 'pending' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Request is no longer pending');
  END IF;
  IF ride.seats_available <= 0 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'No seats remaining');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.rides SET seats_available = seats_available - 1
   WHERE id = ride.id AND seats_available > 0;
  IF NOT FOUND THEN
    PERFORM set_config('vogyr.internal', '', true);
    RETURN jsonb_build_object('ok', false, 'error', 'Seat was just taken');
  END IF;
  UPDATE public.requests SET status = 'accepted'
   WHERE id = req_id AND status = 'pending';
  IF NOT FOUND THEN
    UPDATE public.rides SET seats_available = seats_available + 1 WHERE id = ride.id;
    PERFORM set_config('vogyr.internal', '', true);
    RETURN jsonb_build_object('ok', false, 'error', 'Request changed, try again');
  END IF;
  PERFORM set_config('vogyr.internal', '', true);

  PERFORM private.vogyr_notify_internal(r.rider_id, 'accepted',
    'Your ride request was accepted.', req_id);
  RETURN jsonb_build_object('ok', true, 'parent_approval', r.parent_approval_status);
END;
$$;

CREATE FUNCTION private.vogyr_decline_request(req_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  r public.requests%ROWTYPE;
  ride public.rides%ROWTYPE;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO r FROM public.requests WHERE id = req_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Request not found'); END IF;
  SELECT * INTO ride FROM public.rides WHERE id = r.ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT private.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not allowed');
  END IF;
  IF r.status NOT IN ('pending', 'accepted') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Request is already closed');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.requests SET status = 'declined' WHERE id = req_id;
  PERFORM set_config('vogyr.internal', '', true);

  PERFORM private.vogyr_notify_internal(r.rider_id, 'declined',
    'Your ride request was declined.', req_id);
  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE FUNCTION private.vogyr_parent_approval(req_id uuid, approved boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  r public.requests%ROWTYPE;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO r FROM public.requests WHERE id = req_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Request not found'); END IF;
  IF r.rider_id <> caller THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only the requesting parent can approve');
  END IF;
  IF r.status <> 'accepted' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Driver must accept first');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.requests
     SET parent_approval_status = CASE WHEN approved THEN 'approved' ELSE 'denied' END,
         parent_approved_at = CASE WHEN approved THEN now() ELSE NULL END
   WHERE id = req_id;
  PERFORM set_config('vogyr.internal', '', true);

  PERFORM private.vogyr_notify_internal(r.driver_id,
    CASE WHEN approved THEN 'parent_approved' ELSE 'parent_denied' END,
    CASE WHEN approved THEN 'Parent approved you as driver.' ELSE 'Parent did not approve.' END,
    req_id);
  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE FUNCTION private.vogyr_cancel_ride(p_ride_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  ride public.rides%ROWTYPE;
  aff RECORD;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO ride FROM public.rides WHERE id = p_ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT private.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not allowed to cancel this ride');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.rides SET status = 'cancelled' WHERE id = p_ride_id;
  FOR aff IN
    SELECT id, rider_id FROM public.requests
     WHERE ride_id = p_ride_id AND status IN ('pending', 'accepted')
  LOOP
    UPDATE public.requests SET status = 'declined' WHERE id = aff.id;
    PERFORM private.vogyr_notify_internal(aff.rider_id, 'cancelled',
      'Your ride was cancelled by the driver.', aff.id);
  END LOOP;
  PERFORM set_config('vogyr.internal', '', true);

  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE FUNCTION private.vogyr_set_user_role(target_id uuid, new_role text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT private.vogyr_is_admin(caller) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Admins only');
  END IF;
  IF new_role NOT IN ('parent', 'rider', 'driver', 'coach', 'admin') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Invalid role');
  END IF;
  UPDATE public.users SET role = new_role WHERE id = target_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'User not found');
  END IF;
  RETURN jsonb_build_object('ok', true);
END;
$$;

CREATE FUNCTION private.vogyr_set_admin_code(new_code text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT private.vogyr_is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Admins only';
  END IF;
  IF new_code IS NULL OR char_length(trim(new_code)) < 12 THEN
    RAISE EXCEPTION 'Code must be at least 12 characters';
  END IF;
  UPDATE public.admin_settings
     SET invite_code = trim(new_code), updated_at = now()
   WHERE id = 1;
  RETURN FOUND;
END;
$$;

CREATE FUNCTION private.vogyr_claim_admin(invite_code text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  admin_count integer;
  expected text;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT count(*) INTO admin_count FROM public.users WHERE role = 'admin';
  SELECT invite_code INTO expected FROM public.admin_settings WHERE id = 1;

  IF admin_count = 0 AND (expected IS NULL OR expected = '') THEN
    UPDATE public.users SET role = 'admin' WHERE id = caller;
    RETURN FOUND;
  END IF;
  IF expected IS NULL OR expected = '' THEN
    RETURN false;
  END IF;
  IF invite_code IS NOT NULL AND invite_code = expected THEN
    UPDATE public.users SET role = 'admin' WHERE id = caller;
    RETURN FOUND;
  END IF;
  RETURN false;
END;
$$;

CREATE FUNCTION private.vogyr_trip_transition(p_ride_id uuid, to_status text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  ride public.rides%ROWTYPE;
  trip public.trips%ROWTYPE;
  pending_count integer;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF to_status NOT IN ('scheduled', 'en_route', 'arrived', 'completed', 'cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Invalid status');
  END IF;
  SELECT * INTO ride FROM public.rides WHERE id = p_ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT private.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only the driver can update this trip');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  SELECT * INTO trip FROM public.trips WHERE ride_id = p_ride_id;
  IF NOT FOUND THEN
    INSERT INTO public.trips (ride_id, driver_id, status)
    VALUES (p_ride_id, ride.driver_id, 'scheduled')
    RETURNING * INTO trip;
  END IF;
  IF trip.status IN ('completed', 'cancelled') THEN
    PERFORM set_config('vogyr.internal', '', true);
    RETURN jsonb_build_object('ok', false, 'error', 'Trip already finished');
  END IF;
  IF to_status = 'en_route' THEN
    SELECT count(*) INTO pending_count FROM public.requests
     WHERE ride_id = p_ride_id AND status = 'accepted'
       AND parent_approval_status = 'pending';
    IF pending_count > 0 THEN
      PERFORM set_config('vogyr.internal', '', true);
      RETURN jsonb_build_object('ok', false, 'error', 'Waiting for parent approval');
    END IF;
    UPDATE public.trips SET status = 'en_route', started_at = now() WHERE id = trip.id;
  ELSIF to_status = 'arrived' THEN
    UPDATE public.trips SET status = 'arrived', arrived_at = now() WHERE id = trip.id;
  ELSIF to_status = 'completed' THEN
    UPDATE public.trips SET status = 'completed', completed_at = now() WHERE id = trip.id;
    UPDATE public.rides SET status = 'completed' WHERE id = p_ride_id;
  ELSIF to_status = 'cancelled' THEN
    UPDATE public.trips SET status = 'cancelled', cancelled_at = now() WHERE id = trip.id;
  ELSE
    UPDATE public.trips SET status = to_status WHERE id = trip.id;
  END IF;
  PERFORM set_config('vogyr.internal', '', true);

  RETURN jsonb_build_object('ok', true, 'trip_id', trip.id);
END;
$$;

-- 7. Client write-guard trigger functions ------------------------------

CREATE FUNCTION private.vogyr_guard_user_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF current_setting('vogyr.internal', true) = 'on'
     OR caller IS NULL
     OR private.vogyr_is_admin(caller) THEN
    RETURN NEW;
  END IF;
  NEW.id := OLD.id;
  NEW.email := OLD.email;
  IF NEW.role IS DISTINCT FROM OLD.role THEN
    IF OLD.role IN ('coach', 'admin') OR NEW.role NOT IN ('parent', 'rider', 'driver') THEN
      RAISE EXCEPTION 'Not allowed to change role';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE FUNCTION private.vogyr_guard_verification_doc()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF current_setting('vogyr.internal', true) = 'on'
     OR caller IS NULL
     OR private.vogyr_is_admin(caller) THEN
    RETURN NEW;
  END IF;
  NEW.user_id := caller;
  NEW.review_status := 'pending';
  NEW.review_note := '';
  NEW.reviewed_at := NULL;
  NEW.reviewed_by := NULL;
  RETURN NEW;
END;
$$;

CREATE FUNCTION private.vogyr_update_trust_level()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  new_level text;
BEGIN
  IF NEW.trust_score >= 70 THEN
    new_level := 'trusted';
  ELSIF NEW.trust_score >= 40 THEN
    new_level := 'unverified';
  ELSE
    new_level := 'untrusted';
  END IF;
  IF NEW.admin_review_status = 'rejected' THEN
    new_level := 'flagged';
  END IF;
  NEW.trust_level := new_level;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;


-- ===== PART 5 =====

-- 8. Public RPC wrappers (SECURITY INVOKER -> private implementations) -

CREATE FUNCTION public.vogyr_my_phone()
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_my_phone() $$;

CREATE FUNCTION public.vogyr_get_verified_drivers()
RETURNS TABLE(user_id uuid) LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$ SELECT gd.user_id FROM private.vogyr_get_verified_drivers() gd $$;

CREATE FUNCTION public.vogyr_recalculate_trust(target_user_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_recalculate_trust(target_user_id) $$;

CREATE FUNCTION public.vogyr_upload_verification_doc(
  p_doc_type text, p_file_url text, p_file_name text DEFAULT ''
)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_upload_verification_doc(p_doc_type, p_file_url, p_file_name) $$;

CREATE FUNCTION public.vogyr_review_verification_doc(
  p_doc_id uuid, p_review_status text, p_review_note text DEFAULT ''
)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_review_verification_doc(p_doc_id, p_review_status, p_review_note) $$;

CREATE FUNCTION public.vogyr_get_request_contact(p_request_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_get_request_contact(p_request_id) $$;

CREATE FUNCTION public.vogyr_notify(
  target_id uuid, ntype text, nmessage text, ref_id uuid DEFAULT NULL
)
RETURNS boolean LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_notify(target_id, ntype, nmessage, ref_id) $$;

CREATE FUNCTION public.vogyr_accept_request(req_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_accept_request(req_id) $$;

CREATE FUNCTION public.vogyr_decline_request(req_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_decline_request(req_id) $$;

CREATE FUNCTION public.vogyr_parent_approval(req_id uuid, approved boolean)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_parent_approval(req_id, approved) $$;

CREATE FUNCTION public.vogyr_cancel_ride(p_ride_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_cancel_ride(p_ride_id) $$;

CREATE FUNCTION public.vogyr_set_user_role(target_id uuid, new_role text)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_set_user_role(target_id, new_role) $$;

CREATE FUNCTION public.vogyr_set_admin_code(new_code text)
RETURNS boolean LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_set_admin_code(new_code) $$;

CREATE FUNCTION public.vogyr_claim_admin(invite_code text)
RETURNS boolean LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_claim_admin(invite_code) $$;

CREATE FUNCTION public.vogyr_trip_transition(p_ride_id uuid, to_status text)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.vogyr_trip_transition(p_ride_id, to_status) $$;

-- Function privileges ------------------------------------------------
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA private FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.vogyr_my_role(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_is_admin(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_is_staff_of_club(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_is_admin_of_club(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_can_see_club(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_can_see_user(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_is_user_visible(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_request_visible(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_ride_participant(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_can_manage_trip(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_trip_visible(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_attendance_visible(uuid, uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_request_party(uuid, uuid, uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_chat_participant(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_my_phone() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_get_verified_drivers() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_recalculate_trust(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_upload_verification_doc(text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_review_verification_doc(uuid, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_get_request_contact(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_notify(uuid, text, text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_accept_request(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_decline_request(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_parent_approval(uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_cancel_ride(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_set_user_role(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_set_admin_code(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_claim_admin(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_trip_transition(uuid, text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.vogyr_my_phone() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_get_verified_drivers() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_recalculate_trust(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_upload_verification_doc(text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_review_verification_doc(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_get_request_contact(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_notify(uuid, text, text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_accept_request(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_decline_request(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_parent_approval(uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_cancel_ride(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_set_user_role(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_set_admin_code(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_claim_admin(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_trip_transition(uuid, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.vogyr_my_phone() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_get_verified_drivers() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_recalculate_trust(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_upload_verification_doc(text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_review_verification_doc(uuid, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_get_request_contact(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_notify(uuid, text, text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_accept_request(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_decline_request(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_parent_approval(uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_cancel_ride(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_set_user_role(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_set_admin_code(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_claim_admin(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.vogyr_trip_transition(uuid, text) TO authenticated, service_role;

-- 9. Triggers ---------------------------------------------------------
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_handle_new_user();

DROP TRIGGER IF EXISTS trg_force_reverify ON public.driver_verifications;
CREATE TRIGGER trg_force_reverify
  BEFORE UPDATE ON public.driver_verifications
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_force_reverify();

DROP TRIGGER IF EXISTS trg_force_reverify_insert ON public.driver_verifications;
CREATE TRIGGER trg_force_reverify_insert
  BEFORE INSERT ON public.driver_verifications
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_verification_insert();

DROP TRIGGER IF EXISTS on_trust_score_change ON public.user_trust_scores;
CREATE TRIGGER on_trust_score_change
  BEFORE UPDATE OF trust_score, admin_review_status ON public.user_trust_scores
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_update_trust_level();

DROP TRIGGER IF EXISTS trg_protect_trust_scores ON public.user_trust_scores;
CREATE TRIGGER trg_protect_trust_scores
  BEFORE UPDATE ON public.user_trust_scores
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_protect_trust_scores();

DROP TRIGGER IF EXISTS trg_guard_ride_write ON public.rides;
CREATE TRIGGER trg_guard_ride_write
  BEFORE INSERT OR UPDATE ON public.rides
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_ride_write();

DROP TRIGGER IF EXISTS trg_guard_request_write ON public.requests;
CREATE TRIGGER trg_guard_request_write
  BEFORE INSERT OR UPDATE ON public.requests
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_request_write();

DROP TRIGGER IF EXISTS trg_guard_trip_write ON public.trips;
CREATE TRIGGER trg_guard_trip_write
  BEFORE INSERT OR UPDATE ON public.trips
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_trip_write();

DROP TRIGGER IF EXISTS trg_guard_user_update ON public.users;
CREATE TRIGGER trg_guard_user_update
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_user_update();

DROP TRIGGER IF EXISTS trg_guard_verification_doc ON public.verification_docs;
CREATE TRIGGER trg_guard_verification_doc
  BEFORE INSERT ON public.verification_docs
  FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_verification_doc();


-- ===== PART 6 =====

-- 10. Row Level Security: strict authenticated-only policies ----------

ALTER TABLE public.academy_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.admin_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.practices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.trip_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.trips ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.trusted_contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_trust_scores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.verification_docs ENABLE ROW LEVEL SECURITY;

-- users ---------------------------------------------------------------
CREATE POLICY users_select_visible ON public.users FOR SELECT TO authenticated
  USING (private.vogyr_can_see_user(auth.uid(), id, club));
CREATE POLICY users_insert_own ON public.users FOR INSERT TO authenticated
  WITH CHECK (
    id = auth.uid()
    AND (role IN ('parent', 'rider', 'driver') OR private.vogyr_is_admin(auth.uid()))
  );
CREATE POLICY users_update_own ON public.users FOR UPDATE TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());
CREATE POLICY users_update_admin ON public.users FOR UPDATE TO authenticated
  USING (private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_admin(auth.uid()));

-- rides ---------------------------------------------------------------
CREATE POLICY rides_select_auth ON public.rides FOR SELECT TO authenticated
  USING (true);
CREATE POLICY rides_insert_own ON public.rides FOR INSERT TO authenticated
  WITH CHECK (driver_id = auth.uid());
CREATE POLICY rides_update_allowed ON public.rides FOR UPDATE TO authenticated
  USING (
    driver_id = auth.uid()
    OR private.vogyr_is_staff_of_club(auth.uid(), club)
    OR private.vogyr_is_admin(auth.uid())
  )
  WITH CHECK (
    driver_id = auth.uid()
    OR private.vogyr_is_staff_of_club(auth.uid(), club)
    OR private.vogyr_is_admin(auth.uid())
  );
CREATE POLICY rides_delete_allowed ON public.rides FOR DELETE TO authenticated
  USING (
    driver_id = auth.uid()
    OR private.vogyr_is_staff_of_club(auth.uid(), club)
    OR private.vogyr_is_admin(auth.uid())
  );

-- requests ------------------------------------------------------------
CREATE POLICY requests_select_parties ON public.requests FOR SELECT TO authenticated
  USING (private.vogyr_request_party(rider_id, driver_id, ride_id, auth.uid()));
CREATE POLICY requests_insert_own ON public.requests FOR INSERT TO authenticated
  WITH CHECK (rider_id = auth.uid());
CREATE POLICY requests_update_allowed ON public.requests FOR UPDATE TO authenticated
  USING (private.vogyr_request_party(rider_id, driver_id, ride_id, auth.uid()))
  WITH CHECK (private.vogyr_request_party(rider_id, driver_id, ride_id, auth.uid()));

-- messages ------------------------------------------------------------
CREATE POLICY messages_select_participants ON public.messages FOR SELECT TO authenticated
  USING (private.vogyr_chat_participant(request_id, auth.uid()));
CREATE POLICY messages_insert_participants ON public.messages FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = auth.uid()
    AND private.vogyr_chat_participant(request_id, auth.uid())
  );

-- notifications -------------------------------------------------------
CREATE POLICY notifications_select_own ON public.notifications FOR SELECT TO authenticated
  USING (user_id = auth.uid());
CREATE POLICY notifications_update_own ON public.notifications FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- trips / trip events -------------------------------------------------
CREATE POLICY trips_select_participants ON public.trips FOR SELECT TO authenticated
  USING (private.vogyr_trip_visible(id, auth.uid()));
CREATE POLICY trips_insert_driver ON public.trips FOR INSERT TO authenticated
  WITH CHECK (driver_id = auth.uid());
CREATE POLICY trips_update_manager ON public.trips FOR UPDATE TO authenticated
  USING (private.vogyr_can_manage_trip(ride_id, auth.uid()))
  WITH CHECK (private.vogyr_can_manage_trip(ride_id, auth.uid()));

CREATE POLICY trip_events_select_participants ON public.trip_events FOR SELECT TO authenticated
  USING (private.vogyr_trip_visible(trip_id, auth.uid()));
CREATE POLICY trip_events_insert_participants ON public.trip_events FOR INSERT TO authenticated
  WITH CHECK (
    user_id = auth.uid()
    AND private.vogyr_trip_visible(trip_id, auth.uid())
  );

-- trust scores / verifications ---------------------------------------
CREATE POLICY trust_scores_select_own_or_admin ON public.user_trust_scores FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY trust_scores_insert_admin ON public.user_trust_scores FOR INSERT TO authenticated
  WITH CHECK (private.vogyr_is_admin(auth.uid()));
CREATE POLICY trust_scores_update_admin ON public.user_trust_scores FOR UPDATE TO authenticated
  USING (private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_admin(auth.uid()));

CREATE POLICY driver_verifications_select_own_or_admin ON public.driver_verifications FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY driver_verifications_insert_own ON public.driver_verifications FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());
CREATE POLICY driver_verifications_update_own ON public.driver_verifications FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (
    user_id = auth.uid()
    AND (status = 'pending' OR private.vogyr_is_admin(auth.uid()))
  );
CREATE POLICY driver_verifications_update_admin ON public.driver_verifications FOR UPDATE TO authenticated
  USING (private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_admin(auth.uid()));

CREATE POLICY verification_docs_select_own_or_admin ON public.verification_docs FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY verification_docs_insert_own ON public.verification_docs FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());
CREATE POLICY verification_docs_update_admin ON public.verification_docs FOR UPDATE TO authenticated
  USING (private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_admin(auth.uid()));

-- reports / trusted contacts -----------------------------------------
CREATE POLICY reports_select_own_or_admin ON public.reports FOR SELECT TO authenticated
  USING (reporter_id = auth.uid() OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY reports_insert_own ON public.reports FOR INSERT TO authenticated
  WITH CHECK (reporter_id = auth.uid());
CREATE POLICY reports_update_admin ON public.reports FOR UPDATE TO authenticated
  USING (private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_admin(auth.uid()));

CREATE POLICY trusted_contacts_select_own ON public.trusted_contacts FOR SELECT TO authenticated
  USING (user_id = auth.uid());
CREATE POLICY trusted_contacts_insert_own ON public.trusted_contacts FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());
CREATE POLICY trusted_contacts_update_own ON public.trusted_contacts FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());
CREATE POLICY trusted_contacts_delete_own ON public.trusted_contacts FOR DELETE TO authenticated
  USING (user_id = auth.uid());

-- school: players / practices / attendance / academy_settings ---------
CREATE POLICY players_select_club_or_self ON public.players FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR private.vogyr_can_see_club(auth.uid(), club)
    OR private.vogyr_is_admin(auth.uid())
  );
CREATE POLICY players_insert_staff ON public.players FOR INSERT TO authenticated
  WITH CHECK (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY players_update_staff_or_self ON public.players FOR UPDATE TO authenticated
  USING (
    user_id = auth.uid()
    OR private.vogyr_is_staff_of_club(auth.uid(), club)
    OR private.vogyr_is_admin(auth.uid())
  )
  WITH CHECK (
    user_id = auth.uid()
    OR private.vogyr_is_staff_of_club(auth.uid(), club)
    OR private.vogyr_is_admin(auth.uid())
  );
CREATE POLICY players_delete_staff ON public.players FOR DELETE TO authenticated
  USING (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));

CREATE POLICY practices_select_club ON public.practices FOR SELECT TO authenticated
  USING (private.vogyr_can_see_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY practices_insert_staff ON public.practices FOR INSERT TO authenticated
  WITH CHECK (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY practices_update_staff ON public.practices FOR UPDATE TO authenticated
  USING (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY practices_delete_staff ON public.practices FOR DELETE TO authenticated
  USING (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));

CREATE POLICY attendance_select_visible ON public.attendance FOR SELECT TO authenticated
  USING (private.vogyr_attendance_visible(practice_id, player_id, auth.uid()));
CREATE POLICY attendance_insert_visible ON public.attendance FOR INSERT TO authenticated
  WITH CHECK (private.vogyr_attendance_visible(practice_id, player_id, auth.uid()));
CREATE POLICY attendance_update_visible ON public.attendance FOR UPDATE TO authenticated
  USING (private.vogyr_attendance_visible(practice_id, player_id, auth.uid()))
  WITH CHECK (private.vogyr_attendance_visible(practice_id, player_id, auth.uid()));
CREATE POLICY attendance_delete_staff ON public.attendance FOR DELETE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.practices p
    WHERE p.id = attendance.practice_id
      AND (private.vogyr_is_staff_of_club(auth.uid(), p.club)
           OR private.vogyr_is_admin(auth.uid()))
  ));

CREATE POLICY academy_settings_select_club ON public.academy_settings FOR SELECT TO authenticated
  USING (private.vogyr_can_see_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY academy_settings_insert_staff ON public.academy_settings FOR INSERT TO authenticated
  WITH CHECK (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));
CREATE POLICY academy_settings_update_staff ON public.academy_settings FOR UPDATE TO authenticated
  USING (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()))
  WITH CHECK (private.vogyr_is_staff_of_club(auth.uid(), club) OR private.vogyr_is_admin(auth.uid()));

-- admin_settings intentionally has ZERO policies (deny all clients).

-- 11. Table privileges: hide phone columns + remove anon access --------

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;

-- users: every column except phone
GRANT SELECT (id, "fullName", email, role, address, club, avatar, vehicle, preferences, team)
  ON public.users TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.users TO authenticated;

-- rides: every column except driver_phone
GRANT SELECT (id, driver_id, driver_name, driver_avatar, start_location, destination,
              date, time, seats, seats_available, club, vehicle_info, created_at, team, status)
  ON public.rides TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.rides TO authenticated;

-- requests: every column except rider_phone
GRANT SELECT (id, ride_id, driver_id, rider_id, rider_name, rider_avatar,
              pickup_location, message, status, created_at, parent_approval_status,
              parent_approved_at, rider_count)
  ON public.requests TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.requests TO authenticated;

-- non-phone tables: DML allowed, restricted by RLS above
GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.academy_settings,
  public.attendance,
  public.driver_verifications,
  public.messages,
  public.players,
  public.practices,
  public.reports,
  public.trip_events,
  public.trips,
  public.trusted_contacts,
  public.user_trust_scores,
  public.verification_docs
TO authenticated;

-- notifications: read own + mark read only; inserts happen through vogyr_notify
GRANT SELECT, UPDATE ON public.notifications TO authenticated;
