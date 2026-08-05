-- ============================================================
-- Migration 005: Fix RLS infinite recursion
--
-- PROBLEM
--   Migration 004 added policies whose expressions subquery the
--   `users` table (e.g. `users_select_same_club`):
--
--       USING (
--         auth.uid() = id
--         OR EXISTS (SELECT 1 FROM users me WHERE ...)
--       )
--
--   Postgres re-applies RLS inside that subquery, so evaluating the
--   policy triggers another evaluation of the same policy forever,
--   and every query fails with:
--
--       ERROR 42P17: infinite recursion detected in policy for
--       relation "users"
--
--   This broke `users`, `requests`, `messages`, `trip_events`,
--   `players`, `practices`, `attendance` and `academy_settings`
--   for all authenticated users.
--
-- FIX
--   Move every inner `users` lookup into SECURITY DEFINER helper
--   functions. Security-definer functions run as their owner
--   (postgres) and bypass RLS, so the policy subquery no longer
--   re-triggers the `users` policies.
--
-- Run this in the Supabase SQL Editor. Idempotent — safe to re-run.
-- ============================================================

-- ── SECURITY DEFINER HELPERS ─────────────────────────────────
-- These run as the function owner (postgres) so they bypass RLS.

CREATE OR REPLACE FUNCTION public.vogyr_can_see_user(uid uuid, target_id uuid, target_club text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    uid = target_id
    OR EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = uid
        AND (me.role IN ('coach', 'admin') OR me.club = target_club)
    )
$$;

CREATE OR REPLACE FUNCTION public.vogyr_can_see_club(uid uuid, club text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM users me
    WHERE me.id = uid
      AND (me.role IN ('coach', 'admin') OR me.club = club)
  )
$$;

CREATE OR REPLACE FUNCTION public.vogyr_is_staff_of_club(uid uuid, club text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM users me
    WHERE me.id = uid
      AND me.role IN ('coach', 'admin')
      AND me.club = club
  )
$$;

CREATE OR REPLACE FUNCTION public.vogyr_is_admin_of_club(uid uuid, club text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM users me
    WHERE me.id = uid
      AND me.role = 'admin'
      AND me.club = club
  )
$$;

-- Policies run as the querying role; make sure every role that hits
-- them can call the helpers. (Supabase defaults grant EXECUTE to
-- PUBLIC, so these grants are belt-and-suspenders.)
GRANT EXECUTE ON FUNCTION public.vogyr_can_see_user(uuid, uuid, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_can_see_club(uuid, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_is_staff_of_club(uuid, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_is_admin_of_club(uuid, text) TO anon, authenticated;


-- ── USERS ─────────────────────────────────────────────────────

DROP POLICY IF EXISTS "users_select_same_club" ON users;
CREATE POLICY "users_select_same_club"
  ON users FOR SELECT
  USING (public.vogyr_can_see_user(auth.uid(), id, club));

DROP POLICY IF EXISTS "users_update_admin" ON users;
CREATE POLICY "users_update_admin"
  ON users FOR UPDATE
  USING (public.vogyr_is_admin_of_club(auth.uid(), club));

-- NOTE: "users_select_self", "users_insert_own" and
-- "users_update_own" reference only auth.uid() and are kept as-is.


-- ── REQUESTS ─────────────────────────────────────────────────

DROP POLICY IF EXISTS "requests_select_club_coaches" ON requests;
CREATE POLICY "requests_select_club_coaches"
  ON requests FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM rides r
      WHERE r.id = requests.ride_id
        AND public.vogyr_is_staff_of_club(auth.uid(), r.club)
    )
  );

DROP POLICY IF EXISTS "requests_update_club_coaches" ON requests;
CREATE POLICY "requests_update_club_coaches"
  ON requests FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM rides r
      WHERE r.id = requests.ride_id
        AND public.vogyr_is_staff_of_club(auth.uid(), r.club)
    )
  );


-- ── RIDES ────────────────────────────────────────────────────

DROP POLICY IF EXISTS "rides_update_club_coaches" ON rides;
CREATE POLICY "rides_update_club_coaches"
  ON rides FOR UPDATE
  USING (public.vogyr_is_staff_of_club(auth.uid(), rides.club));


-- ── PLAYERS ──────────────────────────────────────────────────

DROP POLICY IF EXISTS "players_select_club" ON players;
CREATE POLICY "players_select_club"
  ON players FOR SELECT
  USING (auth.uid() = user_id OR public.vogyr_can_see_club(auth.uid(), players.club));

DROP POLICY IF EXISTS "players_insert_staff" ON players;
CREATE POLICY "players_insert_staff"
  ON players FOR INSERT
  TO authenticated
  WITH CHECK (public.vogyr_is_staff_of_club(auth.uid(), players.club));

DROP POLICY IF EXISTS "players_update_staff_or_self" ON players;
CREATE POLICY "players_update_staff_or_self"
  ON players FOR UPDATE
  USING (auth.uid() = user_id OR public.vogyr_is_staff_of_club(auth.uid(), players.club));

DROP POLICY IF EXISTS "players_delete_staff" ON players;
CREATE POLICY "players_delete_staff"
  ON players FOR DELETE
  USING (public.vogyr_is_staff_of_club(auth.uid(), players.club));


-- ── PRACTICES ────────────────────────────────────────────────

DROP POLICY IF EXISTS "practices_select_club" ON practices;
CREATE POLICY "practices_select_club"
  ON practices FOR SELECT
  USING (public.vogyr_can_see_club(auth.uid(), practices.club));

DROP POLICY IF EXISTS "practices_insert_staff" ON practices;
CREATE POLICY "practices_insert_staff"
  ON practices FOR INSERT
  TO authenticated
  WITH CHECK (public.vogyr_is_staff_of_club(auth.uid(), practices.club));

DROP POLICY IF EXISTS "practices_update_staff" ON practices;
CREATE POLICY "practices_update_staff"
  ON practices FOR UPDATE
  USING (public.vogyr_is_staff_of_club(auth.uid(), practices.club));

DROP POLICY IF EXISTS "practices_delete_staff" ON practices;
CREATE POLICY "practices_delete_staff"
  ON practices FOR DELETE
  USING (public.vogyr_is_staff_of_club(auth.uid(), practices.club));


-- ── ATTENDANCE ───────────────────────────────────────────────

DROP POLICY IF EXISTS "attendance_select_club" ON attendance;
CREATE POLICY "attendance_select_club"
  ON attendance FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM practices p
      JOIN players pl ON pl.club = p.club
      WHERE p.id = attendance.practice_id
        AND pl.id = attendance.player_id
        AND public.vogyr_can_see_club(auth.uid(), p.club)
    )
  );

DROP POLICY IF EXISTS "attendance_insert_staff_or_self" ON attendance;
CREATE POLICY "attendance_insert_staff_or_self"
  ON attendance FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM practices p
      JOIN players pl ON pl.club = p.club
      WHERE p.id = attendance.practice_id
        AND pl.id = attendance.player_id
        AND (public.vogyr_can_see_club(auth.uid(), p.club) OR pl.user_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS "attendance_update_staff_or_self" ON attendance;
CREATE POLICY "attendance_update_staff_or_self"
  ON attendance FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM practices p
      JOIN players pl ON pl.club = p.club
      WHERE p.id = attendance.practice_id
        AND pl.id = attendance.player_id
        AND (public.vogyr_can_see_club(auth.uid(), p.club) OR pl.user_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS "attendance_delete_staff" ON attendance;
CREATE POLICY "attendance_delete_staff"
  ON attendance FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM practices p
      WHERE p.id = attendance.practice_id
        AND public.vogyr_is_staff_of_club(auth.uid(), p.club)
    )
  );


-- ── ACADEMY SETTINGS ─────────────────────────────────────────

DROP POLICY IF EXISTS "academy_settings_select_club" ON academy_settings;
CREATE POLICY "academy_settings_select_club"
  ON academy_settings FOR SELECT
  USING (public.vogyr_can_see_club(auth.uid(), academy_settings.club));

DROP POLICY IF EXISTS "academy_settings_insert_staff" ON academy_settings;
CREATE POLICY "academy_settings_insert_staff"
  ON academy_settings FOR INSERT
  TO authenticated
  WITH CHECK (public.vogyr_is_staff_of_club(auth.uid(), academy_settings.club));

DROP POLICY IF EXISTS "academy_settings_update_staff" ON academy_settings;
CREATE POLICY "academy_settings_update_staff"
  ON academy_settings FOR UPDATE
  USING (public.vogyr_is_staff_of_club(auth.uid(), academy_settings.club));
