-- Migration 016: report guardian unlink result accurately.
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
  deleted_count integer := 0;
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
  GET DIAGNOSTICS deleted_count = ROW_COUNT;

  UPDATE public.requests r
     SET parent_approval_status = 'pending',
         parent_approved_at = NULL,
         parent_approved_by = NULL
   WHERE r.rider_id = p_player_user_id
     AND r.parent_approved_by = p_guardian_user_id
     AND r.status = 'accepted'
     AND r.parent_approval_status = 'approved';

  PERFORM set_config('vogyr.internal', '', true);
  RETURN deleted_count > 0;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_unlink_guardian(uuid,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.vogyr_unlink_guardian(uuid,uuid) TO authenticated, service_role;

