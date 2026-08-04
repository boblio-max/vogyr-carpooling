-- ============================================================
-- Migration 004: Coach Dashboard & Academy Management
--
-- Adds:
--   * players            (team roster entries)
--   * practices          (scheduled practices)
--   * attendance         (per-player status: attending / not_attending / pending)
--   * academy_settings   (configurable attendance alert threshold)
--   * RLS so coaches/admins can read the club's ride requests,
--     rides, and users (additive — existing flows untouched)
--   * Realtime for players / practices / attendance
--
-- Run this in the Supabase SQL Editor.
-- ============================================================

-- ── USERS: defensive RLS ─────────────────────────────────────
-- The `users` table may currently be RLS-disabled (open) or
-- RLS-enabled with no policies. Either way these policies are
-- additive and safe: self access is preserved, and coaches /
-- admins can read users within their own club.
ALTER TABLE users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "users_select_self" ON users;
CREATE POLICY "users_select_self"
  ON users FOR SELECT
  USING (auth.uid() = id);

DROP POLICY IF EXISTS "users_select_same_club" ON users;
CREATE POLICY "users_select_same_club"
  ON users FOR SELECT
  USING (
    auth.uid() = id
    OR EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND (me.role IN ('coach', 'admin') OR me.club = users.club)
    )
  );

DROP POLICY IF EXISTS "users_insert_own" ON users;
CREATE POLICY "users_insert_own"
  ON users FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "users_update_own" ON users;
CREATE POLICY "users_update_own"
  ON users FOR UPDATE
  USING (auth.uid() = id);

DROP POLICY IF EXISTS "users_update_admin" ON users;
CREATE POLICY "users_update_admin"
  ON users FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role = 'admin'
        AND me.club = users.club
    )
  );


-- ── REQUESTS: coach visibility + management ──────────────────

DROP POLICY IF EXISTS "requests_select_club_coaches" ON requests;
CREATE POLICY "requests_select_club_coaches"
  ON requests FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM users me
      JOIN rides r ON r.id = requests.ride_id
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = r.club
    )
  );

DROP POLICY IF EXISTS "requests_update_club_coaches" ON requests;
CREATE POLICY "requests_update_club_coaches"
  ON requests FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      JOIN rides r ON r.id = requests.ride_id
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = r.club
    )
  );


-- ── RIDES: coach cancel/reassign ─────────────────────────────

DROP POLICY IF EXISTS "rides_update_club_coaches" ON rides;
CREATE POLICY "rides_update_club_coaches"
  ON rides FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = rides.club
    )
  );


-- ── PLAYERS (team roster) ────────────────────────────────────

CREATE TABLE IF NOT EXISTS players (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  club text DEFAULT '',
  team text DEFAULT '',
  user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  name text NOT NULL,
  parent_name text DEFAULT '',
  emergency_contact text DEFAULT '',
  is_active boolean DEFAULT true,
  created_at timestamptz DEFAULT now()
);

ALTER TABLE players ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "players_select_club" ON players;
CREATE POLICY "players_select_club"
  ON players FOR SELECT
  USING (
    auth.uid() = user_id
    OR EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND (me.role IN ('coach', 'admin') OR me.club = players.club)
    )
  );

DROP POLICY IF EXISTS "players_insert_staff" ON players;
CREATE POLICY "players_insert_staff"
  ON players FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND (me.role IN ('coach', 'admin') AND me.club = players.club)
    )
  );

DROP POLICY IF EXISTS "players_update_staff_or_self" ON players;
CREATE POLICY "players_update_staff_or_self"
  ON players FOR UPDATE
  USING (
    auth.uid() = user_id
    OR EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = players.club
    )
  );

DROP POLICY IF EXISTS "players_delete_staff" ON players;
CREATE POLICY "players_delete_staff"
  ON players FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = players.club
    )
  );


-- ── PRACTICES ────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS practices (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  club text DEFAULT '',
  team text DEFAULT '',
  title text DEFAULT 'Practice',
  date date,
  time text DEFAULT '',
  location text DEFAULT '',
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  alert_sent_at timestamptz,
  created_at timestamptz DEFAULT now()
);

ALTER TABLE practices ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "practices_select_club" ON practices;
CREATE POLICY "practices_select_club"
  ON practices FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND (me.role IN ('coach', 'admin') OR me.club = practices.club)
    )
  );

DROP POLICY IF EXISTS "practices_insert_staff" ON practices;
CREATE POLICY "practices_insert_staff"
  ON practices FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = practices.club
    )
  );

DROP POLICY IF EXISTS "practices_update_staff" ON practices;
CREATE POLICY "practices_update_staff"
  ON practices FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = practices.club
    )
  );

DROP POLICY IF EXISTS "practices_delete_staff" ON practices;
CREATE POLICY "practices_delete_staff"
  ON practices FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = practices.club
    )
  );


-- ── ATTENDANCE ───────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS attendance (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  practice_id uuid REFERENCES practices(id) ON DELETE CASCADE NOT NULL,
  player_id uuid REFERENCES players(id) ON DELETE CASCADE NOT NULL,
  status text DEFAULT 'pending'
    CHECK (status IN ('attending', 'not_attending', 'pending')),
  source text DEFAULT 'manual',
  updated_at timestamptz DEFAULT now(),
  UNIQUE (practice_id, player_id)
);

ALTER TABLE attendance ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "attendance_select_club" ON attendance;
CREATE POLICY "attendance_select_club"
  ON attendance FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM practices p
      JOIN players pl ON pl.club = p.club
      WHERE p.id = attendance.practice_id
        AND pl.id = attendance.player_id
        AND EXISTS (
          SELECT 1 FROM users me
          WHERE me.id = auth.uid()
            AND (me.role IN ('coach', 'admin') OR me.club = p.club)
        )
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
        AND EXISTS (
          SELECT 1 FROM users me
          WHERE me.id = auth.uid()
            AND (me.role IN ('coach', 'admin')
              OR me.club = p.club
              OR pl.user_id = auth.uid())
        )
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
        AND EXISTS (
          SELECT 1 FROM users me
          WHERE me.id = auth.uid()
            AND (me.role IN ('coach', 'admin')
              OR me.club = p.club
              OR pl.user_id = auth.uid())
        )
    )
  );

DROP POLICY IF EXISTS "attendance_delete_staff" ON attendance;
CREATE POLICY "attendance_delete_staff"
  ON attendance FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM practices p
      WHERE p.id = attendance.practice_id
        AND EXISTS (
          SELECT 1 FROM users me
          WHERE me.id = auth.uid()
            AND me.role IN ('coach', 'admin')
            AND me.club = p.club
        )
    )
  );


-- ── ACADEMY SETTINGS ─────────────────────────────────────────

CREATE TABLE IF NOT EXISTS academy_settings (
  club text PRIMARY KEY,
  attendance_alert_threshold int DEFAULT 60,
  updated_at timestamptz DEFAULT now()
);

ALTER TABLE academy_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "academy_settings_select_club" ON academy_settings;
CREATE POLICY "academy_settings_select_club"
  ON academy_settings FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND (me.role IN ('coach', 'admin') OR me.club = academy_settings.club)
    )
  );

DROP POLICY IF EXISTS "academy_settings_insert_staff" ON academy_settings;
CREATE POLICY "academy_settings_insert_staff"
  ON academy_settings FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = academy_settings.club
    )
  );

DROP POLICY IF EXISTS "academy_settings_update_staff" ON academy_settings;
CREATE POLICY "academy_settings_update_staff"
  ON academy_settings FOR UPDATE
  USING (
    EXISTS (
      SELECT 1 FROM users me
      WHERE me.id = auth.uid()
        AND me.role IN ('coach', 'admin')
        AND me.club = academy_settings.club
    )
  );


-- ── REALTIME ─────────────────────────────────────────────────

ALTER PUBLICATION supabase_realtime ADD TABLE players;
ALTER PUBLICATION supabase_realtime ADD TABLE practices;
ALTER PUBLICATION supabase_realtime ADD TABLE attendance;
ALTER PUBLICATION supabase_realtime ADD TABLE academy_settings;
