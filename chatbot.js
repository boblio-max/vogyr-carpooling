(function () {
    'use strict';

    var STORAGE_KEY = 'vogyr_chat_history';
    var MODEL_NAME = 'DeepSeek V4 Flash';
    var MAX_HISTORY = 10;

    var styles = `
#vogyr-chat-btn{position:fixed;bottom:24px;right:24px;z-index:9999;width:60px;height:60px;border-radius:50%;border:none;cursor:pointer;background:#17309e;color:#fff;box-shadow:0 6px 20px rgba(23,48,158,.4);display:flex;align-items:center;justify-content:center;transition:transform .2s,box-shadow .2s}
#vogyr-chat-btn:hover{transform:translateY(-2px);box-shadow:0 10px 28px rgba(23,48,158,.5)}
#vogyr-chat-btn svg{width:30px;height:30px}
#vogyr-chat-panel{position:fixed;bottom:96px;right:24px;z-index:10000;width:380px;max-width:calc(100vw - 32px);height:560px;max-height:calc(100vh - 140px);background:#fff;border-radius:16px;box-shadow:0 12px 48px rgba(0,0,0,.25);display:none;flex-direction:column;overflow:hidden;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif}
#vogyr-chat-panel.open{display:flex}
#vogyr-chat-head{background:#17309e;color:#fff;padding:14px 16px;display:flex;align-items:center;gap:10px;flex:0 0 auto}
#vogyr-chat-head .avatar{width:34px;height:34px;border-radius:50%;background:rgba(255,255,255,.2);display:flex;align-items:center;justify-content:center;font-weight:700}
#vogyr-chat-head .title{flex:1}
#vogyr-chat-head .title strong{display:block;font-size:15px}
#vogyr-chat-head .title span{display:block;font-size:11px;opacity:.85}
#vogyr-chat-close{background:none;border:none;color:#fff;font-size:22px;cursor:pointer;line-height:1}
#vogyr-chat-body{flex:1 1 auto;overflow-y:auto;padding:14px;background:#f5f7fb;display:flex;flex-direction:column;gap:10px}
#vogyr-chat-body .msg{max-width:82%;padding:10px 12px;border-radius:14px;font-size:14px;line-height:1.45;white-space:pre-wrap;word-wrap:break-word}
#vogyr-chat-body .msg.user{align-self:flex-end;background:#17309e;color:#fff;border-bottom-right-radius:4px}
#vogyr-chat-body .msg.assistant{align-self:flex-start;background:#fff;color:#1f2937;border:1px solid #e5e7eb;border-bottom-left-radius:4px}
#vogyr-chat-body .msg a{color:#17309e;font-weight:600;text-decoration:underline}
#vogyr-chat-body .msg a:hover{color:#13287d}
#vogyr-chat-body .msg.error{align-self:center;background:#fee2e2;color:#b91c1c;border:1px solid #fecaca;font-size:13px}
#vogyr-chat-body .typing{color:#6b7280;font-size:13px;align-self:flex-start;display:flex;gap:4px;align-items:center;padding:4px 2px}
#vogyr-chat-body .typing .dot{width:6px;height:6px;border-radius:50%;background:#9ca3af;animation:vgblink 1.2s infinite}
#vogyr-chat-body .typing .dot:nth-child(2){animation-delay:.2s}
#vogyr-chat-body .typing .dot:nth-child(3){animation-delay:.4s}
@keyframes vgblink{0%,80%,100%{opacity:.3}40%{opacity:1}}
#vogyr-chat-input-row{flex:0 0 auto;display:flex;gap:8px;padding:12px;border-top:1px solid #e5e7eb;background:#fff}
#vogyr-chat-input{flex:1;border:1px solid #d1d5db;border-radius:20px;padding:9px 14px;font-size:14px;outline:none;resize:none;font-family:inherit;max-height:90px}
#vogyr-chat-input:focus{border-color:#17309e;box-shadow:0 0 0 3px rgba(23,48,158,.12)}
#vogyr-chat-send{border:none;border-radius:20px;background:#17309e;color:#fff;padding:0 18px;font-size:14px;font-weight:600;cursor:pointer;transition:background .2s}
#vogyr-chat-send:hover{background:#13287d}
#vogyr-chat-send:disabled{background:#a5b4d4;cursor:not-allowed}
@media (max-width:480px){#vogyr-chat-panel{right:12px;bottom:88px;width:calc(100vw - 24px)}}
`;

    function injectStyle() {
        var style = document.createElement('style');
        style.id = 'vogyr-chat-styles';
        style.textContent = styles;
        document.head.appendChild(style);
    }

    function loadHistory() {
        try {
            var raw = localStorage.getItem(STORAGE_KEY);
            var data = raw ? JSON.parse(raw) : { messages: [] };
            if (!Array.isArray(data.messages)) data.messages = [];
            return data.messages;
        } catch (e) {
            return [];
        }
    }

    function saveHistory(messages) {
        try {
            localStorage.setItem(STORAGE_KEY, JSON.stringify({ messages: messages }));
        } catch (e) { /* ignore quota errors */ }
    }

    function trimHistory(messages) {
        return messages.slice(-MAX_HISTORY);
    }

    function el(tag, className, text) {
        var node = document.createElement(tag);
        if (className) node.className = className;
        if (text) node.textContent = text;
        return node;
    }

    function buildWidget() {
        injectStyle();

        var button = el('button', '', '');
        button.id = 'vogyr-chat-btn';
        button.setAttribute('aria-label', 'Open Vogyr Assistant');
        button.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 11.5a8.38 8.38 0 0 1-8.5 8.5 8.5 8.5 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-1.4-4.8A8.5 8.5 0 0 1 12 3a8.38 8.38 0 0 1 9 8.5z"/></svg>';

        var panel = el('div', '');
        panel.id = 'vogyr-chat-panel';

        var head = el('div');
        head.id = 'vogyr-chat-head';
        head.innerHTML = '<div class="avatar">V</div><div class="title"><strong>Vogyr Assistant</strong><span>Powered by ' + MODEL_NAME + '</span></div><button id="vogyr-chat-close" aria-label="Close chat">\u00d7</button>';
        panel.appendChild(head);

        var body = el('div');
        body.id = 'vogyr-chat-body';
        panel.appendChild(body);

        var inputRow = el('div');
        inputRow.id = 'vogyr-chat-input-row';
        inputRow.innerHTML = '<textarea id="vogyr-chat-input" rows="1" placeholder="Ask about carpooling, safety, or how Vogyr works..."></textarea><button id="vogyr-chat-send">Send</button>';
        panel.appendChild(inputRow);

        document.body.appendChild(button);
        document.body.appendChild(panel);

        var chatBody = document.getElementById('vogyr-chat-body');
        var chatInput = document.getElementById('vogyr-chat-input');
        var sendBtn = document.getElementById('vogyr-chat-send');
        var history = loadHistory();

        function escapeHtml(s) {
            return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
        }

        function escapeRegex(s) {
            return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        }

        var PAGE_PHRASES = [
            { phrase: 'Offer a Ride', url: 'offer-ride.html' },
            { phrase: 'Find a Ride', url: 'find-ride.html' },
            { phrase: 'My Matches', url: 'matches.html' },
            { phrase: 'Squad Rides', url: 'squad-rides.html' },
            { phrase: 'Ride Management', url: 'rides.html' },
            { phrase: 'Coach Dashboard', url: 'coach.html' },
            { phrase: 'Practice Attendance', url: 'practice.html' },
            { phrase: 'Send Feedback', url: 'feedback.html' },
            { phrase: 'Team Roster', url: 'roster.html' },
            { phrase: 'Sign Up', url: 'signup.html' },
            { phrase: 'Log In', url: 'login.html' },
            { phrase: 'Dashboard', url: 'dashboard.html' },
            { phrase: 'Settings', url: 'settings.html' },
            { phrase: 'About Us', url: 'about.html' },
            { phrase: 'Statistics', url: 'analytics.html' },
            { phrase: 'Academy', url: 'academy.html' },
            { phrase: 'Roster', url: 'roster.html' },
            { phrase: 'Home', url: 'index.html' }
        ].sort(function (a, b) { return b.phrase.length - a.phrase.length; });

        function renderText(text) {
            var escaped = escapeHtml(text || '');
            PAGE_PHRASES.forEach(function (p) {
                var re = new RegExp('\\b' + escapeRegex(p.phrase) + '\\b(?!\\.html)(?!\\]\\()', 'gi');
                escaped = escaped.replace(re, function (matchText) {
                    return '[' + matchText + '](' + p.url + ')';
                });
            });
            escaped = escaped.replace(/\[([^\]]+)\]\(([^)]+)\)/g, function (match, label, url) {
                var href = url;
                if (/^javascript:/i.test(href)) return label;
                var external = /^https?:\/\//i.test(href);
                return '<a href="' + escapeHtml(href) + '"' + (external ? ' target="_blank" rel="noopener noreferrer"' : '') + '>' + escapeHtml(label) + '</a>';
            });
            escaped = escaped.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
            escaped = escaped.replace(/\*([^*]+)\*/g, '<em>$1</em>');
            return escaped;
        }

        function addMessage(role, text) {
            var bubble = el('div', 'msg ' + role, '');
            bubble.innerHTML = renderText(text);
            chatBody.appendChild(bubble);
            chatBody.scrollTop = chatBody.scrollHeight;
            return bubble;
        }

        function renderHistory() {
            chatBody.innerHTML = '';
            history.forEach(function (m) {
                addMessage(m.role, m.text);
            });
        }

        function setLoading(on) {
            sendBtn.disabled = on;
            chatInput.disabled = on;
        }

        function send() {
            var text = chatInput.value.trim();
            if (!text) return;

            history = trimHistory(history.concat([{ role: 'user', text: text }]));
            saveHistory(history);
            renderHistory();
            chatInput.value = '';
            autoResize();

            var typing = el('div', 'typing', '');
            typing.innerHTML = '<span class="dot"></span><span class="dot"></span><span class="dot"></span>';
            chatBody.appendChild(typing);
            chatBody.scrollTop = chatBody.scrollHeight;
            setLoading(true);

            var payload = history.map(function (m) {
                return { id: cryptoRandomId(), role: m.role, parts: [{ type: 'text', text: m.text }] };
            });

            fetch('/api/chat', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ messages: payload })
            })
                .then(function (res) {
                    if (!res.ok) {
                        return res.json().catch(function () { return {}; }).then(function (data) {
                            throw new Error(data.error || 'Request failed with status ' + res.status);
                        });
                    }
                    return res;
                })
                .then(function (res) {
                    typing.remove();
                    var assistant = el('div', 'msg assistant', '');
                    chatBody.appendChild(assistant);
                    chatBody.scrollTop = chatBody.scrollHeight;
                    return consumeStream(res.body, assistant);
                })
                .then(function (fullText) {
                    history = trimHistory(history.concat([{ role: 'assistant', text: fullText }]));
                    saveHistory(history);
                    setLoading(false);
                })
                .catch(function (err) {
                    typing.remove();
                    addMessage('error', err.message || 'Sorry, something went wrong. Please try again.');
                    setLoading(false);
                });
        }

        function consumeStream(body, target) {
            if (!body) {
                target.textContent = '';
                return Promise.resolve('');
            }
            var reader = body.getReader();
            var decoder = new TextDecoder();
            var buffer = '';
            var full = '';

            function handleChunk(value) {
                buffer += decoder.decode(value, { stream: true });
                var lines = buffer.split('\n');
                buffer = lines.pop();
                lines.forEach(function (line) {
                    var trimmed = line.trim();
                    if (!trimmed.startsWith('data:')) return;
                    var data = trimmed.slice(5).trim();
                    if (data === '[DONE]') return;
                    try {
                        var event = JSON.parse(data);
                        if (event.type === 'text-delta' && typeof event.delta === 'string') {
                            full += event.delta;
                            target.innerHTML = renderText(full);
                            chatBody.scrollTop = chatBody.scrollHeight;
                        } else if (event.type === 'error') {
                            throw new Error(event.message || 'Stream error');
                        }
                    } catch (e) {
                        if (e && e.message && e.message !== 'Stream error') throw e;
                    }
                });
            }

            function pump() {
                return reader.read().then(function (result) {
                    if (result.done) {
                        handleChunk(new Uint8Array());
                        return full;
                    }
                    handleChunk(result.value);
                    return pump();
                });
            }

            return pump();
        }

        function autoResize() {
            chatInput.style.height = 'auto';
            chatInput.style.height = Math.min(chatInput.scrollHeight, 90) + 'px';
        }

        function cryptoRandomId() {
            if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
            return 'id-' + Date.now() + '-' + Math.random().toString(36).slice(2, 10);
        }

        button.addEventListener('click', function () {
            var open = panel.classList.toggle('open');
            if (open) {
                renderHistory();
                chatInput.focus();
            }
        });

        document.getElementById('vogyr-chat-close').addEventListener('click', function () {
            panel.classList.remove('open');
        });

        sendBtn.addEventListener('click', send);
        chatInput.addEventListener('keydown', function (e) {
            if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault();
                send();
            }
        });
        chatInput.addEventListener('input', autoResize);
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', buildWidget);
    } else {
        buildWidget();
    }
})();
