# Vogyr — Trusted Carpooling for Youth Sports

Vogyr helps local sports groups, academies, and families safely coordinate trusted carpools for practice, matches, and all youth activities. Built by parents, for parents.

## Features

- **Smart Match**: Find or offer rides within your sports academy network, with verified-driver awareness
- **Youth-Safety Toolbox**: Parent approval for minors' rides, driver/license/insurance verification, live trip status, check-in/check-out logs, trusted contacts, and an in-app report system
- **Coach Dashboard & Academy Management**: Practice scheduling, team roster, attendance tracking (with coach alerts), ride coordination/reassignment, analytics, and role management for coaches/admins
- **Role‑based Access**: Parents, drivers, coaches, and riders each see a tailored dashboard
- **Real‑time Coordination**: Request rides, accept passengers, chat with matched commuters, and follow trips live via Supabase Realtime
- **Route Optimization**: Nearest-neighbor pickup ordering for multi-player rides with one-tap Google Maps directions
- **Weather Alerts**: Free Open-Meteo advisories for ride destinations and dates
- **Calendar Sync**: One-click `.ics` downloads for accepted rides and practice RSVPs
- **Supabase Backend**: Authentication, data persistence, and real‑time updates
- **Responsive Design**: Works on desktop, tablet, and mobile
- **Premium Animations**: Scroll‑triggered reveals, 3D card tilt, particle effects, and toast notifications

## Tech Stack

| Layer | Technology |
|---|---|
| Frontend | HTML5, CSS3, Vanilla JS |
| Backend | Supabase (Auth, Postgres, Realtime) |
| Maps | Google Maps links / embed (key-free) |
| Weather | Open-Meteo (key-free) |
| Animations | Intersection Observer, Canvas API, CSS keyframes |
| Styling | Custom CSS with glass‑morphism, CSS Grid, Flexbox |

## File Structure

```
Vogyr/
├── index.html          Landing page with hero, forms, carousel, footer
├── welcome.html        Splash screen for unauthenticated users
├── login.html          Log‑in form with email/password + Google/SMS placeholders
├── signup.html         Registration form with role selection
├── setup.html          Onboarding wizard (profile, preferences, avatar)
├── dashboard.html      Main user dashboard (stats, matches, live trips)
├── find-ride.html      Search and request rides (parent consent for minors)
├── offer-ride.html     Publish a ride offer with live preview + weather check
├── matches.html        Manage riding/driving matches, live trip modal, reports
├── settings.html       Profile, vehicle, driver verification, trusted contacts
├── coach.html          Coach Dashboard (staff-only): overview, charts, realtime
├── practice.html       Schedule practices + manage today's attendance (staff)
├── roster.html         Team roster with attendance, rides, emergency contacts
├── rides.html          Ride Management: reassign/cancel rides, history (staff)
├── analytics.html      Attendance trends, completion rate, driver leaderboard
├── academy.html        Academy settings + coach/role management (admin-only)
├── academy.css         Shared styling for the Coach Dashboard pages
├── about.html          About page with mission and team info
├── config.js           Local Supabase credentials (gitignored) — DO NOT COMMIT
├── config.template.js  Committed placeholder for config.js
├── styles.css          Global styles
├── dashboard.css       Dashboard‑specific styles (sidebar, cards, timeline)
├── app.js              Core platform logic (Supabase client, CRUD, matching, safety)
├── supabase.js         Supabase client configuration
├── animations.js       Visual FX: scroll animations, 3D tilt, particles, toast, loading overlay
├── idle-animations.js  Idle‑state detection (dims the page on inactivity)
├── scripts/
│   └── migrations/     SQL migrations to run in the Supabase SQL editor
└── logo.png            Application logo
```

## Getting Started

### Prerequisites

- A Supabase project (free tier works)
- The project's Supabase URL and anon key

### Setup

1. **Configure Supabase**
   Create `config.js` from `config.template.js` and set your project credentials:

   ```js
   window.__VOGYR_CONFIG__ = {
     SUPABASE_URL: 'https://your-project.supabase.co',
     SUPABASE_ANON_KEY: 'your-anon-key',
     // GOOGLE_MAPS_API_KEY: ''   // optional — enables embedded maps
   };
   ```

   `config.js` is gitignored — never commit it. The old practice of editing
   `supabase.js` directly was removed for security.

2. **Database Migrations**
   Run the migrations in `scripts/migrations/` in your Supabase SQL editor, in order:

   - `001_*` / `002_*` — core tables: `users`, `rides`, `requests`, `notifications`, `messages`
   - `003_safety_features.sql` — youth-safety schema: `driver_verifications`, `trips`,
     `trip_events`, `trusted_contacts`, `reports`, plus the parent-approval columns on
     `requests`, `rides.status`, RLS policies, and Realtime publications.
   - `004_academy_management.sql` — academy schema: `players`, `practices`, `attendance`,
     `academy_settings`, coach/admin RLS on `requests` and `rides`, plus Realtime
     publications for the new tables.

3. **Open the App**
   Serve the root directory with any static file server:

   ```bash
   npx serve .
   ```

   Or open `index.html` directly in a browser (some features require a server for Supabase).

## Usage

1. **Sign up** as a parent, rider, coach, or driver
2. **Complete your profile** — add your name, academy affiliation, and vehicle info (for drivers)
3. **Find a ride** — search by destination, date, and pickup location; mark minors' requests for parent approval
4. **Offer a ride** — publish available seats with route, vehicle, and weather check
5. **Manage matches** — accept or decline ride requests, chat, add rides to your calendar
6. **Start a trip** — drivers start/en-route/arrive/complete with check-in and check-out logs
7. **Verify yourself** — submit license/insurance/vehicle details in Settings to earn the Verified Driver chip
8. **Stay notified** — timeline on the dashboard shows all activity

## Browser Support

- Chrome / Edge (latest)
- Firefox (latest)
- Safari (latest)
- Mobile Safari / Chrome for Android
