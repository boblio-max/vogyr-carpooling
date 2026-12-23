const fs = require('fs');
const path = require('path');

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_ANON_KEY;
const isVercelBuild = process.env.VERCEL === '1';

if (!url || !key) {
    const message = 'SUPABASE_URL and SUPABASE_ANON_KEY are required to build Vogyr.';
    if (isVercelBuild) throw new Error(message);
    console.warn(message + ' Skipping config.js generation for local development.');
    process.exit(0);
}

let parsedUrl;
try {
    parsedUrl = new URL(url);
} catch {
    throw new Error('SUPABASE_URL must be a valid HTTPS URL.');
}
if (parsedUrl.protocol !== 'https:' || parsedUrl.username || parsedUrl.password || parsedUrl.pathname !== '/' || parsedUrl.search || parsedUrl.hash) {
    throw new Error('SUPABASE_URL must be an HTTPS project URL without credentials, path, query, or fragment.');
}

function jwtRole(token) {
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    try {
        return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8')).role || null;
    } catch {
        return null;
    }
}
if (key.startsWith('sb_secret_') || jwtRole(key) === 'service_role') {
    throw new Error('Refusing to place a Supabase secret/service-role key in public frontend configuration.');
}

const publicConfig = { SUPABASE_URL: parsedUrl.origin, SUPABASE_ANON_KEY: key };
const dest = path.resolve(__dirname, '..', 'config.js');
fs.writeFileSync(dest, 'window.__VOGYR_CONFIG__ = ' + JSON.stringify(publicConfig) + ';\n', { encoding: 'utf8', mode: 0o600 });
console.log('Generated public Supabase configuration.');
