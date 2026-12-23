-- Migration 013: verified guardian relationships and server-enforced parent approval.
-- No client can directly set approval fields. Club staff must verify and link
-- the parent/guardian account to the student's player account.

CREATE TABLE IF NOT EXISTS public.player_guardians (
  player_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  guardian_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  verified_at timestamptz NOT NULL DEFAULT now(),
  verified_by uuid NOT NULL REFERENCES auth.users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (player_user_id, guardian_user_id),
  CONSTRAINT player_guardians_no_self_link CHECK (player_user_id <> guardian_user_id)
);

ALTER TABLE public.player_guardians ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.player_guardians FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.player_guardians TO service_role;

ALTER TABLE public.requests
  ADD COLUMN IF NOT EXISTS parent_approved_by uuid REFERENCES auth.users(id);

CREATE INDEX IF NOT EXISTS player_guardians_guardian_idx
  ON public.player_guardians (guardian_user_id, player_user_id);

CREATE OR REPLACE FUNCTION private.vogyr_link_guardian(
  p_player_user_id uuid,
  p_guardian_user_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  player_club text;
  player_role text;
  guardian_club text;
  guardian_role text;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT u.club, u.role INTO player_club, player_role
    FROM public.users u WHERE u.id = p_player_user_id;
  IF NOT FOUND OR player_role <> 'rider' THEN
    RAISE EXCEPTION 'Student account not found';
  END IF;

  SELECT u.club, u.role INTO guardian_club, guardian_role
    FROM public.users u WHERE u.id = p_guardian_user_id;
  IF NOT FOUND OR guardian_role <> 'parent' THEN
    RAISE EXCEPTION 'Guardian must have a parent account';
  END IF;

  IF player_club IS NULL OR player_club = ''
     OR guardian_club IS DISTINCT FROM player_club THEN
    RAISE EXCEPTION 'Student and guardian must belong to the same approved club';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.players p
    WHERE p.user_id = p_player_user_id AND p.club = player_club
  ) THEN
    RAISE EXCEPTION 'Student must be present on the club roster before guardian linking';
  END IF;

  IF NOT private.vogyr_is_admin(caller)
     AND NOT private.vogyr_is_staff_of_club(caller, player_club) THEN
    RAISE EXCEPTION 'Only club staff can verify a guardian relationship';
  END IF;

  INSERT INTO public.player_guardians
    (player_user_id, guardian_user_id, verified_at, verified_by)
  VALUES (p_player_user_id, p_guardian_user_id, now(), caller)
  ON CONFLICT (player_user_id, guardian_user_id)
  DO UPDATE SET verified_at = now(), verified_by = caller;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION private.vogyr_unlink_guardian(
  p_player_user_id uuid,
  p_guardian_user_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  player_club text;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT u.club INTO player_club
    FROM public.users u
   WHERE u.id = p_player_user_id AND u.role = 'rider';
  IF NOT FOUND THEN RETURN false; END IF;

  IF NOT private.vogyr_is_admin(caller)
     AND NOT private.vogyr_is_staff_of_club(caller, player_club) THEN
    RAISE EXCEPTION 'Only club staff can remove a guardian relationship';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.requests r
      JOIN public.trips t ON t.ride_id = r.ride_id
     WHERE r.rider_id = p_player_user_id
       AND r.parent_approved_by = p_guardian_user_id
       AND r.status = 'accepted'
       AND r.parent_approval_status = 'approved'
       AND t.status <> 'scheduled'
  ) THEN
    RAISE EXCEPTION 'Cannot revoke a guardian link after a trip has started';
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);

  DELETE FROM public.player_guardians
   WHERE player_user_id = p_player_user_id
     AND guardian_user_id = p_guardian_user_id;

  -- Approval by the removed guardian is revoked for any not-yet-started trip.
  UPDATE public.requests r
     SET parent_approval_status = 'pending',
         parent_approved_at = NULL,
         parent_approved_by = NULL
   WHERE r.rider_id = p_player_user_id
     AND r.parent_approved_by = p_guardian_user_id
     AND r.status = 'accepted'
     AND r.parent_approval_status = 'approved';

  PERFORM set_config('vogyr.internal', '', true);
  RETURN FOUND;
END;
$$;

CREATE OR REPLACE FUNCTION public.vogyr_link_guardian(
  p_player_user_id uuid,
  p_guardian_user_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$ SELECT private.vogyr_link_guardian(p_player_user_id, p_guardian_user_id) $$;

CREATE OR REPLACE FUNCTION public.vogyr_unlink_guardian(
  p_player_user_id uuid,
  p_guardian_user_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$ SELECT private.vogyr_unlink_guardian(p_player_user_id, p_guardian_user_id) $$;

REVOKE ALL ON FUNCTION private.vogyr_link_guardian(uuid,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.vogyr_unlink_guardian(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.vogyr_link_guardian(uuid,uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.vogyr_unlink_guardian(uuid,uuid) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.vogyr_link_guardian(uuid,uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.vogyr_unlink_guardian(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vogyr_link_guardian(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.vogyr_unlink_guardian(uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION private.vogyr_requests_harden()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  rider_role text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF private.vogyr_is_client()
       AND NOT private.vogyr_is_admin(auth.uid())
       AND NOT EXISTS (
         SELECT 1 FROM public.rides rd
          WHERE rd.id = NEW.ride_id
            AND private.vogyr_can_see_club(auth.uid(), rd.club)
       ) THEN
      RAISE EXCEPTION 'Ride not found';
    END IF;

    IF private.vogyr_is_client()
       AND NOT private.vogyr_is_admin(auth.uid()) THEN
      SELECT u.role INTO rider_role FROM public.users u WHERE u.id = auth.uid();
      NEW.parent_approval_status :=
        CASE WHEN rider_role = 'parent' THEN 'not_required' ELSE 'pending' END;
      NEW.parent_approved_at := NULL;
      NEW.parent_approved_by := NULL;
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.ride_id IS DISTINCT FROM OLD.ride_id
     OR NEW.driver_id IS DISTINCT FROM OLD.driver_id THEN
    SELECT u.role INTO rider_role FROM public.users u WHERE u.id = OLD.rider_id;
    NEW.parent_approval_status :=
      CASE WHEN rider_role = 'parent' THEN 'not_required' ELSE 'pending' END;
    NEW.parent_approved_at := NULL;
    NEW.parent_approved_by := NULL;
  END IF;

  IF NEW.status = 'accepted'
     AND (OLD.status IS DISTINCT FROM 'accepted'
          OR NEW.ride_id IS DISTINCT FROM OLD.ride_id)
     AND EXISTS (
       SELECT 1 FROM public.trips t
        WHERE t.ride_id = NEW.ride_id AND t.status <> 'scheduled'
     ) THEN
    RAISE EXCEPTION 'Trip has already started or finished';
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION private.vogyr_block_parent_approval_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF current_setting('vogyr.internal', true) = 'on' OR auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  -- Approval state is writable only through the guardian-authorized RPC.
  NEW.parent_approval_status := OLD.parent_approval_status;
  NEW.parent_approved_at := OLD.parent_approved_at;
  NEW.parent_approved_by := OLD.parent_approved_by;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_block_parent_approval_write() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_zz_block_parent_approval_write ON public.requests;
CREATE TRIGGER trg_zz_block_parent_approval_write
BEFORE UPDATE ON public.requests
FOR EACH ROW EXECUTE FUNCTION private.vogyr_block_parent_approval_write();

CREATE OR REPLACE FUNCTION private.vogyr_parent_approval(
  req_id uuid,
  approved boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  r public.requests%ROWTYPE;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT * INTO r FROM public.requests WHERE id = req_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Request not found');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.player_guardians g
     WHERE g.player_user_id = r.rider_id
       AND g.guardian_user_id = caller
       AND g.verified_at IS NOT NULL
  ) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Only a verified linked parent or guardian can approve this request');
  END IF;

  IF r.status <> 'accepted' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Driver must accept first');
  END IF;

  IF r.parent_approval_status = 'denied' AND approved THEN
    RETURN jsonb_build_object('ok', false, 'error', 'A denied request cannot be re-approved; submit a new ride request');
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.trips t
     WHERE t.ride_id = r.ride_id AND t.status <> 'scheduled'
  ) THEN
    RETURN jsonb_build_object('ok', false, 'error', 'Approval cannot change after a trip has started');
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.requests
     SET parent_approval_status = CASE WHEN approved THEN 'approved' ELSE 'denied' END,
         parent_approved_at = CASE WHEN approved THEN now() ELSE NULL END,
         parent_approved_by = CASE WHEN approved THEN caller ELSE NULL END
   WHERE id = req_id;
  PERFORM set_config('vogyr.internal', '', true);

  PERFORM private.vogyr_notify_internal(r.driver_id,
    CASE WHEN approved THEN 'parent_approved' ELSE 'parent_denied' END,
    CASE WHEN approved THEN 'A verified parent or guardian approved this ride.' ELSE 'A parent or guardian denied this ride.' END,
    req_id);

  RETURN jsonb_build_object('ok', true);
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_parent_approval(uuid,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.vogyr_parent_approval(uuid,boolean) TO authenticated, service_role;

