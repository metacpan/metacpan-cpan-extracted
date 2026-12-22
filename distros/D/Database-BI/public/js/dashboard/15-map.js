// ---------------------------------------------------------------------------
// Map panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-map');
  var panel     = document.getElementById('map-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-map');
  var btnDo         = document.getElementById('btn-do-map');
  var modeSel       = document.getElementById('map-mode-sel');
  var latSel        = document.getElementById('map-lat-sel');
  var lonSel        = document.getElementById('map-lon-sel');
  var locSel        = document.getElementById('map-loc-sel');
  var loc2Sel       = document.getElementById('map-loc2-sel');
  var loc2Field     = document.getElementById('map-loc2-field');
  var locTextInp    = document.getElementById('map-loc-text-inp');
  var locTextField  = document.getElementById('map-loc-text-field');
  var latField      = document.getElementById('map-lat-field');
  var lonField      = document.getElementById('map-lon-field');
  var locField      = document.getElementById('map-loc-field');
  var backInp       = document.getElementById('map-back-inp');
  var back2Inp      = document.getElementById('map-back2-inp');
  var back2LabelInp = document.getElementById('map-back2-label-inp');
  var mapForm       = document.getElementById('map-form');


  function byLocation() {
    return modeSel.value === 'loc';
  }

  function checkMap() {
    if (byLocation()) {
      btnDo.disabled = !locSel.value || loc2Sel.value === locSel.value;
    } else {
      btnDo.disabled = !(latSel.value && lonSel.value && latSel.value !== lonSel.value);
    }
  }

  // A disabled control is not submitted, so switching mode sends only the
  // column that the chosen way of placing a row uses.
  function syncMode() {
    var loc = byLocation();
    latField.hidden = loc;
    lonField.hidden = loc;
    locField.hidden = !loc;
    loc2Field.hidden = !loc;
    if (locTextField) locTextField.hidden = !loc;
    if (locTextInp) locTextInp.disabled = !loc;
    latSel.disabled = loc;
    lonSel.disabled = loc;
    locSel.disabled = !loc;
    loc2Sel.disabled = !loc;
    latSel.required = !loc;
    lonSel.required = !loc;
    locSel.required = loc;
    checkMap();
  }

  function guess(sel, patterns) {
    var names = Array.from(sel.options).map(function (o) { return o.value; }).filter(Boolean);
    for (var i = 0; i < patterns.length; i++) {
      for (var j = 0; j < names.length; j++) {
        if (patterns[i].test(names[j])) return names[j];
      }
    }
    return '';
  }

  // Pick the obvious columns when the table has them, and leave the choice
  // alone once the user has made it.
  function guessColumns() {
    if (!latSel.value) latSel.value = guess(latSel, [/^(lat|latitude)$/i, /lat/i]);
    if (!lonSel.value) lonSel.value = guess(lonSel, [/^(lon|lng|long|longitude)$/i, /(lon|lng|longitude)/i]);
    if (!locSel.value) locSel.value = guess(locSel, [/^(loc|location|place|city|town|address)$/i, /(place|location|city|address)/i]);
    // A country column is what an address usually lacks: offer it as the
    // second part, unless it is the place column itself.
    if (!loc2Sel.value && locSel.value && !loc2Sel.dataset.chosen) {
      var country = guess(loc2Sel, [/^country$/i]);
      if (country !== locSel.value) loc2Sel.value = country;
    }
    if (!latSel.value || !lonSel.value) {
      if (locSel.value) modeSel.value = 'loc';
    }
  }

  // Pre-populate selects from /geo/list, then fall back to guessColumns().
  function applyGeoPrefs(cols) {
    var kindMap = { lat: latSel, lon: lonSel, location: locSel, location_suffix: loc2Sel };
    var anySet  = false;
    Object.keys(cols).forEach(function (col) {
      var kind = (cols[col] || {}).kind;
      var sel  = kindMap[kind];
      if (!sel) return;
      for (var i = 0; i < sel.options.length; i++) {
        if (sel.options[i].value === col) {
          sel.value = col;
          anySet = true;
          if (kind === 'location') modeSel.value = 'loc';
          break;
        }
      }
    });
    if (!anySet) guessColumns();
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && mapForm) {
      var pb = mapForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (mapForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildColorSelect();
    panel.hidden = !panel.hidden;
    syncMode();
    if (!panel.hidden) modeSel.focus();
    // Fetch saved column prefs, fall back to heuristic guess if unavailable.
    var lSpec = mapForm ? (mapForm.querySelector('input[name="l"]') || {}).value || '' : '';
    if (lSpec) {
      fetch('/geo/list?l=' + encodeURIComponent(lSpec))
        .then(function (r) { return r.ok ? r.json() : null; })
        .then(function (data) {
          var saved = !!(data && data.columns && Object.keys(data.columns).length);
          if (saved) {
            applyGeoPrefs(data.columns);
            // The text added to each place, unless one has been typed.
            if (locTextInp && !locTextInp.value && typeof data.loc_text === 'string')
              locTextInp.value = data.loc_text;
          } else {
            guessColumns();
          }
          if (forgetBtn) forgetBtn.hidden = !saved;
          // A remembered or guessed place column switches the mode, so the
          // fields are shown, enabled and checked again for it.
          syncMode();
        })
        .catch(function () { guessColumns(); syncMode(); });
    } else {
      guessColumns();
      syncMode();
    }
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  var forgetBtn = document.getElementById('btn-map-forget');
  forgetBtn && forgetBtn.addEventListener('click', function () {
    var lSpec = mapForm ? (mapForm.querySelector('input[name="l"]') || {}).value || '' : '';
    if (!lSpec) return;
    fetch('/geo/delete', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: 'l=' + encodeURIComponent(lSpec)
    }).then(function (r) { return r.json(); }).then(function (j) {
      if (!j.ok) return;
      forgetBtn.hidden = true;
      if (locTextInp) locTextInp.value = '';
      guessColumns();
      syncMode();
    }).catch(function () {});
  });

  modeSel.addEventListener('change', syncMode);
  latSel.addEventListener('change', checkMap);
  lonSel.addEventListener('change', checkMap);
  locSel.addEventListener('change', checkMap);
  loc2Sel.addEventListener('change', function () {
    loc2Sel.dataset.chosen = '1';	// the user's choice, "nothing" included, is not guessed over
    checkMap();
  });

  // --- Colour-coding controls ---
  function isMapDateVal(v) {
    return biIsDateText(v);
  }

  function buildColorSelect() {
    if (!colorSel) return;
    var tbl  = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells);
    var rows    = Array.from(tbl.tBodies[0].rows);
    var prev    = colorSel.value;
    while (colorSel.options.length > 1) colorSel.remove(1);
    headers.forEach(function (th, idx) {
      var name = th.textContent.trim();
      if (!name) return;
      var vals = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      if (vals.every(isMapDateVal)) return;
      var opt = document.createElement('option');
      opt.value = name; opt.textContent = name;
      if (name === prev) opt.selected = true;
      colorSel.appendChild(opt);
    });
    colorSel.style.width = 'auto';
  }

  var colorSel          = document.getElementById('map-color-sel');
  var colorDefaultInp   = document.getElementById('map-color-default-inp');
  var colorDefaultField = document.getElementById('map-color-default-field');
  var colorRulesDiv     = document.getElementById('map-color-rules');
  var colorRuleRows     = document.getElementById('map-rule-rows');
  var btnAddRule        = document.getElementById('btn-add-map-rule');

  var COLOR_OPS = [
    ['gt', '> greater than'],
    ['ge', '>= at least'],
    ['lt', '< less than'],
    ['le', '<= at most'],
    ['eq', '= equals'],
    ['ne', '!= not equals']
  ];

  function toggleColorSection() {
    var active = colorSel.value !== '';
    colorDefaultField.hidden = !active;
    colorRulesDiv.hidden = !active;
  }

  function addColorRule() {
    var row = document.createElement('div');
    row.className = 'filter-row';

    var opSel = document.createElement('select');
    opSel.className = 'filter-op-sel';
    COLOR_OPS.forEach(function (pair) {
      var opt = document.createElement('option');
      opt.value = pair[0]; opt.textContent = pair[1];
      opSel.appendChild(opt);
    });

    var threshInp = document.createElement('input');
    threshInp.type = 'text';
    threshInp.className = 'filter-val-inp';
    threshInp.placeholder = 'threshold';

    var colorInp = document.createElement('input');
    colorInp.type = 'text';
    colorInp.className = 'filter-val-inp';
    colorInp.placeholder = 'e.g. red, #ff0000';
    colorInp.style.width = '12em';

    var rmBtn = document.createElement('button');
    rmBtn.type = 'button';
    rmBtn.className = 'btn-remove-filter';
    rmBtn.textContent = 'x';
    rmBtn.addEventListener('click', function () { row.remove(); });

    row.appendChild(opSel);
    row.appendChild(threshInp);
    row.appendChild(colorInp);
    row.appendChild(rmBtn);
    colorRuleRows.appendChild(row);
  }

  btnAddRule && btnAddRule.addEventListener('click', addColorRule);
  colorSel && colorSel.addEventListener('change', toggleColorSection);

  var heatChk   = document.getElementById('map-heat-chk');
  var weightFld = document.getElementById('map-weight-field');
  heatChk && heatChk.addEventListener('change', function () {
    if (weightFld) weightFld.hidden = !heatChk.checked;
  });

  // The shade fills the outlines, so it is offered once a kind of boundary
  // is chosen, and its tint once a column is.
  var boundsSel     = document.getElementById('map-bounds-sel');
  var shadeFld      = document.getElementById('map-shade-field');
  var shadeSel      = document.getElementById('map-shade-sel');
  var shadeColorFld = document.getElementById('map-shade-color-field');
  function syncShade() {
    var on = !!(boundsSel && boundsSel.value);
    if (shadeFld) shadeFld.hidden = !on;
    if (shadeColorFld) shadeColorFld.hidden = !(on && shadeSel && shadeSel.value);
  }
  boundsSel && boundsSel.addEventListener('change', syncShade);
  shadeSel && shadeSel.addEventListener('change', syncShade);
  syncShade();

  mapForm.addEventListener('submit', function () {
    function addHidden(nm, val) {
      var inp = document.createElement('input');
      inp.type = 'hidden'; inp.name = nm; inp.value = val;
      mapForm.appendChild(inp);
    }

    // "Followed by: nothing" sends no second loc=; opening the panel again
    // enables it (syncMode).
    if (!loc2Sel.value) loc2Sel.disabled = true;
    // Nothing typed sends no loc_text=.
    if (locTextInp && !locTextInp.value.trim()) locTextInp.disabled = true;

    // Save column preferences when the checkbox is checked.
    var remChk = document.getElementById('map-remember-chk');
    if (remChk && remChk.checked) {
      var lInp = mapForm.querySelector('input[name="l"]');
      var lVal = lInp ? lInp.value : '';
      if (lVal) {
        var saves = [];
        if (!byLocation() && latSel.value)
          saves.push({ col: latSel.value, kind: 'lat' });
        if (!byLocation() && lonSel.value)
          saves.push({ col: lonSel.value, kind: 'lon' });
        if (byLocation() && locSel.value)
          saves.push({ col: locSel.value, kind: 'location' });
        if (byLocation() && locSel.value && loc2Sel.value)
          saves.push({ col: loc2Sel.value, kind: 'location_suffix' });
        // One request, which replaces what was saved before; keepalive lets it
        // finish while the form takes the page to the map.
        var locText = (byLocation() && locTextInp) ? locTextInp.value.trim() : '';
        if (saves.length) {
          fetch('/geo/save', {
            method: 'POST',
            keepalive: true,
            headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
            body: 'l=' + encodeURIComponent(lVal) + '&replace=1' + saves.map(function (s) {
              return '&col=' + encodeURIComponent(s.col) + '&kind=' + encodeURIComponent(s.kind);
            }).join('') + (locText ? '&loc_text=' + encodeURIComponent(locText) : ''),
          });
        }
      }
    }

    var heatChkEl  = document.getElementById('map-heat-chk');
    var weightSel  = document.getElementById('map-weight-sel');
    var zoomInpEl  = document.getElementById('map-zoom-inp');
    if (heatChkEl && heatChkEl.checked) {
      addHidden('heat', '1');
      var wVal = weightSel ? weightSel.value.trim() : '';
      if (wVal) addHidden('weight', wVal);
    }
    var zVal = zoomInpEl ? zoomInpEl.value.trim() : '';
    if (zVal !== '') addHidden('zoom', zVal);
    var boundsSelEl = document.getElementById('map-bounds-sel');
    if (boundsSelEl && boundsSelEl.value) {
      addHidden('bounds', boundsSelEl.value);
      var shadeSelEl = document.getElementById('map-shade-sel');
      var shadeInpEl = document.getElementById('map-shade-color-inp');
      if (shadeSelEl && shadeSelEl.value) {
        addHidden('shade', shadeSelEl.value);
        var shadeCol = shadeInpEl ? shadeInpEl.value.trim() : '';
        if (shadeCol) addHidden('shade_color', shadeCol);
      }
    }

    var col = colorSel ? colorSel.value : '';
    if (!col) return;
    addHidden('color', col);
    var def = colorDefaultInp ? colorDefaultInp.value.trim() : '';
    if (def) addHidden('color_default', def);
    if (colorRuleRows) {
      colorRuleRows.querySelectorAll('.filter-row').forEach(function (row) {
        var sels = row.querySelectorAll('select');
        var inps = row.querySelectorAll('input');
        var op     = sels[0] ? sels[0].value : 'gt';
        var thresh = inps[0] ? inps[0].value.trim() : '';
        var clr    = inps[1] ? inps[1].value.trim() : '';
        if (thresh && clr) addHidden('color_rule', op + ':' + thresh + ':' + clr);
      });
    }
  });

  syncMode();
}());
