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
-- Option B: Claim via app (no SQL needed, after migration 007)
--   1. Run scripts/migrations/007_admin_bootstrap.sql first.
--   2. Log in, visit /admin-setup.html
--   3. Enter invite code: VOGYR_ADMIN_2026
--   4. On success you're redirected to /academy.html
--
-- Option C: Bootstrap first user automatically
--   After 007, if NO admin exists, ANY authenticated user can call
--   vogyr_claim_admin('anything') and will be promoted. Use this
--   to bootstrap the very first admin, then change the code in 007
--   and re-run if you want to rotate it.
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
