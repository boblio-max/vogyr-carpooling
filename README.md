# Vogyr — Carpooling for Youth Sports

Vogyr helps sports academies and families coordinate carpools for practice, matches, and every youth activity in between: ride offers, ride matching, parent consent, coach dashboards, realtime trip chat, route ordering, weather checks, calendar export. (this is the current codebase — `CoDrive` is the older snapshot of the same app, ignore that one.)

## how it actually works

~20 pages, vanilla JS + Supabase, no frontend framework:
- riders: offer/find/match rides, parent consent flows, trip chat, `.ics` calendar export
- coaches: `coach.html` dashboard (roster, attendance, analytics), `practice.html`, `roster.html`, `analytics.html`
- realtime: Supabase Realtime channels for chat + trip updates; Postgres for everything persistent, Supabase Auth for login
- routes: key-free Google Maps links for directions + Open-Meteo for weather (no paid map API keys anywhere)
- `app.js` (~2450 lines) is the core logic, `supabase.js` the client, `api/` the edge functions, `package.json` only holds `@vercel/*` + AI SDK

## setup

1. create a Supabase project, copy creds into `config.template.js` → `config.js` (gitignored, never commit keys)
2. deploy on Vercel or open the pages directly
3. file map + table setup in the original docs — the schema follows the features 1:1

## stack

HTML5/CSS3/vanilla JS, Supabase (Auth/Postgres/Realtime), Open-Meteo, Vercel hosting. built by players, for sports families. includes a parent consent step for minors and rosters managed by coaches; clubs and drivers are not verified.
