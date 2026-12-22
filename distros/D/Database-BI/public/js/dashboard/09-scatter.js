// ---------------------------------------------------------------------------
// Scatter plot panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-scatter');
  var panel     = document.getElementById('scatter-panel');
  if (!btnOpen || !panel) return;

  var btnCancel     = document.getElementById('btn-cancel-scatter');
  var btnDo         = document.getElementById('btn-do-scatter');
  var xSel          = document.getElementById('scatter-x-sel');
  var ySel          = document.getElementById('scatter-y-sel');
  var yTextInput    = document.getElementById('scatter-y-text');
  var yLabel        = document.getElementById('scatter-y-label');
  var seriesSel     = document.getElementById('scatter-series-sel');
  var sizeSel       = document.getElementById('scatter-size-sel');
  var schemeSel     = document.getElementById('scatter-scheme-sel');
  var minRInp       = document.getElementById('scatter-min-r');
  var maxRInp       = document.getElementById('scatter-max-r');
  var backInp       = document.getElementById('scatter-back-inp');
  var back2Inp      = document.getElementById('scatter-back2-inp');
  var back2LabelInp = document.getElementById('scatter-back2-label-inp');
  var scatterForm   = document.getElementById('scatter-form');


  function checkScatter() {
    btnDo.disabled = !(xSel.value && ySel.value);
  }

  function updateScatterState() {
    if (schemeSel) schemeSel.disabled = !(seriesSel && seriesSel.value);
    var hasSize = sizeSel && sizeSel.value;
    if (minRInp) minRInp.disabled = !hasSize;
    if (maxRInp) maxRInp.disabled = !hasSize;
  }

  // Populate X, Y, and size selects with numeric-only columns.
  function buildScatterSelects() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers  = Array.from(tbl.tHead.rows[0].cells);
    var rows     = Array.from(tbl.tBodies[0].rows);
    var prevX    = xSel.value;
    var prevY    = ySel.value;
    var prevSize = sizeSel ? sizeSel.value : '';
    [xSel, ySel].forEach(function (sel) {
      while (sel.options.length > 1) sel.remove(1);
    });
    if (sizeSel) { while (sizeSel.options.length > 1) sizeSel.remove(1); }
    headers.forEach(function (th, idx) {
      var name = th.textContent.trim();
      var vals = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      if (vals.length === 0) return;
      if (vals.every(function (v) {
        return biIsDateText(v);
      })) return;
      if (!vals.every(function (v) { return v === '' || !isNaN(parseAccounting(v)); })) return;
      var optX = document.createElement('option');
      optX.value = name; optX.textContent = name;
      if (name === prevX) optX.selected = true;
      xSel.appendChild(optX);
      var optY = document.createElement('option');
      optY.value = name; optY.textContent = name;
      if (name === prevY) optY.selected = true;
      ySel.appendChild(optY);
      if (sizeSel) {
        var optS = document.createElement('option');
        optS.value = name; optS.textContent = name;
        if (name === prevSize) optS.selected = true;
        sizeSel.appendChild(optS);
      }
    });
    var n = ySel.options.length - 1;
    if (n === 1 && yTextInput && yLabel) {
      ySel.options[1].selected = true;
      ySel.hidden = true;
      yTextInput.value = ySel.options[1].value; yTextInput.hidden = false;
      yLabel.textContent = 'Y axis (auto-selected)';
    } else {
      ySel.hidden = false;
      if (yTextInput) yTextInput.hidden = true;
      if (yLabel) yLabel.textContent = 'Y axis (vertical, numeric)';
    }
    if (n === 0) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Scatter plots need at least one numeric column';
    }
    updateScatterState();
    return n;
  }

  (function initScatterBtn() {
    var n = buildScatterSelects();
    if (!n) {
      btnOpen.disabled = true;
      btnOpen.title    = 'Scatter plots need numeric columns';
    }
  }());

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    backInp.value = window.location.href;
    if (back2Inp && scatterForm) {
      var pb = scatterForm.getAttribute('data-parent-back') || '';
      back2Inp.value = pb;
      if (back2LabelInp) back2LabelInp.value = pb ? (scatterForm.getAttribute('data-parent-back-label') || '') : '';
    }
    buildScatterSelects();
    panel.hidden = !panel.hidden;
    checkScatter();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  xSel.addEventListener('change', checkScatter);
  ySel.addEventListener('change', checkScatter);
  seriesSel && seriesSel.addEventListener('change', updateScatterState);
  sizeSel   && sizeSel.addEventListener('change', updateScatterState);
}());
