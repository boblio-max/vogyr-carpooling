-- ============================================================
-- Seed / Promote Admin Account — run in Supabase SQL Editor
--
-- Option A: Promote an existing user (recommended)
--   1. Have the user sign up normally at /signup.html then
--      complete setup so their row appears in `users`.
--   2. Run this (replace email):
--
--       UPDATE users SET role = 'admin'
--       WHERE email = 'admin@vogyr.app';
--
--   3. That user logs out and logs back in — now sees Admin panel.
--
-- Option B: Claim via app (no SQL needed, after migration 008)
--   1. Run scripts/migrations/008_harden_security.sql first.
--   2. Log in, visit /admin-setup.html
--   3. Enter the secret invite code from the project owner
--      (never committed to git; rotate with vogyr_set_admin_code).
--   4. On success you're redirected to /academy.html
--
-- Option C: Bootstrap first user (fresh install only)
--   After 008, if NO admin exists AND no code has been set yet,
--   the first authenticated caller of vogyr_claim_admin() becomes
--   admin. Immediately set a real code afterwards:
--     SELECT public.vogyr_set_admin_code('REPLACE-WITH-32-RANDOM-CHARS');
--
-- Verify admin exists:
--   SELECT id, email, role, club FROM users WHERE role='admin';
-- ============================================================

-- Promote by email (edit before running):
UPDATE users SET role = 'admin'
WHERE email = 'admin@vogyr.app'
RETURNING id, email, role, club;

-- List all admins (verify):
-- SELECT id, email, "fullName", role, club, created_at
-- FROM users WHERE role = 'admin' ORDER BY created_at;
