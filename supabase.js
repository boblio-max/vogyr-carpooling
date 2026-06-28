(function () {
    const config = window.__CODRIVE_CONFIG__ || {};
    const SUPABASE_URL = config.SUPABASE_URL;
    const SUPABASE_ANON_KEY = config.SUPABASE_ANON_KEY;

    if (!SUPABASE_URL || !SUPABASE_ANON_KEY) {
        console.error('[CoDrive] Missing Supabase configuration. ' +
            'Define window.__CODRIVE_CONFIG__ = { SUPABASE_URL, SUPABASE_ANON_KEY } ' +
            'before loading supabase.js.');
        return;
    }

    const supabaseClient = supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
    window.supabaseClient = supabaseClient;
})();