-- ============================================================
-- Migration 002: Enable Supabase Realtime for requests,
-- notifications, and rides tables; add team column to rides
-- and users tables.
--
-- Run this in the Supabase SQL Editor.
-- ============================================================

-- ── ENABLE REALTIME ──────────────────────────────────────────

-- Add tables to the Supabase Realtime publication (idempotent:
-- each table is only added if it isn't already a member).
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'requests'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE requests;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'notifications'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE notifications;
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'rides'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE rides;
  END IF;
END $$;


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
