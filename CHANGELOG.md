# CoDrive Changelog

All notable changes to this project are documented here. Dates are in YYYY-MM-DD.

## [Unreleased]

### Security
- **Removed hardcoded Supabase anon key** from `supabase.js`. The key was previously committed in plaintext and must be considered compromised — rotate it in the Supabase dashboard (Settings → API → Roll anon key).
- **New config pattern**: Supabase credentials now live in `config.js` (loaded before `supabase.js`) via `window.__CODRIVE_CONFIG__`. `config.js` must be added to `.gitignore`. `config.template.js` is the safe placeholder that ships with the repo.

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

- **`animations.js`** — Fixed `ReferenceError: closeToast used before initialization` by hoisting the toast removal function. Replaced `window.confirm` with a custom modal confirm dialog (async, Promise-based) for consistent cross-browser UX. All callers updated to `await CoDriveFx.confirm(...)`.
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