// config.template.js - COPY THIS FILE to config.js and fill in your real values.
// config.js is loaded BEFORE supabase.js on every page so window.__VOGYR_CONFIG__
// is available when the client is created.
//
// IMPORTANT: Add `config.js` to your .gitignore so the real keys never get committed.

window.__VOGYR_CONFIG__ = {
    SUPABASE_URL: 'https://dppbzkrtucubipjxkale.supabase.co',
    SUPABASE_ANON_KEY: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImRwcGJ6a3J0dWN1YmlwanhrYWxlIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIwNTYxMTYsImV4cCI6MjA5NzYzMjExNn0.iVu0CcWFR64aAMJ7qm0iIiv-KugGYwCB8ywmFG0e5Hs',

    // Optional: Google Maps Embed API key. When provided, live trip modals render
    // an embedded map for the destination. Without a key, Vogyr falls back to
    // key-free Google Maps links (directions + search), which always work.
    GOOGLE_MAPS_API_KEY: ''
};