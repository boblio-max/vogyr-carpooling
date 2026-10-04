-- ============================================================
-- Migration 008: Harden Security — audit remediation
--
-- Fixes (non-destructive, idempotent — safe to re-run):
--   1. CRITICAL: anonymous users could read ride/trip PII
--      (driver name/phone, pickup, destination, date/time, vehicle,
--      club, avatar). Drops `USING (true)` public policies and
--      restricts SELECT to authenticated users only.
--   2. CRITICAL: admin password + invite code in public JS
--      (`VogyrAdmin2026!` / `VOGYR_ADMIN_2026`, ?admin=1 / #admin).
--      Frontend secrets removed in signup.html / admin-setup.html /
--      app.js. This migration moves the invite code server-side
--      into `admin_settings` (RLS-denied, SECURITY DEFINER only)
--      and replaces the hardcoded `vogyr_claim_admin` with a
--      settings-backed version. ROTATE the code after running.
--   3. Authorization depended on client-side checks. Adds:
--      - users UPDATE guard against self-promotion to coach/admin
--      - driver_verifications guard against self-verify
--      - trust-score trigger against self-escalation
--      - SECURITY DEFINER RPCs for accept/decline/parent-approval/
--        cancel-ride/notify/set-role/trip-transition so the DB,
--        not the browser, is the authority.
--
-- RUN: paste into Supabase SQL Editor and hit Run.
-- THEN: rotate the admin code (see bottom of file).
-- ============================================================

-- ── 0. Helpers (SECURITY DEFINER, bypass RLS) ────────────────

CREATE OR REPLACE FUNCTION public.vogyr_my_role(uid uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT role FROM users WHERE id = uid
$$;

-- vogyr_is_admin already exists from 007; ensure it exists here too
CREATE OR REPLACE FUNCTION public.vogyr_is_admin(uid uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (SELECT 1 FROM users WHERE id = uid AND role = 'admin')
$$;

-- Only authenticated callers should use these. Revoke anon.
REVOKE EXECUTE ON FUNCTION public.vogyr_my_role(uuid) FROM anon;
REVOKE EXECUTE ON FUNCTION public.vogyr_is_admin(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_my_role(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_is_admin(uuid) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.vogyr_can_see_user(uuid, uuid, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.vogyr_can_see_club(uuid, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.vogyr_is_staff_of_club(uuid, text) FROM anon;
REVOKE EXECUTE ON FUNCTION public.vogyr_is_admin_of_club(uuid, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_can_see_user(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_can_see_club(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_is_staff_of_club(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_is_admin_of_club(uuid, text) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.vogyr_calculate_trust_score(uuid) FROM anon;
REVOKE EXECUTE ON FUNCTION public.vogyr_is_user_visible(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_calculate_trust_score(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_is_user_visible(uuid) TO authenticated;


-- ── 1. RIDES: disable anonymous reads ─────────────────────────
-- Before: "rides_select_public" USING (true) — anyone with the
-- anon key could dump youth-transport PII. After: authenticated
-- only. NOTE: any signed-in user can still browse rides to request
-- a seat (product requirement). Next hardening step (recommended):
-- serve a PII-minimized `rides_public` view (no phone/avatar/
-- exact pickup) and reveal full details only to matched parties.

ALTER TABLE rides ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "rides_select_public" ON rides;
DROP POLICY IF EXISTS "rides_select_authenticated" ON rides;
CREATE POLICY "rides_select_authenticated"
  ON rides FOR SELECT
  TO authenticated
  USING (true);

-- Ensure anon gets nothing even if new policies are added later.
-- (Postgres: no policy for anon = deny. The TO authenticated
--  clause above is what enforces it.)

-- Tighten UPDATE: owner or club staff, with check. Keep existing
-- owner/staff policies but add WITH CHECK so UPDATE cannot be used
-- to hijack driver_id or escalate.
DROP POLICY IF EXISTS "rides_update_owner" ON rides;
CREATE POLICY "rides_update_owner"
  ON rides FOR UPDATE
  TO authenticated
  USING (auth.uid() = driver_id)
  WITH CHECK (auth.uid() = driver_id);

-- rides_update_club_coaches already exists from 004/005; ensure it
-- is authenticated-only (recreate idempotently).
DROP POLICY IF EXISTS "rides_update_club_coaches" ON rides;
CREATE POLICY "rides_update_club_coaches"
  ON rides FOR UPDATE
  TO authenticated
  USING (public.vogyr_is_staff_of_club(auth.uid(), rides.club));

-- Block anon INSERT/UPDATE/DELETE implicitly (no anon policy).
-- Add explicit DELETE guard: owner or staff only.
DROP POLICY IF EXISTS "rides_delete_owner_or_staff" ON rides;
CREATE POLICY "rides_delete_owner_or_staff"
  ON rides FOR DELETE
  TO authenticated
  USING (
    auth.uid() = driver_id
    OR public.vogyr_is_staff_of_club(auth.uid(), rides.club)
  );


-- ── 2. TRIPS: disable anonymous reads ─────────────────────────
-- Before: "trips_select_public" USING (true). Same PII issue.

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='trips') THEN
    ALTER TABLE trips ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "trips_select_public" ON trips;
    DROP POLICY IF EXISTS "trips_select_authenticated" ON trips;
    CREATE POLICY "trips_select_authenticated"
      ON trips FOR SELECT
      TO authenticated
      USING (true);
  END IF;
END $$;


-- ── 3. USERS: block self-promotion to coach/admin ─────────────
-- Before: "users_update_own" USING (auth.uid()=id) with no
-- WITH CHECK — any user could UPDATE users SET role='admin'
-- WHERE id=auth.uid() and escalate. After: self-service may only
-- set parent/rider/driver; coach/admin requires vogyr_is_admin.

ALTER TABLE users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "users_update_own" ON users;
CREATE POLICY "users_update_own"
  ON users FOR UPDATE
  TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (
    auth.uid() = id
    AND (
      role IN ('parent', 'rider', 'driver')
      OR public.vogyr_is_admin(auth.uid())
    )
  );

-- Admin cross-user update (same-club) stays, but scope to
-- authenticated explicitly.
DROP POLICY IF EXISTS "users_update_admin" ON users;
CREATE POLICY "users_update_admin"
  ON users FOR UPDATE
  TO authenticated
  USING (public.vogyr_is_admin_of_club(auth.uid(), users.club));

-- Global admin update (any club) for the set-role RPC owner path.
DROP POLICY IF EXISTS "users_update_global_admin" ON users;
CREATE POLICY "users_update_global_admin"
  ON users FOR UPDATE
  TO authenticated
  USING (public.vogyr_is_admin(auth.uid()));


-- ── 4. DRIVER VERIFICATIONS: block self-verify ───────────────
-- Before: user could UPDATE status='verified' on their own row.
-- After: self-updates may only leave status='pending'; only admins
-- can set verified/rejected. A trigger enforces it even if RLS is
-- bypassed via a future permissive policy.

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='driver_verifications') THEN
    ALTER TABLE driver_verifications ENABLE ROW LEVEL SECURITY;

    DROP POLICY IF EXISTS "driver_verifications_update_own" ON driver_verifications;
    CREATE POLICY "driver_verifications_update_own"
      ON driver_verifications FOR UPDATE
      TO authenticated
      USING (auth.uid() = user_id)
      WITH CHECK (
        auth.uid() = user_id
        AND (
          status = 'pending'
          OR public.vogyr_is_admin(auth.uid())
        )
      );

    DROP POLICY IF EXISTS "driver_verifications_update_admin" ON driver_verifications;
    CREATE POLICY "driver_verifications_update_admin"
      ON driver_verifications FOR UPDATE
      TO authenticated
      USING (public.vogyr_is_admin(auth.uid()));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.vogyr_force_reverify()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Admins bypass.
  IF public.vogyr_is_admin(auth.uid()) THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;
  -- Non-admin self-update: any change to sensitive docs resets to pending.
  IF NEW.status IS DISTINCT FROM 'pending' THEN
    NEW.status := 'pending';
  END IF;
  NEW.verified_at := NULL;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_force_reverify ON driver_verifications;
CREATE TRIGGER trg_force_reverify
  BEFORE UPDATE ON driver_verifications
  FOR EACH ROW
  EXECUTE FUNCTION public.vogyr_force_reverify();


-- ── 5. TRUST SCORES: block self-escalation ───────────────────
-- Users legitimately set id_document_uploaded=true on upload, but
-- must never raise trust_score/trust_level or clear admin flags.
-- Enforced with a trigger (column-granular, RLS can't do this).

CREATE OR REPLACE FUNCTION public.vogyr_protect_trust_scores()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.vogyr_is_admin(auth.uid()) THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;
  -- Non-admin: freeze privileged columns to their old values.
  NEW.trust_score := OLD.trust_score;
  NEW.trust_level := OLD.trust_level;
  NEW.id_document_verified := OLD.id_document_verified;
  NEW.admin_review_status := OLD.admin_review_status;
  NEW.admin_note := OLD.admin_note;
  NEW.background_check_status := OLD.background_check_status;
  NEW.email_verified := OLD.email_verified;
  NEW.phone_verified := OLD.phone_verified;
  NEW.profile_complete := OLD.profile_complete;
  NEW.verified_at := OLD.verified_at;
  NEW.flagged_reasons := OLD.flagged_reasons;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='user_trust_scores') THEN
    DROP TRIGGER IF EXISTS trg_protect_trust_scores ON user_trust_scores;
    CREATE TRIGGER trg_protect_trust_scores
      BEFORE UPDATE ON user_trust_scores
      FOR EACH ROW
      EXECUTE FUNCTION public.vogyr_protect_trust_scores();
  END IF;
END $$;


-- ── 6. ADMIN INVITE CODE: move server-side + rotation ─────────
-- Before: code 'VOGYR_ADMIN_2026' hardcoded in public JS + SQL in
-- the public repo — not a secret. After: code lives only in
-- admin_settings (RLS denies all direct reads) and is checked
-- inside SECURITY DEFINER functions. Bootstrap-any-code is
-- DISABLED once the first admin exists.

CREATE TABLE IF NOT EXISTS admin_settings (
  id int PRIMARY KEY CHECK (id = 1),
  invite_code text NOT NULL DEFAULT '',
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now()
);

ALTER TABLE admin_settings ENABLE ROW LEVEL SECURITY;
-- No SELECT/INSERT/UPDATE/DELETE policies for anon/authenticated =
-- deny all. Only postgres/service_role + SECURITY DEFINER funcs
-- can read/write. (Do NOT add permissive policies here.)
DROP POLICY IF EXISTS "admin_settings_none" ON admin_settings;

-- Seed row (empty = bootstrap mode: first caller may set the code).
INSERT INTO admin_settings (id, invite_code)
VALUES (1, '')
ON CONFLICT (id) DO NOTHING;

-- Admin-only rotation function.
CREATE OR REPLACE FUNCTION public.vogyr_set_admin_code(new_code text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.vogyr_is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Admins only';
  END IF;
  IF new_code IS NULL OR char_length(trim(new_code)) < 12 THEN
    RAISE EXCEPTION 'Code must be at least 12 characters';
  END IF;
  UPDATE admin_settings
  SET invite_code = trim(new_code), updated_at = now()
  WHERE id = 1;
  RETURN true;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_set_admin_code(text) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_set_admin_code(text) TO authenticated;

-- Hardened claim function (replaces 007 version).
CREATE OR REPLACE FUNCTION public.vogyr_claim_admin(invite_code text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  admin_count int;
  expected text;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT count(*) INTO admin_count FROM users WHERE role = 'admin';
  SELECT admin_settings.invite_code INTO expected FROM admin_settings WHERE id = 1;

  -- Bootstrap: only when NO admin exists AND no code has been set yet.
  -- After the first admin exists, a matching code is always required.
  IF admin_count = 0 AND (expected IS NULL OR expected = '') THEN
    UPDATE users SET role = 'admin' WHERE id = caller;
    RETURN FOUND;
  END IF;

  IF expected IS NULL OR expected = '' THEN
    RETURN false;
  END IF;

  IF invite_code = expected THEN
    UPDATE users SET role = 'admin' WHERE id = caller;
    RETURN FOUND;
  ELSE
    RETURN false;
  END IF;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_claim_admin(text) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_claim_admin(text) TO authenticated;


-- ── 7. SECURE RPCs: DB is the authority ──────────────────────
-- The frontend keeps its convenience checks, but these functions
-- re-validate everything server-side with atomic seat handling.

-- Notify: validated insert into notifications.
CREATE OR REPLACE FUNCTION public.vogyr_notify(
  target_id uuid, ntype text, nmessage text, ref_id uuid DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF target_id IS NULL OR ntype IS NULL OR nmessage IS NULL THEN RETURN false; END IF;
  IF char_length(nmessage) > 500 THEN
    nmessage := left(nmessage, 500);
  END IF;
  INSERT INTO notifications (user_id, type, message, reference_id, read)
  VALUES (target_id, ntype, nmessage, ref_id, false);
  RETURN true;
EXCEPTION WHEN OTHERS THEN
  RETURN false;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_notify(uuid, text, text, uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_notify(uuid, text, text, uuid) TO authenticated;

-- Accept request: driver-only, atomic seat decrement.
CREATE OR REPLACE FUNCTION public.vogyr_accept_request(req_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  r RECORD;
  ride RECORD;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT * INTO r FROM requests WHERE id = req_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Request not found'); END IF;

  SELECT * INTO ride FROM rides WHERE id = r.ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;

  -- Only the driver (or club staff) may accept.
  IF ride.driver_id <> caller
     AND NOT public.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only the driver can accept this request');
  END IF;

  IF r.status <> 'pending' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Request is no longer pending');
  END IF;

  IF ride.seats_available <= 0 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'No seats remaining');
  END IF;

  UPDATE rides SET seats_available = seats_available - 1
  WHERE id = ride.id AND seats_available > 0;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Seat was just taken');
  END IF;

  UPDATE requests SET status = 'accepted' WHERE id = req_id AND status = 'pending';
  IF NOT FOUND THEN
    -- Roll back seat on race.
    UPDATE rides SET seats_available = seats_available + 1 WHERE id = ride.id;
    RETURN jsonb_build_object('ok', false, 'error', 'Request changed, try again');
  END IF;

  PERFORM public.vogyr_notify(r.rider_id, 'accepted',
    'Your ride request was accepted.', req_id);

  RETURN jsonb_build_object('ok', true, 'parent_approval', r.parent_approval_status);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_accept_request(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_accept_request(uuid) TO authenticated;

-- Decline request: driver or club staff.
CREATE OR REPLACE FUNCTION public.vogyr_decline_request(req_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  r RECORD;
  ride RECORD;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO r FROM requests WHERE id = req_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Request not found'); END IF;
  SELECT * INTO ride FROM rides WHERE id = r.ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT public.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not allowed');
  END IF;
  UPDATE requests SET status = 'declined' WHERE id = req_id;
  PERFORM public.vogyr_notify(r.rider_id, 'declined',
    'Your ride request was declined.', req_id);
  RETURN jsonb_build_object('ok', true);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_decline_request(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_decline_request(uuid) TO authenticated;

-- Parent approval: rider-only, only after driver accepted.
CREATE OR REPLACE FUNCTION public.vogyr_parent_approval(req_id uuid, approved boolean)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  r RECORD;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO r FROM requests WHERE id = req_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Request not found'); END IF;
  IF r.rider_id <> caller THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only the requesting parent can approve');
  END IF;
  IF r.status <> 'accepted' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Driver must accept first');
  END IF;
  UPDATE requests
  SET parent_approval_status = CASE WHEN approved THEN 'approved' ELSE 'denied' END,
      parent_approved_at = CASE WHEN approved THEN now() ELSE NULL END
  WHERE id = req_id;
  PERFORM public.vogyr_notify(r.driver_id,
    CASE WHEN approved THEN 'parent_approved' ELSE 'parent_denied' END,
    CASE WHEN approved THEN 'Parent approved you as driver.' ELSE 'Parent did not approve.' END,
    req_id);
  RETURN jsonb_build_object('ok', true);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_parent_approval(uuid, boolean) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_parent_approval(uuid, boolean) TO authenticated;

-- Cancel ride: owner or club staff; declines pending/accepted requests.
CREATE OR REPLACE FUNCTION public.vogyr_cancel_ride(p_ride_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  ride RECORD;
  aff RECORD;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  SELECT * INTO ride FROM rides WHERE id = p_ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT public.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Not allowed to cancel this ride');
  END IF;
  UPDATE rides SET status = 'cancelled' WHERE id = p_ride_id;
  FOR aff IN SELECT id, rider_id FROM requests
             WHERE ride_id = p_ride_id AND status IN ('pending','accepted') LOOP
    UPDATE requests SET status = 'declined' WHERE id = aff.id;
    PERFORM public.vogyr_notify(aff.rider_id, 'cancelled',
      'Your ride was cancelled by the driver.', aff.id);
  END LOOP;
  RETURN jsonb_build_object('ok', true);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_cancel_ride(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_cancel_ride(uuid) TO authenticated;

-- Set user role: admin-only.
CREATE OR REPLACE FUNCTION public.vogyr_set_user_role(target_id uuid, new_role text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT public.vogyr_is_admin(caller) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Admins only');
  END IF;
  IF new_role NOT IN ('parent','rider','driver','coach','admin') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Invalid role');
  END IF;
  UPDATE users SET role = new_role WHERE id = target_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'User not found');
  END IF;
  RETURN jsonb_build_object('ok', true);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_set_user_role(uuid, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_set_user_role(uuid, text) TO authenticated;

-- Trip transition: driver-only, blocks start while parent approval pending.
CREATE OR REPLACE FUNCTION public.vogyr_trip_transition(p_ride_id uuid, to_status text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  ride RECORD;
  trip RECORD;
  pending_count int;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF to_status NOT IN ('scheduled','en_route','arrived','completed','cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Invalid status');
  END IF;
  SELECT * INTO ride FROM rides WHERE id = p_ride_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'Ride not found'); END IF;
  IF ride.driver_id <> caller
     AND NOT public.vogyr_is_staff_of_club(caller, ride.club) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only the driver can update this trip');
  END IF;
  SELECT * INTO trip FROM trips WHERE ride_id = p_ride_id;
  IF NOT FOUND THEN
    INSERT INTO trips (ride_id, driver_id, status)
    VALUES (p_ride_id, ride.driver_id, 'scheduled')
    RETURNING * INTO trip;
  END IF;
  IF trip.status IN ('completed','cancelled') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Trip already finished');
  END IF;
  IF to_status = 'en_route' THEN
    SELECT count(*) INTO pending_count FROM requests
    WHERE ride_id = p_ride_id AND status = 'accepted'
      AND parent_approval_status = 'pending';
    IF pending_count > 0 THEN
      RETURN jsonb_build_object('ok', false, 'error', 'Waiting for parent approval');
    END IF;
    UPDATE trips SET status='en_route', started_at=now() WHERE id=trip.id;
  ELSIF to_status = 'arrived' THEN
    UPDATE trips SET status='arrived', arrived_at=now() WHERE id=trip.id;
  ELSIF to_status = 'completed' THEN
    UPDATE trips SET status='completed', completed_at=now() WHERE id=trip.id;
    UPDATE rides SET status='completed' WHERE id=p_ride_id;
  ELSIF to_status = 'cancelled' THEN
    UPDATE trips SET status='cancelled', cancelled_at=now() WHERE id=trip.id;
  ELSE
    UPDATE trips SET status=to_status WHERE id=trip.id;
  END IF;
  RETURN jsonb_build_object('ok', true, 'trip_id', trip.id);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.vogyr_trip_transition(uuid, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.vogyr_trip_transition(uuid, text) TO authenticated;


-- ── 8. Tighten remaining permissive policies ──────────────────

-- notifications: keep direct INSERT working for now (app calls it),
-- but scope to authenticated explicitly. New code should use
-- vogyr_notify RPC instead.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='notifications') THEN
    ALTER TABLE notifications ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS "notifications_insert_service" ON notifications;
    CREATE POLICY "notifications_insert_service"
      ON notifications FOR INSERT
      TO authenticated
      WITH CHECK (auth.uid() IS NOT NULL);
    DROP POLICY IF EXISTS "notifications_select_own" ON notifications;
    CREATE POLICY "notifications_select_own"
      ON notifications FOR SELECT
      TO authenticated
      USING (auth.uid() = user_id);
    DROP POLICY IF EXISTS "notifications_update_own" ON notifications;
    CREATE POLICY "notifications_update_own"
      ON notifications FOR UPDATE
      TO authenticated
      USING (auth.uid() = user_id);
  END IF;
END $$;

-- requests: ensure anon has no access (policies are authenticated
-- by default when TO authenticated is set; recreate core ones).
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='requests') THEN
    ALTER TABLE requests ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS "requests_insert_auth" ON requests;
    CREATE POLICY "requests_insert_auth"
      ON requests FOR INSERT
      TO authenticated
      WITH CHECK (auth.uid() = rider_id);
  END IF;
END $$;

-- messages: ensure authenticated-only.
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.tables WHERE table_name='messages') THEN
    ALTER TABLE messages ENABLE ROW LEVEL SECURITY;
  END IF;
END $$;


-- ============================================================
-- ROTATION INSTRUCTIONS (do this in Supabase SQL Editor,
-- never commit the real code to git):
--
--   1. Run this entire file.
--   2. If this is a fresh install with no admin yet, the FIRST
--      authenticated user to call vogyr_claim_admin('anything')
--      becomes admin (bootstrap once). Log in, claim, then
--      immediately set a real secret:
--
--        SELECT public.vogyr_set_admin_code('REPLACE-WITH-32-RANDOM-CHARS');
--
--   3. If admins already exist, set the code right away with the
--      same SELECT above (must be logged in as admin via
--      service-role SQL or an existing admin session).
--   4. Delete the old public code from git history if it was ever
--      committed (it was: VOGYR_ADMIN_2026). Rotating makes the
--      leaked value useless.
--   5. Verify anon cannot read rides:
--
--        -- as anon (no auth): should return 0 rows / permission error
--        SELECT * FROM rides LIMIT 1;
--
-- ============================================================
