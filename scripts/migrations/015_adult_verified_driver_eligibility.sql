-- Migration 015: adults-only verified driver eligibility.
-- Existing driver profiles without verified DOB/licence/insurance are demoted.
-- Active rides from ineligible drivers are cancelled. Before this migration,
-- production had one such active ride and no pending/accepted requests on it.

ALTER TABLE public.driver_verifications
  ADD COLUMN IF NOT EXISTS date_of_birth date;

CREATE OR REPLACE FUNCTION private.vogyr_is_eligible_driver(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p_user_id IS NOT NULL AND EXISTS (
    SELECT 1
      FROM public.users u
      JOIN public.driver_verifications dv ON dv.user_id = u.id
     WHERE u.id = p_user_id
       AND u.role = 'driver'
       AND dv.date_of_birth IS NOT NULL
       AND dv.date_of_birth <= (CURRENT_DATE - INTERVAL '18 years')::date
       AND dv.status = 'verified'
  )
$$;

REVOKE ALL ON FUNCTION private.vogyr_is_eligible_driver(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.vogyr_validate_driver_dob()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.date_of_birth IS NOT NULL AND NEW.date_of_birth > CURRENT_DATE THEN
    RAISE EXCEPTION 'Date of birth cannot be in the future';
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_validate_driver_dob() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_vogyr_validate_driver_dob ON public.driver_verifications;
CREATE TRIGGER trg_vogyr_validate_driver_dob
BEFORE INSERT OR UPDATE OF date_of_birth ON public.driver_verifications
FOR EACH ROW EXECUTE FUNCTION private.vogyr_validate_driver_dob();

CREATE OR REPLACE FUNCTION private.vogyr_guard_driver_role()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.role = 'driver' THEN
    IF auth.uid() IS NOT NULL AND NOT private.vogyr_is_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only an administrator may grant driver privileges';
    END IF;

    IF NOT EXISTS (
      SELECT 1
        FROM public.driver_verifications dv
       WHERE dv.user_id = NEW.id
         AND dv.date_of_birth IS NOT NULL
         AND dv.date_of_birth <= (CURRENT_DATE - INTERVAL '18 years')::date
         AND dv.status = 'verified'
    ) THEN
      RAISE EXCEPTION 'Driver privileges require verified age 18+ and administrator-approved licence and insurance';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_guard_driver_role() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_vogyr_guard_driver_role ON public.users;
CREATE TRIGGER trg_vogyr_guard_driver_role
BEFORE INSERT OR UPDATE OF role ON public.users
FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_driver_role();

CREATE OR REPLACE FUNCTION private.vogyr_require_verified_driver()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NEW.driver_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'A ride must be offered by its authenticated driver';
  END IF;

  IF NOT private.vogyr_is_eligible_driver(NEW.driver_id) THEN
    RAISE EXCEPTION 'Only an adult with administrator-approved driver verification may offer rides';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_require_verified_driver() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_zz_require_verified_driver ON public.rides;
CREATE TRIGGER trg_zz_require_verified_driver
BEFORE INSERT ON public.rides
FOR EACH ROW EXECUTE FUNCTION private.vogyr_require_verified_driver();

CREATE OR REPLACE FUNCTION private.vogyr_trip_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  ride_driver uuid;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF auth.uid() IS NOT NULL AND NEW.status IS DISTINCT FROM 'scheduled' THEN
      RAISE EXCEPTION 'Invalid trip status transition';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    IF auth.uid() IS NOT NULL AND NOT COALESCE(
         (OLD.status = 'scheduled' AND NEW.status IN ('en_route','cancelled'))
      OR (OLD.status = 'en_route' AND NEW.status IN ('arrived','cancelled'))
      OR (OLD.status = 'arrived' AND NEW.status IN ('completed','cancelled')), false
    ) THEN
      RAISE EXCEPTION 'Invalid trip status transition';
    END IF;

    IF NEW.status = 'en_route' THEN
      SELECT r.driver_id INTO ride_driver
        FROM public.rides r WHERE r.id = NEW.ride_id;
      IF NOT private.vogyr_is_eligible_driver(ride_driver) THEN
        RAISE EXCEPTION 'Trip cannot start: driver is not an adult with approved verification';
      END IF;

      IF EXISTS (
        SELECT 1 FROM public.requests r
         WHERE r.ride_id = NEW.ride_id
           AND r.status = 'accepted'
           AND COALESCE(r.parent_approval_status,'') NOT IN ('approved','not_required')
      ) THEN
        RAISE EXCEPTION 'Trip cannot start: a rider is missing parent approval';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_trip_gate() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.vogyr_can_offer_ride()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT private.vogyr_is_eligible_driver(auth.uid())
$$;

REVOKE ALL ON FUNCTION public.vogyr_can_offer_ride() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vogyr_can_offer_ride() TO authenticated;

-- Fail closed for existing accounts with no verified adult driver record.
UPDATE public.rides r
   SET status = 'cancelled'
 WHERE r.status = 'active'
   AND NOT private.vogyr_is_eligible_driver(r.driver_id);

UPDATE public.users u
   SET role = 'rider'
 WHERE u.role = 'driver'
   AND NOT private.vogyr_is_eligible_driver(u.id);

