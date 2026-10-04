#!/usr/bin/env node
/**
 * make-admin.mjs — promote a user to admin via Supabase.
 *
 * Usage:
 *   node scripts/make-admin.mjs --email admin@vogyr.app
 *   node scripts/make-admin.mjs --email someone@example.com --invite-code <SECRET-FROM-OWNER>
 *
 * Requires:
 *   - config.js must exist (local Supabase URL + anon key), OR
 *   - env vars SUPABASE_URL and SUPABASE_ANON_KEY
 *   - user must exist (sign up first). This script logs in as the
 *     target user if --password is given, then calls the
 *     vogyr_claim_admin RPC (needs migration 008 applied).
 *   - OR if you have SUPABASE_SERVICE_ROLE_KEY it will directly
 *     UPDATE users via the service role (bypasses RLS).
 *   - Invite codes are secret and never committed to git. Ask the
 *     project owner for the current code.
 *
 * Examples:
 *   # With service role (direct DB update, no password needed):
 *   SUPABASE_SERVICE_ROLE_KEY=xxx node scripts/make-admin.mjs --email admin@vogyr.app
 *
 *   # With password + invite code (uses anon client + RPC):
 *   node scripts/make-admin.mjs --email admin@vogyr.app --password s3cr3t --invite-code <SECRET-FROM-OWNER>
 */

import { createClient } from '@supabase/supabase-js';
import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function parseArgs() {
  const args = {};
  for (let i = 2; i < process.argv.length; i++) {
    const a = process.argv[i];
    if (a.startsWith('--')) {
      const k = a.slice(2);
      const v = process.argv[i + 1] && !process.argv[i + 1].startsWith('--') ? process.argv[++i] : true;
      args[k] = v;
    }
  }
  return args;
}

function loadConfig() {
  let url = process.env.SUPABASE_URL;
  let anon = process.env.SUPABASE_ANON_KEY;
  let service = process.env.SUPABASE_SERVICE_ROLE_KEY;

  // fallback: parse config.js (window.__VOGYR_CONFIG__)
  if (!url || !anon) {
    try {
      const cfgPath = path.resolve(__dirname, '..', 'config.js');
      const txt = fs.readFileSync(cfgPath, 'utf8');
      const urlMatch = txt.match(/SUPABASE_URL:\s*'([^']+)'/);
      const anonMatch = txt.match(/SUPABASE_ANON_KEY:\s*'([^']+)'/);
      if (urlMatch) url = urlMatch[1];
      if (anonMatch) anon = anonMatch[1];
    } catch {}
  }
  return { url, anon, service };
}

const args = parseArgs();
const email = args.email;
if (!email) {
  console.error('Usage: node scripts/make-admin.mjs --email <email> [--password <pw>] [--invite-code CODE]');
  process.exit(1);
}
const password = args.password || null;
const inviteCode = args['invite-code'] || null;

const { url, anon, service } = loadConfig();
if (!url || !anon) {
  console.error('Missing SUPABASE_URL / SUPABASE_ANON_KEY. Set them in env or config.js');
  process.exit(1);
}

if (service) {
  // Direct update via service role
  const sb = createClient(url, service);
  const { data, error } = await sb.from('users').update({ role: 'admin' }).eq('email', email).select('id,email,role,club').single();
  if (error) {
    console.error('Service-role update failed:', error.message);
    console.log('\nTry: ensure user has signed up and completed setup, then retry.');
    console.log('Or run in SQL Editor: UPDATE users SET role=\'admin\' WHERE email=\'' + email + '\';');
    process.exit(1);
  }
  console.log('✓ Promoted via service role:', data);
  process.exit(0);
}

if (!password) {
  console.error('No SUPABASE_SERVICE_ROLE_KEY found and no --password given.');
  console.log('Either:');
  console.log('  1) Set SUPABASE_SERVICE_ROLE_KEY and rerun, OR');
  console.log('  2) Provide --password so we can log in as that user and call vogyr_claim_admin:');
  console.log('     node scripts/make-admin.mjs --email ' + email + ' --password <password> --invite-code <SECRET-FROM-OWNER>');
  console.log('  3) Or just run in Supabase SQL Editor:');
  console.log("     UPDATE users SET role='admin' WHERE email='" + email + "';");
  console.log('  4) Or log in in the browser and visit /admin-setup.html with the secret code from the owner.');
  process.exit(1);
}
if (!inviteCode) {
  console.error('Missing --invite-code. Ask the project owner for the current secret code (never committed to git).');
  process.exit(1);
}

const sb = createClient(url, anon);
const { error: signInErr } = await sb.auth.signInWithPassword({ email, password });
if (signInErr) {
  console.error('Sign-in failed:', signInErr.message);
  process.exit(1);
}
const { data, error } = await sb.rpc('vogyr_claim_admin', { invite_code: inviteCode });
if (error) {
  console.error('RPC vogyr_claim_admin failed:', error.message);
  console.log('Did you run scripts/migrations/008_harden_security.sql in Supabase SQL Editor?');
  process.exit(1);
}
if (data === true) {
  console.log('✓ Admin claimed successfully for', email);
  console.log('  Log out and back in, then visit /academy.html');
} else {
  console.error('✗ Invalid invite code. Ask the owner for the current code.');
  process.exit(1);
}
