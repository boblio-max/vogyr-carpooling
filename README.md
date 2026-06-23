# CoDrive — Trusted Carpooling for Youth Sports

CoDrive helps local sports groups, academies, and families safely coordinate trusted carpools for practice, matches, and all youth activities. Built by parents, for parents.

## Features

- **Smart Match**: Find or offer rides within your sports academy network
- **Role‑based Access**: Parents, drivers, coaches, and riders each see a tailored dashboard
- **Real‑time Coordination**: Request rides, accept passengers, and chat with matched commuters
- **Supabase Backend**: Authentication, data persistence, and real‑time updates
- **Responsive Design**: Works on desktop, tablet, and mobile
- **Premium Animations**: Scroll‑triggered reveals, 3D card tilt, particle effects, and toast notifications

## Tech Stack

| Layer | Technology |
|---|---|
| Frontend | HTML5, CSS3, Vanilla JS |
| Backend | Supabase (Auth, Postgres) |
| Animations | Intersection Observer, Canvas API, CSS keyframes |
| Styling | Custom CSS with glass‑morphism, CSS Grid, Flexbox |

## File Structure

```
CoDrive/
├── index.html          Landing page with hero, forms, carousel, footer
├── welcome.html        Splash screen for unauthenticated users
├── login.html          Log‑in form with email/password + Google/SMS placeholders
├── signup.html         Registration form with role selection
├── setup.html          Onboarding wizard (profile, preferences, avatar)
├── dashboard.html      Main user dashboard (stats, matches, timeline)
├── find-ride.html      Search and request rides
├── offer-ride.html     Publish a ride offer with live preview
├── matches.html        Manage riding/driving matches with WhatsApp‑style chat
├── settings.html       Profile, vehicle, and preference settings
├── about.html          About page with mission and team info
├── styles.css          Global styles
├── dashboard.css       Dashboard‑specific styles (sidebar, cards, timeline)
├── app.js              Core platform logic (Supabase client, CRUD, matching)
├── supabase.js         Supabase client configuration
├── animations.js       Visual FX: scroll animations, 3D tilt, particles, toast, loading overlay
├── idle-animations.js  Idle‑state detection (dims the page on inactivity)
└── logo.png            Application logo
```

## Getting Started

### Prerequisites

- A Supabase project (free tier works)
- The project's Supabase URL and anon key

### Setup

1. **Configure Supabase**
   Open `supabase.js` and set your project credentials:

   ```js
   const SUPABASE_URL = 'https://your-project.supabase.co';
   const SUPABASE_ANON_KEY = 'your-anon-key';
   ```

2. **Database Tables**
   Create the following tables in your Supabase database:

   - `users` — stores profile data (id, email, full_name, role, club, avatar, preferences, etc.)
   - `rides` — stores ride offers (id, driver_id, start_location, destination, date, time, seats, etc.)
   - `requests` — stores ride match requests (id, ride_id, rider_id, status, message, etc.)
   - `notifications` — stores timeline notifications (id, user_id, message, read, created_at)

3. **Open the App**
   Serve the root directory with any static file server:

   ```bash
   npx serve .
   ```

   Or open `index.html` directly in a browser (some features require a server for Supabase).

## Usage

1. **Sign up** as a parent, rider, coach, or driver
2. **Complete your profile** — add your name, academy affiliation, and vehicle info (for drivers)
3. **Find a ride** — search by destination, date, and pickup location
4. **Offer a ride** — publish available seats with route and vehicle details
5. **Manage matches** — accept or decline ride requests, chat with matched users
6. **Stay notified** — timeline on the dashboard shows all activity

## Browser Support

- Chrome / Edge (latest)
- Firefox (latest)
- Safari (latest)
- Mobile Safari / Chrome for Android
