-- ============================================================
-- Migration 001: Fix Row-Level Security policies
-- for 'rides' and 'requests' tables
--
-- Run this in the Supabase SQL Editor to fix:
--   "New row violates row-level security policy for 'rides'"
--   "New row violates row-level security policy for 'requests'"
-- ============================================================

-- ── RIDES TABLE ──────────────────────────────────────────────

-- Enable RLS (safe to re-run)
ALTER TABLE rides ENABLE ROW LEVEL SECURITY;

-- Allow authenticated users to insert rides (Offer a Ride)
DROP POLICY IF EXISTS "rides_insert_auth" ON rides;
CREATE POLICY "rides_insert_auth"
  ON rides FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = driver_id);

-- Allow anyone to read rides (Find a Ride / search)
DROP POLICY IF EXISTS "rides_select_public" ON rides;
CREATE POLICY "rides_select_public"
  ON rides FOR SELECT
  USING (true);

-- Allow the driver to update their own rides (seat decrement, etc.)
DROP POLICY IF EXISTS "rides_update_owner" ON rides;
CREATE POLICY "rides_update_owner"
  ON rides FOR UPDATE
  USING (auth.uid() = driver_id);


-- ── REQUESTS TABLE ───────────────────────────────────────────

ALTER TABLE requests ENABLE ROW LEVEL SECURITY;

-- Allow authenticated riders to insert match requests (Find a Ride → Request Match)
DROP POLICY IF EXISTS "requests_insert_auth" ON requests;
CREATE POLICY "requests_insert_auth"
  ON requests FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = rider_id);

-- Allow rider or driver to read their own requests
DROP POLICY IF EXISTS "requests_select_parties" ON requests;
CREATE POLICY "requests_select_parties"
  ON requests FOR SELECT
  USING (auth.uid() = rider_id OR auth.uid() = driver_id);

-- Allow driver to update status (accept / decline)
DROP POLICY IF EXISTS "requests_update_driver" ON requests;
CREATE POLICY "requests_update_driver"
  ON requests FOR UPDATE
  USING (auth.uid() = driver_id);


-- ── MESSAGES TABLE (if not already covered) ──────────────────

ALTER TABLE messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "messages_insert_parties" ON messages;
CREATE POLICY "messages_insert_parties"
  ON messages FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM requests
      WHERE requests.id = messages.request_id
        AND (requests.rider_id = auth.uid() OR requests.driver_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS "messages_select_parties" ON messages;
CREATE POLICY "messages_select_parties"
  ON messages FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM requests
      WHERE requests.id = messages.request_id
        AND (requests.rider_id = auth.uid() OR requests.driver_id = auth.uid())
    )
  );


-- ── NOTIFICATIONS TABLE ──────────────────────────────────────

ALTER TABLE notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "notifications_insert_service" ON notifications;
CREATE POLICY "notifications_insert_service"
  ON notifications FOR INSERT
  TO authenticated
  WITH CHECK (true);

DROP POLICY IF EXISTS "notifications_select_own" ON notifications;
CREATE POLICY "notifications_select_own"
  ON notifications FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "notifications_update_own" ON notifications;
CREATE POLICY "notifications_update_own"
  ON notifications FOR UPDATE
  USING (auth.uid() = user_id);
