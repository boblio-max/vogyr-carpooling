const fs = require('fs');
const path = require('path');

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_ANON_KEY;

if (!url || !key) {
    console.warn('SUPABASE_URL or SUPABASE_ANON_KEY not set — skipping config.js generation (using local fallback)');
    process.exit(0);
}

const dest = path.resolve(__dirname, '..', 'config.js');
fs.writeFileSync(dest, `window.__CODRIVE_CONFIG__ = {
    SUPABASE_URL: '${url.replace(/'/g, "\\'")}',
    SUPABASE_ANON_KEY: '${key.replace(/'/g, "\\'")}'
};
`);
console.log('Generated config.js from environment variables');
