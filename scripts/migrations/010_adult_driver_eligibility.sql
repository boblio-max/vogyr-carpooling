-- Migration 010: Adults-only driver eligibility; depends on migration 009.
-- Review production impact before applying: active rides for existing driver
-- accounts are cancelled, their verification is reset, and their role becomes rider.
ALTER TABLE public.driver_verifications ADD COLUMN IF NOT EXISTS date_of_birth date;

UPDATE public.rides r SET status = 'cancelled'
WHERE r.status = 'active'
AND EXISTS (SELECT 1 FROM public.users u WHERE u.id=r.driver_id AND u.role='driver');

UPDATE public.driver_verifications dv SET status='pending', verified_at=NULL, updated_at=now()
WHERE EXISTS (SELECT 1 FROM public.users u WHERE u.id=dv.user_id AND u.role='driver');

UPDATE public.users SET role='rider' WHERE role='driver';

CREATE OR REPLACE FUNCTION private.vogyr_guard_driver_role()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF NEW.role='driver' THEN
    IF auth.uid() IS NOT NULL AND NOT private.vogyr_is_admin(auth.uid()) THEN
      RAISE EXCEPTION 'Only an administrator may grant driver privileges';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.driver_verifications dv
      WHERE dv.user_id=NEW.id
        AND dv.date_of_birth IS NOT NULL
        AND dv.date_of_birth <= (CURRENT_DATE - INTERVAL '18 years')::date
        AND dv.status='verified'
    ) THEN
      RAISE EXCEPTION 'Driver privileges require verified age 18+ and approved licence and insurance';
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

CREATE OR REPLACE FUNCTION private.vogyr_is_eligible_driver(p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
 SELECT p_user_id IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.users u
   JOIN public.driver_verifications dv ON dv.user_id=u.id
   WHERE u.id=p_user_id AND u.role='driver'
     AND dv.date_of_birth IS NOT NULL
     AND dv.date_of_birth <= (CURRENT_DATE - INTERVAL '18 years')::date
     AND dv.status='verified'
 )
$$;
REVOKE ALL ON FUNCTION private.vogyr_is_eligible_driver(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.vogyr_guard_adult_ride()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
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
REVOKE ALL ON FUNCTION private.vogyr_guard_adult_ride() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_vogyr_guard_adult_ride ON public.rides;
CREATE TRIGGER trg_vogyr_guard_adult_ride
BEFORE INSERT ON public.rides
FOR EACH ROW EXECUTE FUNCTION private.vogyr_guard_adult_ride();

CREATE OR REPLACE FUNCTION private.vogyr_validate_driver_dob()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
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

CREATE OR REPLACE FUNCTION public.vogyr_can_offer_ride()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT private.vogyr_is_eligible_driver(auth.uid()) $$;
REVOKE ALL ON FUNCTION public.vogyr_can_offer_ride() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vogyr_can_offer_ride() TO authenticated;
