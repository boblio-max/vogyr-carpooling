(function () {
    var config = window.__CODRIVE_CONFIG__ || {};
    var SUPABASE_URL = config.SUPABASE_URL;
    var SUPABASE_ANON_KEY = config.SUPABASE_ANON_KEY;

    if (!SUPABASE_URL || !SUPABASE_ANON_KEY || SUPABASE_URL.indexOf('YOUR-PROJECT') !== -1 || SUPABASE_ANON_KEY.indexOf('YOUR-ANON') !== -1) {
        var errDiv = document.createElement('div');
        errDiv.style.cssText = 'position:fixed;inset:0;background:#0f172a;display:flex;flex-direction:column;justify-content:center;align-items:center;z-index:99999;color:white;text-align:center;padding:40px;font-family:system-ui,sans-serif;';
        errDiv.innerHTML = '<div style="font-size:48px;font-weight:800;color:#ef4444;margin-bottom:16px;">⚙️</div><h1 style="font-size:24px;font-weight:700;margin-bottom:12px;">Configuration Required</h1><p style="font-size:15px;color:#94a3b8;max-width:400px;line-height:1.6;margin-bottom:24px;">CoDrive needs a Supabase URL and anon key to run. Copy <code style="background:#1e293b;padding:2px 8px;border-radius:4px;font-size:13px;">config.template.js</code> to <code style="background:#1e293b;padding:2px 8px;border-radius:4px;font-size:13px;">config.js</code> and fill in your project credentials.</p><a href="https://supabase.com" target="_blank" style="color:#60a5fa;font-weight:600;font-size:14px;">Create a Supabase project →</a>';
        document.body.appendChild(errDiv);
        return;
    }

    var supabaseClient = supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
    window.supabaseClient = supabaseClient;
})();