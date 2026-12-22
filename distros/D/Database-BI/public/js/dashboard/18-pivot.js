// ---------------------------------------------------------------------------
// Pivot table panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-pivot');
  var panel     = document.getElementById('pivot-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-pivot');
  var btnDo     = document.getElementById('btn-do-pivot');
  var pivotForm = document.getElementById('pivot-form');
  var rowDimList    = document.getElementById('pivot-row-dims');
  var colDimList    = document.getElementById('pivot-col-dims');
  var measureList   = document.getElementById('pivot-measures');
  var chkTotals     = document.getElementById('pivot-totals');
  var spanSel       = document.getElementById('pivot-span-sel');
  var tcolWrap      = document.getElementById('pivot-tcol-wrap');
  var tcolSel       = document.getElementById('pivot-tcol-sel');


  // Collect column names from the rendered table header.
  function getColumns() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead) return [];
    return Array.from(tbl.tHead.rows[0].cells)
      .map(function (th) { return th.textContent.trim(); })
      .filter(function (s) { return s.length > 0; });
  }

  function colOption(col) {
    var opt = document.createElement('option');
    opt.value = col; opt.textContent = col;
    return opt;
  }

  function makeColSelect(placeholder) {
    var sel = document.createElement('select');
    var ph = document.createElement('option');
    ph.value = ''; ph.textContent = placeholder;
    sel.appendChild(ph);
    getColumns().forEach(function (c) { sel.appendChild(colOption(c)); });
    sel.addEventListener('change', checkPivot);
    return sel;
  }

  // span= buckets one dimension, and a pivot's dimensions are the row groups
  // the reader has added.  With one row group the server takes it; with two it
  // needs tcol= to know which, so the column picker appears -- and is only
  // submitted -- when there is a choice to make.
  function syncBucket() {
    if (!spanSel || !tcolSel || !tcolWrap) return;
    var rowVals = Array.from(rowDimList.querySelectorAll('select'))
      .map(function (s) { return s.value; }).filter(Boolean);
    var chosen = tcolSel.value;
    tcolSel.textContent = '';
    rowVals.forEach(function (v) {
      var opt = document.createElement('option');
      opt.value = v; opt.textContent = v;
      if (v === chosen) opt.selected = true;
      tcolSel.appendChild(opt);
    });
    var needed = !!spanSel.value && rowVals.length > 1;
    tcolWrap.hidden  = !needed;
    tcolSel.disabled = !needed;
  }

  function addDimRow(container, label) {
    var row = document.createElement('div');
    row.className = 'pivot-dim-row';
    var sel = makeColSelect(label || '\u2014 column \u2014');
    var rm  = document.createElement('button');
    rm.type = 'button'; rm.className = 'btn-remove-pivot'; rm.textContent = '\u00d7';
    rm.addEventListener('click', function () { row.remove(); checkPivot(); syncBucket(); });
    sel.addEventListener('change', syncBucket);
    row.appendChild(sel); row.appendChild(rm);
    container.appendChild(row);
    checkPivot();
    return sel;
  }

  function autoAlias(col, fn) {
    if (!col) return '';
    if (fn === 'count' || fn === 'count_distinct') return fn === 'count' ? 'count' : col + '_distinct';
    return col + '_' + fn;
  }

  // A percentile is written into the function name -- p95 -- because the
  // measure spec is col:fn:as, with nowhere to put a level of its own.
  function percentileLevel(input) {
    var n = parseInt(input.value, 10);
    if (!isFinite(n)) return 95;
    return Math.min(100, Math.max(1, n));
  }

  function addMeasureRow() {
    var row = document.createElement('div');
    row.className = 'pivot-measure-row';

    var colSel = document.createElement('select');
    var ph = document.createElement('option'); ph.value = ''; ph.textContent = '\u2014 column \u2014';
    colSel.appendChild(ph);
    getColumns().forEach(function (c) { colSel.appendChild(colOption(c)); });

    var fnSel = document.createElement('select');
    [['sum','Sum'], ['count','Count'], ['avg','Average'], ['min','Min'],
     ['max','Max'], ['count_distinct','Count distinct'], ['median','Median'],
     ['stdev','Std dev'], ['first','First'], ['last','Last'], ['range','Range'],
     ['percentile','Percentile\u2026']].forEach(function (p) {
      var opt = document.createElement('option');
      opt.value = p[0]; opt.textContent = p[1];
      fnSel.appendChild(opt);
    });

    // The level a Percentile measure is taken at, shown only while that
    // function is selected.  Reading the value back clamps it, so the panel
    // cannot build a spec the server would refuse.
    var pctInp = document.createElement('input');
    pctInp.type = 'number'; pctInp.value = '95';
    pctInp.min = '1'; pctInp.max = '100';
    pctInp.className = 'pivot-pct-input';
    pctInp.title = 'Percentile level, 1 to 100';
    pctInp.setAttribute('aria-label', 'Percentile level');
    pctInp.style.display = 'none';

    // The function as the measure spec spells it.
    function fnValue() {
      return fnSel.value === 'percentile' ? 'p' + percentileLevel(pctInp) : fnSel.value;
    }

    var aliasInp = document.createElement('input');
    aliasInp.type = 'text'; aliasInp.placeholder = 'alias';

    var aliasLabel = document.createElement('span');
    aliasLabel.className = 'pivot-alias-label';
    aliasLabel.textContent = 'as';

    function refreshAlias() {
      pctInp.style.display = (fnSel.value === 'percentile') ? '' : 'none';
      if (!aliasInp.dataset.userEdited) {
        aliasInp.value = autoAlias(colSel.value, fnValue());
      }
      checkPivot();
    }
    colSel.addEventListener('change', refreshAlias);
    fnSel.addEventListener('change',  refreshAlias);
    pctInp.addEventListener('input',  refreshAlias);
    aliasInp.addEventListener('input', function () {
      aliasInp.dataset.userEdited = aliasInp.value ? '1' : '';
      checkPivot();
    });
    refreshAlias();

    var rm = document.createElement('button');
    rm.type = 'button'; rm.className = 'btn-remove-pivot'; rm.textContent = '\u00d7';
    rm.addEventListener('click', function () { row.remove(); checkPivot(); });

    row.appendChild(colSel); row.appendChild(fnSel);
    row.appendChild(pctInp);
    row.appendChild(aliasLabel); row.appendChild(aliasInp);
    row.appendChild(rm);
    measureList.appendChild(row);
    checkPivot();
  }

  function checkPivot() {
    var rowSelects = Array.from(rowDimList.querySelectorAll('select'));
    var hasRow = rowSelects.some(function (s) { return s.value; });
    var measures = Array.from(measureList.querySelectorAll('.pivot-measure-row'));
    var hasM = measures.some(function (row) {
      var fn    = row.querySelectorAll('select')[1].value;
      var alias = row.querySelector('input[type="text"]').value.trim();
      return alias.length > 0 && (fn === 'count' || row.querySelectorAll('select')[0].value);
    });
    btnDo.disabled = !(hasRow && hasM);
  }

  pivotForm.addEventListener('submit', function () {
    // Remove previously-generated dynamic pivot params.
    Array.from(pivotForm.querySelectorAll('[data-pivot-dyn]')).forEach(function (i) { i.remove(); });

    // Inject back= so pivot page can render a breadcrumb back to this view.
    (function () {
      var inp = document.createElement('input');
      inp.type = 'hidden'; inp.name = 'back'; inp.value = window.location.href;
      inp.setAttribute('data-pivot-dyn', '1');
      pivotForm.appendChild(inp);
      var lbl = document.createElement('input');
      lbl.type = 'hidden'; lbl.name = 'back_label'; lbl.value = 'Back to table';
      lbl.setAttribute('data-pivot-dyn', '1');
      pivotForm.appendChild(lbl);
    }());

    function addHidden(name, val) {
      var inp = document.createElement('input');
      inp.type = 'hidden'; inp.name = name; inp.value = val;
      inp.setAttribute('data-pivot-dyn', '1');
      pivotForm.appendChild(inp);
    }

    // rows= (comma-joined)
    var rowVals = Array.from(rowDimList.querySelectorAll('select'))
      .map(function (s) { return s.value; }).filter(Boolean);
    if (rowVals.length) addHidden('rows', rowVals.join(','));

    // cols= (comma-joined, optional)
    var colVals = Array.from(colDimList.querySelectorAll('select'))
      .map(function (s) { return s.value; }).filter(Boolean);
    if (colVals.length) addHidden('cols', colVals.join(','));

    // m=col:fn:alias (one per measure)
    Array.from(measureList.querySelectorAll('.pivot-measure-row')).forEach(function (row) {
      var sels  = row.querySelectorAll('select');
      var col   = sels[0].value;
      var fnSel = sels[1];
      var fn    = fnSel.value === 'percentile'
        ? 'p' + percentileLevel(row.querySelector('input[type="number"]'))
        : fnSel.value;
      var alias = row.querySelector('input[type="text"]').value.trim();
      if (!alias) return;
      if (fn !== 'count' && !col) return;
      addHidden('m', col + ':' + fn + ':' + alias);
    });

    // totals=1
    if (chkTotals && chkTotals.checked) addHidden('totals', '1');

    // The bucket column (tcol=) is only worth sending when more than one row
    // group makes the choice real; syncBucket has already disabled it
    // otherwise, so a hidden disabled select submits nothing.
    syncBucket();
  });

  document.getElementById('btn-add-pivot-row').addEventListener('click', function () {
    addDimRow(rowDimList, '\u2014 row \u2014');
  });
  document.getElementById('btn-add-pivot-col').addEventListener('click', function () {
    addDimRow(colDimList, '\u2014 column \u2014');
  });
  document.getElementById('btn-add-pivot-measure').addEventListener('click', addMeasureRow);

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
    if (!panel.hidden && rowDimList.childElementCount === 0) {
      addDimRow(rowDimList, '\u2014 row \u2014');
      addMeasureRow();
    }
    syncBucket();
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });
}());
