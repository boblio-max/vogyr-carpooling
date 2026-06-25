// config.template.js - COPY THIS FILE to config.js and fill in your real values.
// config.js is loaded BEFORE supabase.js on every page so window.__CODRIVE_CONFIG__
// is available when the client is created.
//
// IMPORTANT: Add `config.js` to your .gitignore so the real keys never get committed.

window.__CODRIVE_CONFIG__ = {
    SUPABASE_URL: 'https://YOUR-PROJECT.supabase.co',
    SUPABASE_ANON_KEY: 'YOUR-ANON-KEY-HERE'
};