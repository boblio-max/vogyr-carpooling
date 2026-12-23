-- Migration 014: preserve guardian approval resets during staff reassignment
-- and return the actual result from the admin-claim update.

CREATE OR REPLACE FUNCTION private.vogyr_claim_admin(invite_code text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  expected text;
  updated boolean := false;
BEGIN
  IF caller IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT s.invite_code INTO expected
    FROM public.admin_settings AS s
   WHERE s.id = 1;

  IF expected IS NULL OR expected = '' OR $1 IS NULL OR $1 <> expected THEN
    RETURN false;
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.users SET role = 'admin' WHERE id = caller;
  updated := FOUND;
  PERFORM set_config('vogyr.internal', '', true);

  RETURN updated;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_claim_admin(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.vogyr_claim_admin(text) TO authenticated, service_role;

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

  -- The preceding requests_harden trigger is authoritative on reassignment:
  -- it resets a rider's approval to pending. Do not overwrite that reset.
  IF NEW.ride_id IS DISTINCT FROM OLD.ride_id
     OR NEW.driver_id IS DISTINCT FROM OLD.driver_id THEN
    RETURN NEW;
  END IF;

  -- All other approval-state changes must use the guardian-authorized RPC.
  NEW.parent_approval_status := OLD.parent_approval_status;
  NEW.parent_approved_at := OLD.parent_approved_at;
  NEW.parent_approved_by := OLD.parent_approved_by;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_block_parent_approval_write() FROM PUBLIC, anon, authenticated;

