window.VOGYR_DESTINATIONS = [
    "PBL Cricket Academy",
    "Aldercrest",
    "Bellingham",
    "Eastlake High School - Youth Cricket (Eastlake)",
    "Fairfield County Park - Field 1",
    "Fairfield County Park - Field 2",
    "Fairfield County Park - Field 3",
    "Forsgren Park",
    "Jefferson Park",
    "John Deere Field",
    "Kent Cricket Ground",
    "Klahanie Park",
    "Lake Sammamish State Park Cricket Field 1 (LSSF1)",
    "Lake Sammamish State Park Cricket Field 2 (LSSF2)",
    "Lynden Bender Field",
    "Magnusson Park",
    "Marymoor Park",
    "Marymoor Soccer Field 5",
    "Marymoor Soccer Field 6",
    "Marysville Cricket Ground",
    "McCollum Park",
    "Monroe Marshal Field",
    "North Robinswood Park",
    "North Seatac Park",
    "Oregon Cricket Ground",
    "Pacific Raceways",
    "Pullman",
    "Ron Regis Park",
    "Saint Edwards Park (St.Edwards)",
    "Salem Cricket Ground",
    "Sammamish State Park",
    "Snoqualmie Cricket Ground",
    "Snoqualmie Elementary School (SES)",
    "Spokane Cricket Ground",
    "Tollgate Farm Ground",
    "Tukwila Ground",
    "BCCG Oregon (BCCG)",
    "Chief Kanim Middle School (CKMS)",
    "Cougar Mountain Middle School (CMMS)",
    "Eastlake High School 1&2 (EHS1&2)",
    "Eastlake High School Field 3 (EHS3)",
    "Forsgren Park (Forsgren)",
    "Frank Wagner Elementary School (FWS)",
    "Grass Lawn #2",
    "Grasslawn #1",
    "ICP Lower Soccer Ground",
    "Ingraham High School (SPS)",
    "Kentwood High School (KWHS)",
    "Klahanie Cricket Ground (Klahanie)",
    "Lake Sammamish State Park Cricket Field 3 (LSSF3)",
    "Lindbergh High School Baseball Field (LHS)",
    "Marymoor Ballfield #1 (Marymoor Soccer 5)",
    "Marymoor Ballfield #2 (Marymoor Soccer 6)",
    "Marymoor Cricket Ground (MCG)",
    "McCollum (MCC)",
    "MMF Ground 2",
    "Monroe Fairfield Ground 1",
    "Monroe Fairfield Ground 2",
    "Monroe Fairfield Ground 3",
    "Monroe High School Baseball (MHS2)",
    "Monroe High School Football Stadium (MHS1)",
    "Monroe Marshall Field (MMF)",
    "Mt. Si High School",
    "Park Place Middle School (PPMS)",
    "PCC Rock Creek (PCC)",
    "Perrigo Softball/Soccer Field #1 (Perrigo 1)",
    "Perrigo Softball/Soccer Field #2 (Perrigo 2)",
    "Robinswood Cricket Ground (Robinswood)",
    "Sammamish State Park (SSP)",
    "Snoqualmie Middle School (SMS)",
    "Tollgate Farm Adult Ground",
    "Tollgate Farm Youth Ground",
    "Woodinville High School (WHS)"
];

window.VOGYR_DESTINATION_ADDRESSES = {
    "PBL Cricket Academy": "14220 NE 193rd Pl, Woodinville, WA 98072"
};

(function () {
    function populate() {
        var dests = window.VOGYR_DESTINATIONS;
        var addresses = window.VOGYR_DESTINATION_ADDRESSES || {};
        document.querySelectorAll('select[data-destinations]').forEach(function (select) {
            var isFilter = select.id === 'filter-dest';
            var placeholder = select.querySelector('option[value=\"\"]');
            var placeholderText = placeholder ? placeholder.textContent : (isFilter ? 'All Destinations' : 'Select destination');
            // Keep only placeholder, remove any hardcoded destination options to avoid duplicates/stale entries
            select.querySelectorAll('option').forEach(function (opt) {
                if (opt.value !== '') opt.remove();
            });
            // Re-ensure placeholder exists at top
            if (!placeholder) {
                placeholder = document.createElement('option');
                placeholder.value = '';
                placeholder.disabled = true;
                placeholder.selected = true;
                placeholder.textContent = placeholderText;
                select.insertBefore(placeholder, select.firstChild);
            } else {
                placeholder.textContent = placeholderText;
                if (!isFilter) {
                    placeholder.disabled = true;
                    placeholder.selected = true;
                }
            }
            dests.forEach(function (name) {
                var opt = document.createElement('option');
                opt.value = name;
                var addr = addresses[name];
                opt.textContent = addr ? name + ' — ' + addr : name;
                if (addr) opt.title = addr;
                select.appendChild(opt);
            });
        });
    }
    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', populate);
    } else {
        populate();
    }
})();
