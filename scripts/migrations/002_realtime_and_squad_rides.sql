-- ============================================================
-- Migration 002: Enable Supabase Realtime for requests,
-- notifications, and rides tables; add team column to rides
-- and users tables.
--
-- Run this in the Supabase SQL Editor.
-- ============================================================

-- ── ENABLE REALTIME ──────────────────────────────────────────

-- Add tables to the Supabase Realtime publication
ALTER PUBLICATION supabase_realtime ADD TABLE requests;
ALTER PUBLICATION supabase_realtime ADD TABLE notifications;
ALTER PUBLICATION supabase_realtime ADD TABLE rides;


-- ── ADD TEAM COLUMN TO RIDES ────────────────────────────────

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'rides' AND column_name = 'team'
  ) THEN
    ALTER TABLE rides ADD COLUMN team text DEFAULT '';
  END IF;
END $$;


-- ── ADD TEAM COLUMN TO USERS ────────────────────────────────

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'users' AND column_name = 'team'
  ) THEN
    ALTER TABLE users ADD COLUMN team text DEFAULT '';
  END IF;
END $$;
