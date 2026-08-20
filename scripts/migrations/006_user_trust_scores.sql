-- ============================================================
-- Migration 006: User Trust Scoring System
--
-- Adds:
--   * user_trust_scores    (composite trust scoring per user)
--   * verification_docs    (uploaded identity documents)
--   * SECURITY DEFINER helpers for visibility filtering
--   * Trigger to auto-create trust score on user signup
--   * Trigger to auto-update trust_level on score change
--
-- Run this in the Supabase SQL Editor. Idempotent.
-- ============================================================


-- ── USER TRUST SCORES ────────────────────────────────────────

CREATE TABLE IF NOT EXISTS user_trust_scores (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  trust_level text DEFAULT 'unverified'
    CHECK (trust_level IN ('trusted', 'unverified', 'untrusted', 'flagged')),
  trust_score int DEFAULT 0 CHECK (trust_score >= 0 AND trust_score <= 100),
  email_verified boolean DEFAULT false,
  phone_verified boolean DEFAULT false,
  profile_complete boolean DEFAULT false,
  id_document_uploaded boolean DEFAULT false,
  id_document_verified boolean DEFAULT false,
  background_check_status text DEFAULT 'not_started'
    CHECK (background_check_status IN ('not_started', 'pending', 'clear', 'flagged', 'failed')),
  admin_review_status text DEFAULT 'pending'
    CHECK (admin_review_status IN ('pending', 'approved', 'rejected')),
  admin_note text DEFAULT '',
  flagged_reasons text[] DEFAULT '{}',
  verified_at timestamptz,
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now()
);

ALTER TABLE user_trust_scores ENABLE ROW LEVEL SECURITY;

-- Users can read their own trust score
DROP POLICY IF EXISTS "trust_scores_select_own" ON user_trust_scores;
CREATE POLICY "trust_scores_select_own"
  ON user_trust_scores FOR SELECT
  USING (auth.uid() = user_id);

-- Admins can read all trust scores
DROP POLICY IF EXISTS "trust_scores_select_admin" ON user_trust_scores;
CREATE POLICY "trust_scores_select_admin"
  ON user_trust_scores FOR SELECT
  USING (public.vogyr_is_admin_of_club(auth.uid(), ''));

-- System inserts (via SECURITY DEFINER function)
DROP POLICY IF EXISTS "trust_scores_insert_system" ON user_trust_scores;
CREATE POLICY "trust_scores_insert_system"
  ON user_trust_scores FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

-- Users can update their own trust score (for document uploads)
DROP POLICY IF EXISTS "trust_scores_update_own" ON user_trust_scores;
CREATE POLICY "trust_scores_update_own"
  ON user_trust_scores FOR UPDATE
  USING (auth.uid() = user_id);

-- Admins can update any trust score
DROP POLICY IF EXISTS "trust_scores_update_admin" ON user_trust_scores;
CREATE POLICY "trust_scores_update_admin"
  ON user_trust_scores FOR UPDATE
  USING (public.vogyr_is_admin_of_club(auth.uid(), ''));


-- ── VERIFICATION DOCUMENTS ───────────────────────────────────

CREATE TABLE IF NOT EXISTS verification_docs (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE NOT NULL,
  doc_type text NOT NULL CHECK (doc_type IN ('drivers_license', 'insurance_card', 'other')),
  file_url text NOT NULL,
  file_name text DEFAULT '',
  uploaded_at timestamptz DEFAULT now(),
  reviewed_at timestamptz,
  reviewed_by uuid REFERENCES auth.users(id),
  review_status text DEFAULT 'pending'
    CHECK (review_status IN ('pending', 'approved', 'rejected')),
  review_note text DEFAULT ''
);

ALTER TABLE verification_docs ENABLE ROW LEVEL SECURITY;

-- Users can read their own documents
DROP POLICY IF EXISTS "verification_docs_select_own" ON verification_docs;
CREATE POLICY "verification_docs_select_own"
  ON verification_docs FOR SELECT
  USING (auth.uid() = user_id);

-- Admins can read all documents
DROP POLICY IF EXISTS "verification_docs_select_admin" ON verification_docs;
CREATE POLICY "verification_docs_select_admin"
  ON verification_docs FOR SELECT
  USING (public.vogyr_is_admin_of_club(auth.uid(), ''));

-- Users can insert their own documents
DROP POLICY IF EXISTS "verification_docs_insert_own" ON verification_docs;
CREATE POLICY "verification_docs_insert_own"
  ON verification_docs FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

-- Admins can update document review status
DROP POLICY IF EXISTS "verification_docs_update_admin" ON verification_docs;
CREATE POLICY "verification_docs_update_admin"
  ON verification_docs FOR UPDATE
  USING (public.vogyr_is_admin_of_club(auth.uid(), ''));


-- ── SECURITY DEFINER: Calculate Trust Score ──────────────────
-- Runs as postgres to bypass RLS when recalculating scores.

CREATE OR REPLACE FUNCTION public.vogyr_calculate_trust_score(target_user_id uuid)
RETURNS int
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  score int := 0;
  u RECORD;
  ts RECORD;
  ride_count int;
  report_count int;
BEGIN
  SELECT * INTO u FROM users WHERE id = target_user_id;
  IF NOT FOUND THEN RETURN 0; END IF;

  SELECT * INTO ts FROM user_trust_scores WHERE user_id = target_user_id;

  -- Email verified (+20)
  IF u.email IS NOT NULL AND u.email != '' THEN
    score := score + 20;
  END IF;

  -- Phone verified (+15)
  IF u.phone IS NOT NULL AND u.phone != '' THEN
    score := score + 15;
  END IF;

  -- Profile complete (+15): fullName, phone, address, club all filled
  IF u."fullName" IS NOT NULL AND u."fullName" != ''
     AND u.phone IS NOT NULL AND u.phone != ''
     AND u.address IS NOT NULL AND u.address != ''
     AND u.club IS NOT NULL AND u.club != '' THEN
    score := score + 15;
  END IF;

  -- ID document uploaded (+15)
  IF ts IS NOT NULL AND ts.id_document_uploaded THEN
    score := score + 15;
  END IF;

  -- Account age > 7 days (+10)
  IF u.created_at < (now() - interval '7 days') THEN
    score := score + 10;
  END IF;

  -- No reports filed against user (+10)
  SELECT count(*) INTO report_count
    FROM reports
    WHERE subject_id = target_user_id;
  IF report_count = 0 THEN
    score := score + 10;
  END IF;

  -- At least 1 completed ride (+15)
  SELECT count(*) INTO ride_count
    FROM rides
    WHERE (driver_id = target_user_id OR rider_id = target_user_id)
      AND status = 'completed';
  IF ride_count > 0 THEN
    score := score + 15;
  END IF;

  RETURN least(score, 100);
END;
$$;

GRANT EXECUTE ON FUNCTION public.vogyr_calculate_trust_score(uuid) TO anon, authenticated;


-- ── SECURITY DEFINER: Is User Visible ────────────────────────
-- Returns true if user is trusted or unverified (not hidden).

CREATE OR REPLACE FUNCTION public.vogyr_is_user_visible(target_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    (SELECT trust_level IN ('trusted', 'unverified')
     FROM user_trust_scores
     WHERE user_id = target_id),
    true  -- No trust score yet = visible (new user before score is created)
  )
$$;

GRANT EXECUTE ON FUNCTION public.vogyr_is_user_visible(uuid) TO anon, authenticated;


-- ── TRIGGER: Auto-create trust score on user creation ────────

CREATE OR REPLACE FUNCTION public.vogyr_handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO user_trust_scores (user_id, trust_level, trust_score, email_verified)
  VALUES (
    NEW.id,
    'unverified',
    20,  -- base score for having an account
    (NEW.email IS NOT NULL AND NEW.email != '')
  )
  ON CONFLICT (user_id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.vogyr_handle_new_user();


-- ── TRIGGER: Auto-update trust_level on score change ─────────

CREATE OR REPLACE FUNCTION public.vogyr_update_trust_level()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  new_level text;
BEGIN
  -- Determine trust level from score
  IF NEW.trust_score >= 70 THEN
    new_level := 'trusted';
  ELSIF NEW.trust_score >= 40 THEN
    new_level := 'unverified';
  ELSE
    new_level := 'untrusted';
  END IF;

  -- Override if flagged
  IF NEW.admin_review_status = 'rejected' THEN
    new_level := 'flagged';
  END IF;

  NEW.trust_level := new_level;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_trust_score_change ON user_trust_scores;
CREATE TRIGGER on_trust_score_change
  BEFORE UPDATE OF trust_score, admin_review_status ON user_trust_scores
  FOR EACH ROW
  EXECUTE FUNCTION public.vogyr_update_trust_level();


-- ── REALTIME ─────────────────────────────────────────────────

ALTER PUBLICATION supabase_realtime ADD TABLE user_trust_scores;
