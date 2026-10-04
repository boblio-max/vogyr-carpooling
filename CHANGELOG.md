# Vogyr Changelog

All notable changes to this project are documented here. Dates are in YYYY-MM-DD.

## [Unreleased]

### Security — audit remediation (2026-10-04)

- **Anonymous ride PII closed.** Dropped `rides_select_public` / `trips_select_public`
  (`USING (true)`) — `scripts/migrations/008_harden_security.sql` recreates them as
  `TO authenticated` only. Unauthenticated callers with the public anon key can no
  longer dump driver name/phone, pickup, destination, date/time, vehicle, club, avatar.
- **Admin secrets removed from public JS.** `signup.html` no longer contains
  `VogyrAdmin2026!` / `VOGYR_ADMIN_2026`, `?admin=1` / `#admin` / `?invite=` backdoors,
  or auto-promotion via special password. Signup roles are whitelisted to
  parent/rider/driver in `app.js register()`; admin/coach promotion requires
  `setUserRole` (admin-only) or `claimAdmin` RPC. `admin-setup.html` no longer
  displays the default code. `claimAdmin` error no longer leaks the expected code.
- **Server-side authorization.** New SECURITY DEFINER RPCs (all `REVOKE FROM anon`,
  `GRANT TO authenticated`): `vogyr_accept_request`, `vogyr_decline_request`,
  `vogyr_parent_approval`, `vogyr_cancel_ride`, `vogyr_trip_transition`,
  `vogyr_notify`, `vogyr_set_user_role`. Frontend calls RPC first, falls back to
  legacy direct writes for pre-008 installs. `updateProfile` strips `admin`/`coach`
  escalation and `id`/`email` tampering client-side; RLS `users_update_own`
  `WITH CHECK (role IN (parent,rider,driver) OR admin)` enforces it in DB.
- **Self-verify / self-escalation blocked.** `driver_verifications` trigger
  `vogyr_force_reverify` resets non-admin status to `pending`; `user_trust_scores`
  trigger `vogyr_protect_trust_scores` freezes score/level/admin flags for non-admins.
- **Invite code server-side + rotation.** New `admin_settings` table (RLS deny-all,
  SECURITY DEFINER only). `vogyr_claim_admin` now reads the expected code from
  settings instead of a hardcoded constant; open bootstrap works once (no admin +
  no code set), then a matching code is always required. Rotate with
  `SELECT public.vogyr_set_admin_code('<32+ random chars>')` — never commit the code.
- **Run:** apply `scripts/migrations/008_harden_security.sql` in Supabase SQL Editor,
  then rotate the admin code and the Supabase anon key if it was ever committed.
  `scripts/make-admin.mjs` and `scripts/seed-admin.sql` updated (no default code,
  `--invite-code` required). Migration `007` marked superseded.

### Added — Coach Dashboard & Academy Management

- **Coach Dashboard (`coach.html`)**. Staff-only overview: 7 stat cards, today's practice panel, attendance doughnut + weekly bar charts (Chart.js), and real-time notifications/requests/attendance/practices. Non-staff are redirected to `dashboard.html`.
- **Practice management (`practice.html`)**. Schedule practices (date, time, location, team), view today's expected/confirmed/waiting/absent/driver/pending summary with an estimated attendance % bar, toggle per-player attendance (Yes/No/Pending), export `.ics` for the practice, and set the attendance-alert threshold.
- **Team roster (`roster.html`)**. Searchable, filterable roster with player, attendance, assigned ride, assigned driver, emergency contact, and parent columns. Add/edit/remove players; linked to attendance and ride data via `getRosterView`.
- **Ride management (`rides.html`)**. Active requests table (rider, destination, date/time, driver, status) with Reassign and Cancel actions plus a Ride History tab. Reassign moves an accepted/pending request to another available ride with atomic seat handling.
- **Statistics (`analytics.html`)**. Attendance by week and by month (bar charts), ride completion doughnut, average volunteer drivers per practice, total rides coordinated, and a most-active-drivers leaderboard.
- **Academy admin (`academy.html`)**. Admin-only page for club settings (name + attendance-alert threshold via `academy_settings`) and role management (`getCoaches` / `setUserRole`). Non-admins are redirected.
- **Player RSVP widget** on `dashboard.html`. Members linked to a player on the roster see today's practice with Yes / No / Maybe buttons (`setMyAttendance`). Staff see the Coach Tools sidebar section (Coach Dashboard, Today's Practice, Team Roster, Ride Management, Statistics, and Academy for admins).
- **Ride-flow ↔ attendance sync.** `requestRide` records a pending attendance entry and notifies coaches ("ride needed"); `acceptRequest` marks the player attending; `declineRequest` reverts to pending; `cancelTrip` notifies coaches of a driver cancellation. Existing driver decisions are never overridden.
- **Coach alerts.** `_maybeSendAttendanceAlert` notifies coaches when confirmed attendance drops below the configured threshold; **calendar sync** extended with practice `.ics` exports.
- **New migration** `scripts/migrations/004_academy_management.sql` — creates `players`, `practices`, `attendance`, `academy_settings`, adds coach/admin read+update RLS on `requests` and `rides` within a club, staff+self policies for the new tables, and Realtime publications. Run in the Supabase SQL editor.
- **New pages/styles**: `coach.html`, `practice.html`, `roster.html`, `rides.html`, `analytics.html`, `academy.html`, and `academy.css` (staff action cards, attendance summary, status badges, attendance switch, charts grid, driver leaderboard, coach rows, reassign modal).

### Added — Youth-Safety Feature Set

- **Parent approval for rides.** Requests for minors are flagged (`parent_approval_status`), the requesting parent must consent in the request modal, and the driver's acceptance is only finalized after the parent approves the specific driver on the Matches page. Drivers cannot start a trip until approval is recorded.
- **Driver verification.** New `driver_verifications` table stores license, insurance, vehicle, and background-consent details. Settings page has a full verification form with status banner (pending / verified / needs correction). Verified drivers get a "✓ Verified Driver" chip across search results, previews, and the dashboard.
- **Live trip status.** New `trips` table tracks scheduled → en route → arrived → completed / cancelled. Drivers control status from a Live Trip modal; the dashboard shows an "Live Trips" panel that updates in real time via Supabase Realtime.
- **Check-in / check-out confirmation.** New `trip_events` table records who checked in/out at pickup/dropoff. Drivers and parents both confirm, building an auditable log shown inside the Live Trip modal.
- **Trusted contacts.** New `trusted_contacts` table + management UI in Settings (add / remove emergency contacts).
- **Report system.** New `reports` table + report modal on search results and matches. Categories cover unsafe driving, inappropriate behavior, no-show, vehicle issues, and more.
- **Route optimization.** Nearest-neighbor pickup ordering for multiple players, with a "Open Optimized Route in Google Maps" directions link (multi-waypoint, no API key required).
- **AI ride matching improvements.** Smart matches now exclude already-requested rides more reliably and surface verified drivers; results show verification state.
- **Google Maps integration.** Key-free Google Maps directions/search links everywhere; optional `GOOGLE_MAPS_API_KEY` in `config.template.js` enables an embedded map in the Live Trip modal.
- **Weather alerts.** Uses the free Open-Meteo API (no key) to surface weather advisories for a ride's destination + date on the offer form, Live Trip modal, and search.
- **Calendar sync.** "Add to Calendar" buttons on Matches download a `.ics` file for accepted rides.
- **New migration** `scripts/migrations/003_safety_features.sql` (run in Supabase SQL editor) — creates the new tables, adds `rides.status` and the parent-approval columns on `requests`, enables RLS + Realtime.
- **Bug fix (`dashboard.html`)**: missing `</script>` tag before the Vercel analytics snippet (pre-existing) is now closed.

### Security
- **Removed hardcoded Supabase anon key** from `supabase.js`. The key was previously committed in plaintext and must be considered compromised — rotate it in the Supabase dashboard (Settings → API → Roll anon key).
- **New config pattern**: Supabase credentials now live in `config.js` (loaded before `supabase.js`) via `window.__VOGYR_CONFIG__`. `config.js` must be added to `.gitignore`. `config.template.js` is the safe placeholder that ships with the repo.

### Bug Fixes
- **`app.js`**
  - `findSmartMatches` no longer hardcodes `'batting lanes'` — it uses the user's own club, and only filters out rides with **pending** requests (previously any prior request, including declined, would hide the ride forever).
  - `acceptRequest` now uses a conditional atomic update (`where seats_available = expected`) to prevent two drivers from concurrently over-accepting. Adds caller-is-driver check, and rolls back the seat decrement if the status update fails.
  - `requestRide` blocks users from requesting a seat on their own ride.
  - `register` now returns `requiresEmailConfirmation` so the UI can route correctly when email confirmation is enabled in Supabase.
  - Added `getMessages`, `sendMessage`, `subscribeToMessages`, `unsubscribeFromMessages` (see Messaging below).
- **`signup.html`**
  - Renamed local `confirm` variable to `confirmPass` — it was shadowing `window.confirm` and broke the logout confirmation.
  - Enforced 8-character minimum password via `minlength` and JS guard.
- **`login.html`** — loads `config.js` ahead of `supabase.js`.
- **`welcome.html`** — loads `config.js` ahead of `supabase.js`.
- **`find-ride.html`**
  - Null-safe `driver_name.split(' ')[0]` in the match-request modal (no more TypeError if the cached ride has no driver name).
  - Inline `onclick="openRequestModal('${id}', '${pickup}')"` replaced with `data-*` attributes + delegated `addEventListener`.
  - Loads `config.js` ahead of `supabase.js`.
- **`offer-ride.html`**
  - Club dropdown expanded to the full list (matches `settings.html`); prefill is now skipped silently when the user's club isn't in the list rather than submitting an empty value.
  - Removed redundant `input` listener on `<select>` elements (kept `change`).
  - Loads `config.js` ahead of `supabase.js`.
- **`matches.html`**
  - Driving-matches view now calls `getAllRequests()` fresh on each render (was using a stale module-level cache).
  - Driving-matches filter now only includes `pending` and `accepted` requests (was showing declined requests as if active).
  - All inline `onclick` action handlers replaced with delegated listeners.
  - Loads `config.js` ahead of `supabase.js`.
- **`settings.html`** — loads `config.js` ahead of `supabase.js`.
- **`dashboard.html`**
  - Replaced hardcoded "3 active carpool requests" with dynamic count.
  - "Total Matches" stat renamed to "Confirmed Matches" and now counts only `status='accepted'` requests on both sides (rider + driver), not derived from `seats_available < seats`.
  - Inline `onclick` Accept/Decline handlers replaced with delegated listeners.
  - Loads `config.js` ahead of `supabase.js`.
- **`setup.html`**
  - Submit handler now guards against `currentUser === null` and redirects to login.
  - Added a capture-phase listener that blocks form submission until the auth check resolves.
  - Loads `config.js` ahead of `supabase.js`.
- **`index.html`**, **`about.html`** — load `config.js` ahead of `supabase.js`.

### Added
- **`config.template.js`** — placeholder file with fake values, safe to commit; documents how to set up `config.js` locally.
- **`config.js`** — local-only file with real credentials (gitignored).
- **Messaging** — chat between matched users is now real-time via Supabase. New `messages` table, RLS-protected so only participants on a request can read/write. See "Setup" below for the required SQL.

### Changed
- **Mock chat removed.** The auto-injected scripted conversation (`chatScript`) and the fake "Sounds perfect! 👍 See you tomorrow." auto-reply are gone. The misleading "🔒 End-to-end encrypted" banner is replaced with "🔒 Direct coordination thread".
- **Input event handling**: `onkeypress` upgraded to `onkeydown` for the chat input; Enter sends without submitting a (non-existent) form.
- **`sendMockChatMessage` → `sendChatMessage`**: optimistic UI removed; on success the realtime channel renders the bubble, on failure the typed text is restored.

### Required Setup (one-time, for messaging)
Run this in the Supabase SQL editor before using the chat:

```sql
create table messages (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references requests(id) on delete cascade,
  sender_id uuid not null references auth.users(id),
  body text not null,
  created_at timestamptz not null default now()
);
create index messages_request_idx on messages (request_id, created_at);
alter table messages enable row level security;

create policy "participants can read" on messages
  for select using (
    exists (select 1 from requests r
            where r.id = messages.request_id
            and (r.rider_id = auth.uid() or r.driver_id = auth.uid()))
  );

create policy "participants can insert" on messages
  for insert with check (
    sender_id = auth.uid()
    and exists (select 1 from requests r
                where r.id = request_id
                and (r.rider_id = auth.uid() or r.driver_id = auth.uid()))
  );

alter publication supabase_realtime add table messages;
```

## [1.0.0] - 2026-06-29

### Production-Ready Polish

- **`animations.js`** — Fixed `ReferenceError: closeToast used before initialization` by hoisting the toast removal function. Replaced `window.confirm` with a custom modal confirm dialog (async, Promise-based) for consistent cross-browser UX. All callers updated to `await VogyrFx.confirm(...)`.
- **Mobile hamburger menu** — Landing pages (`index.html`, `about.html`) now have a hamburger toggle button on mobile. Opens a full-screen overlay nav. Body scroll is locked when menu is open.
- **`supabase.js`** — Config validation now checks for placeholder values (`YOUR-PROJECT`, `YOUR-ANON`). Shows a styled full-screen error page with setup instructions instead of failing silently.
- **`idle-animations.js`** — Replaced deprecated `keypress` event with `keydown`.
- **Favicon** — Inline SVG favicon (blue rounded square with white house icon) added to all 10 HTML pages.
- **SEO meta tags** — Every page now has `description`, `theme-color`, `og:title`, `og:description`, `og:type`, `og:url`, and `twitter:card` meta tags. Authenticated pages use `noindex,nofollow`.
- **`404.html`** — Custom 404 page with branded styling, navigation links, and responsive layout.
- **`_redirects`** — Netlify/Vercel-compatible redirects file (404 catch-all).
- **WhatsApp chat background** — Replaced external GitHub user-content image URL with an inline base64 data-URI to eliminate a potential broken-image dependency.
- **Lazy loading** — All testimonial and team profile images now use `loading="lazy"`.
- **Code formatting** — Fixed inconsistent indentation across `dashboard.html`, `find-ride.html`, `offer-ride.html`, `matches.html`, `settings.html`.
- **`config.js`** — Stripped verbose comments; kept as minimal placeholder.
- **Server config** — Added `_redirects` file for static hosting.

### Notes / Known Follow-ups
- The leaked anon key from before this release must be rotated. Old key is `dppbzkrtucubipjxkale`.
- RLS policies on `users`, `rides`, `requests`, `notifications` have not been reviewed. If you hit permission errors during testing, those are the next place to look.
- No automated test suite; verify the chat end-to-end with two browser sessions before shipping.