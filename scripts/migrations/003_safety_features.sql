-- ============================================================
-- Migration 003: Youth-Safety Feature Set
--
-- Adds:
--   * driver_verifications     (license, insurance, background consent)
--   * trips                    (live trip status)
--   * trip_events              (check-in / check-out confirmation)
--   * trusted_contacts         (emergency contacts)
--   * reports                  (safety / incident reporting)
--   * parent approval columns on requests
--   * status column on rides
--
-- Run this in the Supabase SQL Editor.
-- ============================================================


-- ── NEW COLUMN ON RIDES: status ─────────────────────────────

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'rides' AND column_name = 'status'
  ) THEN
    ALTER TABLE rides ADD COLUMN status text DEFAULT 'active';
  END IF;
END $$;


-- ── NEW COLUMNS ON REQUESTS: parent approval ───────────────

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'requests' AND column_name = 'parent_approval_status'
  ) THEN
    ALTER TABLE requests ADD COLUMN parent_approval_status text DEFAULT 'not_required';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'requests' AND column_name = 'parent_approved_at'
  ) THEN
    ALTER TABLE requests ADD COLUMN parent_approved_at timestamptz;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_name = 'requests' AND column_name = 'rider_count'
  ) THEN
    ALTER TABLE requests ADD COLUMN rider_count int DEFAULT 1;
  END IF;
END $$;


-- ── DRIVER VERIFICATIONS ────────────────────────────────────

CREATE TABLE IF NOT EXISTS driver_verifications (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE NOT NULL,
  full_legal_name text DEFAULT '',
  license_number text DEFAULT '',
  license_state text DEFAULT '',
  license_expiry date,
  insurance_provider text DEFAULT '',
  insurance_policy_number text DEFAULT '',
  insurance_expiry date,
  vehicle_make_model text DEFAULT '',
  vehicle_plate text DEFAULT '',
  background_consent boolean DEFAULT false,
  status text DEFAULT 'pending',
  admin_note text DEFAULT '',
  verified_at timestamptz,
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now(),
  UNIQUE (user_id)
);

ALTER TABLE driver_verifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "driver_verifications_select_own" ON driver_verifications;
CREATE POLICY "driver_verifications_select_own"
  ON driver_verifications FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "driver_verifications_insert_own" ON driver_verifications;
CREATE POLICY "driver_verifications_insert_own"
  ON driver_verifications FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "driver_verifications_update_own" ON driver_verifications;
CREATE POLICY "driver_verifications_update_own"
  ON driver_verifications FOR UPDATE
  USING (auth.uid() = user_id);


-- ── TRIPS (LIVE STATUS) ─────────────────────────────────────

CREATE TABLE IF NOT EXISTS trips (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  ride_id uuid REFERENCES rides(id) ON DELETE CASCADE,
  driver_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  status text DEFAULT 'scheduled',
  started_at timestamptz,
  arrived_at timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  notes text DEFAULT '',
  created_at timestamptz DEFAULT now(),
  UNIQUE (ride_id)
);

ALTER TABLE trips ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "trips_select_public" ON trips;
CREATE POLICY "trips_select_public"
  ON trips FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "trips_insert_driver" ON trips;
CREATE POLICY "trips_insert_driver"
  ON trips FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = driver_id);

DROP POLICY IF EXISTS "trips_update_driver" ON trips;
CREATE POLICY "trips_update_driver"
  ON trips FOR UPDATE
  USING (auth.uid() = driver_id);


-- ── TRIP EVENTS (CHECK-IN / CHECK-OUT) ──────────────────────

CREATE TABLE IF NOT EXISTS trip_events (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  trip_id uuid REFERENCES trips(id) ON DELETE CASCADE NOT NULL,
  user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  participant_name text DEFAULT '',
  event_type text NOT NULL,
  event_stage text NOT NULL,
  location text DEFAULT '',
  created_at timestamptz DEFAULT now()
);

ALTER TABLE trip_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "trip_events_select_participants" ON trip_events;
CREATE POLICY "trip_events_select_participants"
  ON trip_events FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM trips
      WHERE trips.id = trip_events.trip_id
        AND (trips.driver_id = auth.uid())
    )
    OR EXISTS (
      SELECT 1 FROM trips
      JOIN requests ON requests.ride_id = trips.ride_id
      WHERE trips.id = trip_events.trip_id
        AND requests.rider_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "trip_events_insert_participants" ON trip_events;
CREATE POLICY "trip_events_insert_participants"
  ON trip_events FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM trips
      WHERE trips.id = trip_events.trip_id
        AND (trips.driver_id = auth.uid())
    )
    OR EXISTS (
      SELECT 1 FROM trips
      JOIN requests ON requests.ride_id = trips.ride_id
      WHERE trips.id = trip_events.trip_id
        AND requests.rider_id = auth.uid()
    )
  );


-- ── TRUSTED CONTACTS ────────────────────────────────────────

CREATE TABLE IF NOT EXISTS trusted_contacts (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id uuid REFERENCES auth.users(id) ON DELETE CASCADE NOT NULL,
  name text NOT NULL,
  phone text NOT NULL,
  relationship text DEFAULT '',
  created_at timestamptz DEFAULT now()
);

ALTER TABLE trusted_contacts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "trusted_contacts_select_own" ON trusted_contacts;
CREATE POLICY "trusted_contacts_select_own"
  ON trusted_contacts FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "trusted_contacts_insert_own" ON trusted_contacts;
CREATE POLICY "trusted_contacts_insert_own"
  ON trusted_contacts FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "trusted_contacts_delete_own" ON trusted_contacts;
CREATE POLICY "trusted_contacts_delete_own"
  ON trusted_contacts FOR DELETE
  USING (auth.uid() = user_id);


-- ── REPORTS ─────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS reports (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  reporter_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  reporter_name text DEFAULT '',
  subject_id uuid,
  subject_name text DEFAULT '',
  ride_id uuid,
  category text NOT NULL,
  description text NOT NULL,
  status text DEFAULT 'open',
  created_at timestamptz DEFAULT now()
);

ALTER TABLE reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "reports_select_own" ON reports;
CREATE POLICY "reports_select_own"
  ON reports FOR SELECT
  USING (auth.uid() = reporter_id);

DROP POLICY IF EXISTS "reports_insert_own" ON reports;
CREATE POLICY "reports_insert_own"
  ON reports FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = reporter_id);


-- ── RLS: allow rider to approve their own request ──────────

DROP POLICY IF EXISTS "requests_update_rider_approval" ON requests;
CREATE POLICY "requests_update_rider_approval"
  ON requests FOR UPDATE
  TO authenticated
  USING (auth.uid() = rider_id)
  WITH CHECK (
    auth.uid() = rider_id
    AND parent_approval_status IN ('approved', 'denied')
  );


-- ── REALTIME: trips ─────────────────────────────────────────

ALTER PUBLICATION supabase_realtime ADD TABLE trips;
ALTER PUBLICATION supabase_realtime ADD TABLE trip_events;
ALTER PUBLICATION supabase_realtime ADD TABLE reports;
