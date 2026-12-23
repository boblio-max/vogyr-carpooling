# Vogyr production security remediation

## Production migrations

The production database records the following migrations:
- `010_security_hardening`
- `011_club_staff_ids`
- `012_admin_claim_and_role_hardening`
- `013_verified_guardian_parent_approval`
- `014_guardian_reassignment_and_admin_claim_fix`
- `015_adult_verified_driver_eligibility`
- `016_guardian_unlink_result`

Migration 009 is present in the repository and its resulting policies, private helpers, triggers, RPC wrappers, grants, and RLS state were verified in production. Its own version is absent from the migration ledger; later production migrations identify themselves as additive on top of 009. Do not rerun 009 over the additive hardening migrations.

## Credentials

The historical administrator password and invitation code are considered compromised. Production checks found no Auth account currently matching the exposed password. The old invite code is no longer configured; a 64-character replacement is stored in `admin_settings` and is not committed here. Do not print or log it.

The connected Supabase tools do not expose an Auth password-reset operation or Vercel environment-variable management. Confirm administrator password resets and any external password reuse directly with the account owners. Never put replacements in source, chat, or frontend configuration.

## Authentication

A database trigger blocks public Auth user creation unless the internal signup-approval setting is enabled. The Auth dashboard email-confirmation setting could not be read through the available integration and requires manual confirmation. Leaked-password protection is currently reported disabled by the Supabase security advisor and must be enabled in Auth settings.

## Family data

RLS is enabled on every public table. User profile email/address rows are visible only to the account owner, administrators, and assigned club staff. Player rosters/emergency contacts are visible only to the account owner, administrators, and assigned club staff. Ride visibility is club-scoped or participant-scoped. Club assignment is database-locked.

The `player_guardians` table intentionally has RLS enabled and no client policies. Club staff establish verified links through `Vogyr.linkGuardian(playerUserId, guardianUserId)`; revocation uses `Vogyr.unlinkGuardian(...)`. The relationship must be checked against source documents/off-platform consent before staff creates it.

## Parent approval

Student requests are forced to pending. Only a verified linked guardian can approve or deny. Direct client writes to approval fields are blocked. Reassignment resets approval. Denial is terminal for that request, and the trip-start trigger blocks denied or pending requests. Revoking a guardian relationship resets that guardian's approval before a trip starts.

## Driver eligibility

Driver role assignment and ride creation require age 18+ plus administrator-verified date of birth, licence, and insurance. Existing unverified driver accounts were demoted and their active ride was cancelled; no pending/accepted requests were attached to that ride.

## Evidence and logs

The database contains a pre-010 evidence snapshot of policies, functions, Auth users, and sessions. Supabase Auth audit logs showed token refresh/revocation events and two failed admin-user deletion requests (HTTP 500); the deletion attempts did not remove the account. Confirm the legitimacy of those administrative actions with the account owner.

## Manual actions still required

1. Confirm administrator password resets with both administrators and review external password reuse.
2. Verify the Auth email-confirmation setting in the Supabase dashboard.
3. Enable leaked-password protection.
4. Confirm the identity and purpose of the recent token revocation and failed admin deletion events.
5. Complete a staff-facing guardian-link workflow and verify each relationship before using parent approval in production.
6. Confirm applicable licensing, insurance, safeguarding, and legal requirements.
7. Do not merge or deploy until preview and end-to-end browser testing passes.
