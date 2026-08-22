// destination-picker.js – searchable map to replace destination dropdowns
// Uses Leaflet + VOGYR_DESTINATIONS + Nominatim fallback
(function () {
    var COORDS = window.VOGYR_DESTINATION_COORDS || {};
    // fallback sync if destinations.js not yet loaded, will be populated on init

    function debounce(fn, ms) { var t; return function () { var a = arguments; clearTimeout(t); t = setTimeout(function () { fn.apply(null, a); }, ms); }; }

    function initPicker(container) {
        var hiddenId = container.getAttribute('data-picker');
        var searchInput = container.querySelector('input[type="text"]');
        var hiddenInput = document.getElementById(hiddenId);
        var mapEl = container.querySelector('.dest-map');
        var suggEl = container.querySelector('.dest-suggestions');
        var displayEl = container.querySelector('.dest-selected-display');
        var clearBtn = container.querySelector('.dest-clear-btn');
        if (!hiddenInput || !searchInput || !mapEl) return;

        // ensure COORDS is up to date (destinations.js may load after)
        if (window.VOGYR_DESTINATION_COORDS && Object.keys(window.VOGYR_DESTINATION_COORDS).length) COORDS = window.VOGYR_DESTINATION_COORDS;
        // ensure hidden has required validation via search presence
        var dests = window.VOGYR_DESTINATIONS || [];
        var addresses = window.VOGYR_DESTINATION_ADDRESSES || {};

        // init map
        var map = L.map(mapEl, { center: [47.66, -122.14], zoom: 10, zoomControl: true, attributionControl: true, scrollWheelZoom: false });
        L.tileLayer('https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png', { maxZoom: 19, attribution: '&copy; OpenStreetMap &copy; CARTO' }).addTo(map);
        map.zoomControl.setPosition('bottomright');

        var markers = {};
        var activeMarker = null;
        var customMarker = null;

        function makeIcon(label, isActive) {
            return L.divIcon({
                className: '',
                html: '<div class="vogyr-pin ' + (isActive ? 'vogyr-pin-active' : 'vogyr-pin-dest') + '">' + (isActive ? '✓' : '•') + '</div>',
                iconSize: [22, 22], iconAnchor: [11, 11]
            });
        }

        dests.forEach(function (name) {
            var c = COORDS[name];
            if (!c) return;
            var m = L.marker(c, { icon: makeIcon(name, false) }).addTo(map);
            m.bindPopup('<div style="font-weight:800;font-size:13px">' + escapeHtml(name) + '</div><div style="color:#64748b;font-size:11px">' + escapeHtml(addresses[name] || 'Tap to select') + '</div>');
            m.on('click', function () { selectDestination(name, c); });
            markers[name] = m;
        });

        function escapeHtml(s) { var d = document.createElement('div'); d.textContent = s; return d.innerHTML; }

        function selectDestination(name, coords, isCustom) {
            hiddenInput.value = name;
            searchInput.value = name;
            hiddenInput.dispatchEvent(new Event('change', { bubbles: true }));
            hiddenInput.dispatchEvent(new Event('input', { bubbles: true }));
            // visual
            if (displayEl) {
                displayEl.style.display = 'flex';
                displayEl.innerHTML = '<span class="dest-selected-icon">📍</span><span class="dest-selected-text">' + escapeHtml(name) + '</span><button type="button" class="dest-selected-clear" aria-label="Clear">×</button>';
                var btn = displayEl.querySelector('.dest-selected-clear');
                if (btn) btn.onclick = clearSelection;
            }
            // highlight marker
            Object.keys(markers).forEach(function (k) {
                var icon = makeIcon(k, k === name);
                markers[k].setIcon(icon);
            });
            if (isCustom) {
                if (customMarker) map.removeLayer(customMarker);
                customMarker = L.marker(coords, { icon: makeIcon(name, true) }).addTo(map).bindPopup('<b>' + escapeHtml(name) + '</b>').openPopup();
            } else if (customMarker) {
                map.removeLayer(customMarker); customMarker = null;
            }
            if (coords) {
                map.setView(coords, 13, { animate: true });
                if (markers[name]) markers[name].openPopup();
            }
            suggEl.style.display = 'none';
            suggEl.innerHTML = '';
            if (clearBtn) clearBtn.style.display = searchInput.value ? 'flex' : 'none';
            // update preview if exists
            if (hiddenId === 'offer-dest' && typeof window.updatePreviewCard === 'function') window.updatePreviewCard();
        }

        function clearSelection() {
            hiddenInput.value = '';
            searchInput.value = '';
            hiddenInput.dispatchEvent(new Event('change', { bubbles: true }));
            if (displayEl) displayEl.style.display = 'none';
            Object.keys(markers).forEach(function (k) { markers[k].setIcon(makeIcon(k, false)); });
            if (customMarker) { map.removeLayer(customMarker); customMarker = null; }
            map.setView([47.66, -122.14], 10);
            if (clearBtn) clearBtn.style.display = 'none';
            suggEl.style.display = 'none';
            searchInput.focus();
            if (hiddenId === 'offer-dest' && typeof window.updatePreviewCard === 'function') window.updatePreviewCard();
        }

        if (clearBtn) {
            clearBtn.style.display = 'none';
            clearBtn.addEventListener('click', clearSelection);
        }

        // prefill if hidden already has value (from sessionStorage)
        if (hiddenInput.value) {
            var c = COORDS[hiddenInput.value];
            if (c) {
                searchInput.value = hiddenInput.value;
                selectDestination(hiddenInput.value, c);
            } else {
                searchInput.value = hiddenInput.value;
            }
        }

        // allow free-text submit: if user types but doesn't pick suggestion, use typed value
        var form = hiddenInput.closest('form');
        if (form) {
            form.addEventListener('submit', function () {
                if (!hiddenInput.value && searchInput.value.trim()) {
                    hiddenInput.value = searchInput.value.trim();
                }
                if (!hiddenInput.value) {
                    searchInput.setCustomValidity('Please search and select a destination, or tap a pin on the map.');
                    searchInput.reportValidity();
                } else {
                    searchInput.setCustomValidity('');
                }
            });
            searchInput.addEventListener('input', function () { searchInput.setCustomValidity(''); });
        }

        // search
        var nominatimCache = {};
        function renderSuggestions(list, isNominatim) {
            if (!list.length) { suggEl.style.display = 'none'; return; }
            suggEl.innerHTML = '';
            list.slice(0, 6).forEach(function (item) {
                var div = document.createElement('button');
                div.type = 'button';
                div.className = 'dest-sugg-item';
                var name = isNominatim ? item.display_name : item;
                var addr = isNominatim ? '' : (addresses[item] || '');
                div.innerHTML = '<span class="dest-sugg-name">' + escapeHtml(isNominatim ? item.display_name.split(',').slice(0,2).join(',') : item) + '</span>' + (addr ? '<span class="dest-sugg-addr">' + escapeHtml(addr) + '</span>' : '') + '<span class="dest-sugg-type">' + (isNominatim ? 'Search result' : 'Vogyr ground') + '</span>';
                div.addEventListener('click', function () {
                    if (isNominatim) {
                        var coords = [parseFloat(item.lat), parseFloat(item.lon)];
                        selectDestination(item.display_name, coords, true);
                    } else {
                        selectDestination(item, COORDS[item]);
                    }
                });
                suggEl.appendChild(div);
            });
            suggEl.style.display = 'block';
        }

        var doSearch = debounce(function () {
            var q = searchInput.value.trim();
            if (!q) { suggEl.style.display = 'none'; if (clearBtn) clearBtn.style.display = 'none'; return; }
            if (clearBtn) clearBtn.style.display = 'flex';
            var lower = q.toLowerCase();
            var filtered = dests.filter(function (n) { return n.toLowerCase().indexOf(lower) !== -1; });
            if (filtered.length) {
                renderSuggestions(filtered, false);
                return;
            }
            // fallback to Nominatim
            if (q.length < 3) { suggEl.style.display = 'none'; return; }
            if (nominatimCache[q]) { renderSuggestions(nominatimCache[q], true); return; }
            suggEl.innerHTML = '<div class="dest-sugg-loading">Searching map…</div>';
            suggEl.style.display = 'block';
            fetch('https://nominatim.openstreetmap.org/search?format=json&q=' + encodeURIComponent(q) + '&limit=5&countrycodes=us&addressdetails=1')
                .then(function (r) { return r.json(); })
                .then(function (data) {
                    nominatimCache[q] = data;
                    if (searchInput.value.trim() !== q) return;
                    renderSuggestions(data, true);
                })
                .catch(function () { suggEl.style.display = 'none'; });
        }, 220);

        searchInput.addEventListener('input', doSearch);
        searchInput.addEventListener('focus', doSearch);
        searchInput.addEventListener('keydown', function (e) {
            if (e.key === 'Escape') { suggEl.style.display = 'none'; }
        });
        document.addEventListener('click', function (e) {
            if (!container.contains(e.target)) suggEl.style.display = 'none';
        });

        // expose for external prefill
        hiddenInput._pickerSelect = selectDestination;
        // ensure map renders after visible
        setTimeout(function () { map.invalidateSize(); }, 300);
        // handle hidden input programmatic change (sessionStorage prefill)
        var observer = new MutationObserver(function () {
            if (hiddenInput.value && hiddenInput.value !== searchInput.value) {
                var c = COORDS[hiddenInput.value];
                if (c) selectDestination(hiddenInput.value, c);
                else { searchInput.value = hiddenInput.value; if (clearBtn) clearBtn.style.display = 'flex'; }
            }
        });
        // also watch value changes via interval for sessionStorage case
        var lastVal = hiddenInput.value;
        setInterval(function () {
            if (hiddenInput.value !== lastVal) {
                lastVal = hiddenInput.value;
                if (lastVal) {
                    var c2 = COORDS[lastVal];
                    if (c2) selectDestination(lastVal, c2);
                    else searchInput.value = lastVal;
                }
            }
        }, 400);
    }

    function initAll() {
        document.querySelectorAll('[data-picker]').forEach(initPicker);
    }

    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', initAll);
    else initAll();

    window.VogyrPicker = { initPicker: initPicker, initAll: initAll };
})();
