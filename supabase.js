// supabase.js - Initialize Supabase client
// Replace the values below with your actual Supabase project URL and anon key
// Found at: supabase.com → your project → Settings → API

const SUPABASE_URL = 'https://YOUR_PROJECT_ID.supabase.co';
const SUPABASE_ANON_KEY = 'YOUR_ANON_KEY_HERE';

const supabaseClient = supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
window.supabaseClient = supabaseClient;
