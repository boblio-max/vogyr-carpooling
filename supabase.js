// supabase.js - Initialize Supabase client
// Replace the values below with your actual Supabase project URL and anon key
// Found at: supabase.com → your project → Settings → API

const SUPABASE_URL = 'https://dppbzkrtucubipjxkale.supabase.co';
const SUPABASE_ANON_KEY = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImRwcGJ6a3J0dWN1YmlwanhrYWxlIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODIwNTYxMTYsImV4cCI6MjA5NzYzMjExNn0.iVu0CcWFR64aAMJ7qm0iIiv-KugGYwCB8ywmFG0e5Hs';

const supabaseClient = supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
window.supabaseClient = supabaseClient;
