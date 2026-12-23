-- Migration 012: close legacy admin-claim and self-service role escalation paths.
-- Additive and reversible; no account or family records are deleted.

CREATE OR REPLACE FUNCTION private.vogyr_claim_admin(invite_code text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
  expected text;
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  -- Qualify the table column and use positional argument $1 to avoid the
  -- parameter/column ambiguity that broke the live claim RPC.
  SELECT s.invite_code
    INTO expected
    FROM public.admin_settings AS s
   WHERE s.id = 1;

  -- No empty-code bootstrap. A missing/empty code must never grant access.
  IF expected IS NULL OR expected = '' OR $1 IS NULL OR $1 <> expected THEN
    RETURN false;
  END IF;

  PERFORM set_config('vogyr.internal', 'on', true);
  UPDATE public.users
     SET role = 'admin'
   WHERE id = caller;
  PERFORM set_config('vogyr.internal', '', true);

  RETURN FOUND;
END;
$$;

REVOKE ALL ON FUNCTION private.vogyr_claim_admin(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.vogyr_claim_admin(text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.vogyr_handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_role text;
  v_name text;
  v_avatar text;
BEGIN
  -- Signup metadata is user-controlled. Never accept privileged driver roles
  -- or staff/admin roles from user_metadata.
  v_role := COALESCE(NEW.raw_user_meta_data->>'role', 'parent');
  IF v_role NOT IN ('parent', 'rider') THEN
    v_role := 'parent';
  END IF;

  v_name := COALESCE(
    NULLIF(NEW.raw_user_meta_data->>'full_name', ''),
    NULLIF(NEW.raw_user_meta_data->>'name', ''),
    NULLIF(split_part(COALESCE(NEW.email, ''), '@', 1), ''),
    'User'
  );
  v_avatar := COALESCE(
    NULLIF(NEW.raw_user_meta_data->>'avatar_url', ''),
    NULLIF(NEW.raw_user_meta_data->>'picture', ''),
    ''
  );

  INSERT INTO public.users (id, email, "fullName", role, avatar, phone, address, club, team)
  VALUES (NEW.id, COALESCE(NEW.email, ''), v_name, v_role, v_avatar, '', '', '', '')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.user_trust_scores (user_id, trust_level, trust_score, email_verified)
  VALUES (NEW.id, 'unverified', 20, (NEW.email IS NOT NULL AND NEW.email <> ''))
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION private.vogyr_guard_user_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF current_setting('vogyr.internal', true) = 'on'
     OR caller IS NULL
     OR private.vogyr_is_admin(caller) THEN
    RETURN NEW;
  END IF;

  NEW.id := OLD.id;
  NEW.email := OLD.email;

  -- Role assignment is an administrative operation, never self-service.
  IF NEW.role IS DISTINCT FROM OLD.role THEN
    RAISE EXCEPTION 'Only an administrator may change account roles';
  END IF;

  RETURN NEW;
END;
$$;

DROP POLICY IF EXISTS users_insert_own ON public.users;
CREATE POLICY users_insert_own
  ON public.users FOR INSERT TO authenticated
  WITH CHECK (
    id = auth.uid()
    AND (role IN ('parent', 'rider') OR private.vogyr_is_admin(auth.uid()))
  );

REVOKE ALL ON FUNCTION private.vogyr_handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.vogyr_guard_user_update() FROM PUBLIC, anon, authenticated;

