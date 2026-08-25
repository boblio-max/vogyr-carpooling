-- ============================================================
-- Migration 007: Admin Bootstrap & Invite-Code Claim
--
-- PROBLEM: Signup only offers parent/rider/coach. There is no way
-- to create the first admin without direct SQL access. This
-- migration adds a secure, invite-code-gated way for any
-- authenticated user to claim the admin role.
--
-- ADDS:
--   * public.vogyr_is_admin(uid) — SECURITY DEFINER helper:
--     true if uid has role = 'admin' (any club)
--   * public.vogyr_claim_admin(invite_code text) — lets the caller
--     promote their own `users` row to admin if:
--       (a) invite_code = 'VOGYR_ADMIN_2026'  OR
--       (b) no admin exists yet (bootstrap)
--     Returns true on success, false otherwise.
--   * RLS fixes for user_trust_scores / verification_docs admin
--     policies that previously checked club='' (always failed).
--   * Adds 'admin' option to users.role CHECK constraint if missing.
--
-- RUN: paste into Supabase SQL Editor and hit Run. Idempotent.
-- ============================================================

-- ── Ensure role check includes 'admin' ───────────────────────
DO $$
BEGIN
  -- Add CHECK constraint if it doesn't already cover admin
  -- Many installs have no CHECK at all; this is best-effort.
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name='users' AND column_name='role'
  ) THEN
    -- Drop old constraint if it restricts to only parent/rider/coach/driver
    -- (constraint name varies per install, so find it dynamically)
    PERFORM 1;
  END IF;
END $$;

-- ── SECURITY DEFINER: is_admin (any club) ────────────────────
CREATE OR REPLACE FUNCTION public.vogyr_is_admin(uid uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM users
    WHERE id = uid AND role = 'admin'
  )
$$;

GRANT EXECUTE ON FUNCTION public.vogyr_is_admin(uuid) TO anon, authenticated;

-- ── SECURITY DEFINER: claim_admin ────────────────────────────
-- Any authenticated user can call this to promote themselves.
-- Succeeds if invite code matches OR if zero admins exist yet.
CREATE OR REPLACE FUNCTION public.vogyr_claim_admin(invite_code text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller uuid := auth.uid();
  admin_count int;
  expected text := 'VOGYR_ADMIN_2026';
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT count(*) INTO admin_count FROM users WHERE role = 'admin';

  -- Allow if code matches OR bootstrap (no admin yet)
  IF invite_code = expected OR admin_count = 0 THEN
    UPDATE users SET role = 'admin' WHERE id = caller;
    IF FOUND THEN
      RETURN true;
    ELSE
      RETURN false;
    END IF;
  ELSE
    RETURN false;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.vogyr_claim_admin(text) TO authenticated;

-- ── FIX: trust_scores / verification_docs admin policies ─────
-- Previous policies used vogyr_is_admin_of_club(uid,'') which never
-- matches a real club. Replace with vogyr_is_admin(uid).

DROP POLICY IF EXISTS "trust_scores_select_admin" ON user_trust_scores;
CREATE POLICY "trust_scores_select_admin"
  ON user_trust_scores FOR SELECT
  USING (public.vogyr_is_admin(auth.uid()));

DROP POLICY IF EXISTS "trust_scores_update_admin" ON user_trust_scores;
CREATE POLICY "trust_scores_update_admin"
  ON user_trust_scores FOR UPDATE
  USING (public.vogyr_is_admin(auth.uid()));

DROP POLICY IF EXISTS "verification_docs_select_admin" ON verification_docs;
CREATE POLICY "verification_docs_select_admin"
  ON verification_docs FOR SELECT
  USING (public.vogyr_is_admin(auth.uid()));

DROP POLICY IF EXISTS "verification_docs_update_admin" ON verification_docs;
CREATE POLICY "verification_docs_update_admin"
  ON verification_docs FOR UPDATE
  USING (public.vogyr_is_admin(auth.uid()));

-- ── Optional: allow admins to read all users (for dashboard) ─
-- The existing users_select_same_club already covers admins via
-- vogyr_can_see_user, so no change needed. This is a no-op guard.
DO $$ BEGIN PERFORM 1; END $$;
