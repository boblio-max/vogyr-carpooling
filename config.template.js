// config.template.js - COPY THIS FILE to config.js and fill in your real values.
// config.js is loaded BEFORE supabase.js on every page so window.__VOGYR_CONFIG__
// is available when the client is created.
//
// IMPORTANT: Add `config.js` to your .gitignore so the real keys never get committed.

window.__VOGYR_CONFIG__ = {
    // Replace these placeholders with your real Supabase project credentials.
    // NEVER commit your real values — put them in config.js (gitignored) or in
    // Vercel env vars (SUPABASE_URL / SUPABASE_ANON_KEY), which generate
    // config.js automatically at build time via scripts/generate-config.js.
    SUPABASE_URL: 'https://YOUR-PROJECT.supabase.co',
    SUPABASE_ANON_KEY: 'YOUR-ANON-KEY',

    // Optional: Google Maps Embed API key. When provided, live trip modals render
    // an embedded map for the destination. Without a key, Vogyr falls back to
    // key-free Google Maps links (directions + search), which always work.
    GOOGLE_MAPS_API_KEY: ''
};