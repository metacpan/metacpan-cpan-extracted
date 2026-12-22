// ---------------------------------------------------------------------------
// Refresh button -- reload the page so the server re-reads the source file(s)
// ---------------------------------------------------------------------------
(function () {
  var btn = document.getElementById('btn-refresh');
  if (!btn) return;
  btn.addEventListener('click', function () { location.reload(); });
}());

// ---------------------------------------------------------------------------
// Print buttons -- Print: the header row and every row of the view, not just
// this page of it (the rows come from GET /export?format=json with the view's
// own parameters, laid out with the table's columns and sort); Print shown:
// only the rows this page shows; PDF: the server lays out every row, for views
// too large for the browser.  Each prints under a heading naming the view's
// filters and time range, from a table that only the printed page shows.
// ---------------------------------------------------------------------------
(function () {
  var btn      = document.getElementById('btn-print');
  var btnShown = document.getElementById('btn-print-shown');
  var btnPdf   = document.getElementById('btn-print-pdf');
  var status   = document.getElementById('print-status');
  if (!btn) return;
  var buttons = [btn, btnShown, btnPdf].filter(Boolean);
  var labels  = buttons.map(function (b) { return b.innerHTML; });
  // Past this many rows the reader is asked first: laying out a table of
  // that size takes the browser a long time, and it prints hundreds of
  // pages, so a PDF made by the server is offered instead.  The count is
  // known only once the rows are here (no page shows a total), so the
  // question comes after the fetch, before the table is built.
  var PRINT_CONFIRM_ROWS = 10000;

  function say(msg) { if (status) status.textContent = msg; }

  function busy(on, text) {
    buttons.forEach(function (b, i) {
      b.disabled  = on;
      b.innerHTML = on && b === text.button ? text.html : labels[i];
    });
  }

  function cellText(v) {
    if (v === null || v === undefined) return '';
    if (typeof v === 'object') return JSON.stringify(v);
    return String(v);
  }

  // The heading the server wrote for this view (data-heading): its name, then
  // its filters, time range and duplicate setting, then when it was printed.
  function heading(extra) {
    var tbl = document.getElementById('bi-table');
    var h   = { title: '', lines: [] };
    try {
      var parsed = JSON.parse(tbl.getAttribute('data-heading') || '');
      if (parsed && typeof parsed === 'object') h = parsed;
    } catch (e) { /* no heading: the table alone */ }
    var box = document.createElement('div');
    box.className = 'print-heading';
    var title = document.createElement('h1');
    title.textContent = h.title || document.title;
    box.appendChild(title);
    (h.lines || []).concat(extra || [], ['Printed ' + new Date().toLocaleString()]).forEach(function (l) {
      var p = document.createElement('p');
      p.textContent = l;
      box.appendChild(p);
    });
    return box;
  }

  function build(columns, texts, extra) {
    var old = document.getElementById('bi-print');
    if (old) old.parentNode.removeChild(old);
    var wrap  = document.createElement('div');
    wrap.id   = 'bi-print';
    wrap.appendChild(heading(extra));
    var table = document.createElement('table');
    var head  = table.createTHead().insertRow();
    columns.forEach(function (c) {
      var th = document.createElement('th');
      th.textContent = c;
      head.appendChild(th);
    });
    var body = table.createTBody();
    var frag = document.createDocumentFragment();
    texts.forEach(function (t) {
      var tr = document.createElement('tr');
      t.forEach(function (v) {
        var td = document.createElement('td');
        td.textContent = v;
        tr.appendChild(td);
      });
      frag.appendChild(tr);
    });
    body.appendChild(frag);
    wrap.appendChild(table);
    document.body.appendChild(wrap);
    return texts.length;
  }

  function printNow(n, what) {
    document.body.classList.add('bi-printing');
    say('Printing ' + n + ' ' + (what || 'row') + (n === 1 ? '' : 's') + '.');
    window.print();
  }

  function done() {
    document.body.classList.remove('bi-printing');
    var old = document.getElementById('bi-print');
    if (old) old.parentNode.removeChild(old);
  }
  window.addEventListener('afterprint', done);

  // Every row, made into a PDF by the server, in the table's columns and sort.
  function pdf() {
    var params = biViewParams();
    params.set('format', 'pdf');
    var state = window.biTableState ? window.biTableState() : null;
    if (state) {
      state.columns.forEach(function (c) { params.append('xcol', c); });
      if (state.sortCol !== null) {
        params.set('sort', state.sortCol);
        params.set('dir', state.sortAsc ? 'asc' : 'desc');
      }
    }
    busy(true, { button: btnPdf || btn, html: '&#x2193; Making PDF&hellip;' });
    say('');
    return fetch('/export?' + params.toString(), { headers: { Accept: 'application/pdf' } })
      .then(function (r) {
        if (!r.ok) return r.text().then(function (t) { return Promise.reject(t || ('HTTP ' + r.status)); });
        return r.blob();
      })
      .then(function (blob) {
        var a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = ((document.title || 'view').split(/\s+\u2014\s+/)[0].replace(/[^A-Za-z0-9_.-]+/g, '_') || 'view') + '.pdf';
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
        setTimeout(function () { URL.revokeObjectURL(a.href); }, 60000);
        say('PDF made.');
      })
      .catch(function (err) {
        say(typeof err === 'string' ? err : 'The PDF could not be made.');
      })
      .finally(function () { busy(false, {}); });
  }

  btn.addEventListener('click', function () {
    busy(true, { button: btn, html: '&#x2399; Preparing&hellip;' });
    say('');
    var params = biViewParams();
    params.set('format', 'json');
    fetch('/export?' + params.toString(), { headers: { Accept: 'application/json' } })
      .then(function (r) {
        if (!r.ok) return Promise.reject('The rows could not be read (HTTP ' + r.status + ').');
        return r.json();
      })
      .then(function (rows) {
        if (!Array.isArray(rows)) return Promise.reject('The rows could not be read.');
        if (rows.length > PRINT_CONFIRM_ROWS) {
          if (window.confirm('This view has ' + rows.length + ' rows, which is a lot of pages and may '
              + 'take the browser a while to lay out.\n\nOK makes a PDF on the server instead. '
              + 'Cancel lets you choose again.')) {
            return pdf();
          }
          if (!window.confirm('Print all ' + rows.length + ' rows from the browser anyway?')) {
            done();
            say('Not printed. Filter the view to print fewer rows.');
            return;
          }
        }
        var state   = window.biTableState ? window.biTableState() : null;
        var columns = state && state.columns.length ? state.columns
                    : (rows.length ? Object.keys(rows[0]) : []);
        var texts = rows.map(function (r) {
          return columns.map(function (c) { return cellText(r[c]); });
        });
        if (state && state.sortCol !== null) {
          var at = columns.indexOf(state.sortCol);
          if (at >= 0) {
            var cmp = biValueComparator(texts.map(function (t) { return t[at]; }), state.sortAsc);
            texts.sort(function (a, b) { return cmp(a[at], b[at]); });
          }
        }
        printNow(build(columns, texts, [texts.length + ' row' + (texts.length === 1 ? '' : 's')]));
      })
      .catch(function (err) {
        done();
        say(typeof err === 'string' ? err : 'The rows could not be read.');
      })
      .finally(function () { busy(false, {}); });
  });

  if (btnShown) btnShown.addEventListener('click', function () {
    var shown = window.biShownRows ? window.biShownRows() : { columns: [], rows: [] };
    var paged = document.getElementById('bi-table').getAttribute('data-paged') === '1';
    printNow(build(shown.columns, shown.rows,
      [shown.rows.length + ' row' + (shown.rows.length === 1 ? '' : 's') + ' shown'
        + (paged ? ' (this page of the view only)' : '')]), 'row shown');
  });

  if (btnPdf) btnPdf.addEventListener('click', function () { pdf(); });
}());

// ---------------------------------------------------------------------------
// Copy-link button -- copies the current URL (including all ?f= params) to the clipboard
// ---------------------------------------------------------------------------
(function () {
  var btn = document.getElementById('btn-copy-link');
  if (!btn) return;
  btn.addEventListener('click', function () {
    var url = location.href;
    // navigator.clipboard is available only in secure contexts (HTTPS or localhost).
    // Fall back to the legacy execCommand path for plain HTTP deployments.
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(url).then(function () { showCopied(); }, function () { fallbackCopy(url); });
    } else {
      fallbackCopy(url);
    }
    function fallbackCopy(text) {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.style.cssText = 'position:fixed;top:-9999px;left:-9999px;opacity:0';
      document.body.appendChild(ta);
      ta.focus();
      ta.select();
      try { document.execCommand('copy'); } catch (e) { /* ignore */ }
      document.body.removeChild(ta);
      showCopied();
    }
    function showCopied() {
      var orig = btn.innerHTML;
      btn.innerHTML = '&#x2714; Copied';
      btn.classList.add('btn-copy-link--copied');
      setTimeout(function () {
        btn.innerHTML = orig;
        btn.classList.remove('btn-copy-link--copied');
      }, 2000);
    }
  });
}());

// Filter bar - per-chip remove and apply-new-filter
// ---------------------------------------------------------------------------
(function () {
  // Remove one active filter chip.
  document.querySelectorAll('.chip-remove').forEach(function (btn) {
    btn.addEventListener('click', function () {
      var chip = btn.closest('[data-spec]');
      var spec = chip ? chip.getAttribute('data-spec') : '';
      if (!spec) return;
      var u = new URL(location.href);
      var kept = u.searchParams.getAll('f').filter(function (v) { return v !== spec; });
      u.searchParams.delete('f');
      kept.forEach(function (v) { u.searchParams.append('f', v); });
      location.href = u.toString();
    });
  });

  // Remove one cross-row column chip.  Its spec is not an f= filter, so it has
  // a button of its own rather than being read by the loop above.  Removing the
  // last one drops by=/order= with it: without a cs= they shape nothing, and
  // leaving them would make the next column inherit a partition the reader
  // thought they had removed.
  document.querySelectorAll('.chip-remove-cs').forEach(function (btn) {
    btn.addEventListener('click', function () {
      var chip = btn.closest('[data-cs]');
      var spec = chip ? chip.getAttribute('data-cs') : '';
      if (!spec) return;
      var u = new URL(location.href);
      var kept = u.searchParams.getAll('cs').filter(function (v) { return v !== spec; });
      u.searchParams.delete('cs');
      kept.forEach(function (v) { u.searchParams.append('cs', v); });
      if (!kept.length) {
        u.searchParams.delete('by');
        u.searchParams.delete('order');
      }
      location.href = u.toString();
    });
  });

  // Apply a new filter condition from the quick-filter bar.
  var applyBtn = document.getElementById('dash-f-apply');
  if (applyBtn) {
    var quickColSel = document.getElementById('dash-f-col');
    var quickOpSel  = document.getElementById('dash-f-op');
    var quickVal    = document.getElementById('dash-f-val');
    var quickNum    = document.getElementById('dash-f-num');
    var quickDate   = document.getElementById('dash-f-date');
    var quickFrom   = document.getElementById('dash-f-from');
    var quickSep    = document.getElementById('dash-f-range-sep');
    var quickTo     = document.getElementById('dash-f-to');

    var Q_OPS_STRING  = [['eq','equals'],['ne','not equal to'],['contains','matches'],['starts','starts with'],['empty','is empty'],['notempty','is not empty']];
    var Q_OPS_NUMERIC = [['eq','equals'],['ne','not equals'],['lt','<'],['le','<='],['gt','>'],['ge','>='],['between','between'],['empty','is empty'],['notempty','is not empty']];
    var Q_OPS_DATE    = [['eq','on date'],['ne','not on date'],['lt','before'],['le','on or before'],['gt','after'],['ge','on or after'],['between','date range'],['empty','is empty'],['notempty','is not empty']];

    var quickColType = 'string';

    function rebuildQuickOps(ops, keepOp) {
      quickOpSel.innerHTML = '';
      ops.forEach(function (pair) {
        var opt = document.createElement('option');
        opt.value = pair[0]; opt.textContent = pair[1];
        quickOpSel.appendChild(opt);
      });
      quickOpSel.value = keepOp || ops[0][0];
    }

    function toggleQuickInputs() {
      var op        = quickOpSel.value;
      var isBetween = op === 'between';
      var isUnary   = op === 'empty' || op === 'notempty';
      var isDate    = quickColType === 'date';
      var isNumeric = quickColType === 'numeric';
      var isRange   = (isDate || isNumeric) && isBetween;
      quickVal.style.display  = (!isDate && !isNumeric && !isUnary) ? '' : 'none';
      quickNum.style.display  = (isNumeric && !isUnary && !isBetween) ? '' : 'none';
      quickDate.style.display = (isDate && !isUnary && !isBetween)  ? '' : 'none';
      quickFrom.style.display = isRange                             ? '' : 'none';
      quickSep.style.display  = isRange                             ? '' : 'none';
      quickTo.style.display   = isRange                             ? '' : 'none';
    }

    function applyQuickDateRange(col) {
      biSetDateRange(col, [quickDate, quickFrom, quickTo]);
    }

    quickColSel.addEventListener('change', function () {
      var col = quickColSel.value;
      quickColType = col ? biDetectColType(col) : 'string';
      var ops = quickColType === 'date' ? Q_OPS_DATE
              : quickColType === 'numeric' ? Q_OPS_NUMERIC
              : Q_OPS_STRING;
      rebuildQuickOps(ops, quickOpSel.value);
      biRangeInputs([quickFrom, quickTo], quickColType);
      if (quickColType === 'date') applyQuickDateRange(col);
      toggleQuickInputs();
    });
    quickOpSel.addEventListener('change', toggleQuickInputs);
    toggleQuickInputs();
    quickFrom.addEventListener('change', function () { if (quickFrom.value && quickFrom.type === 'date') quickTo.min = quickFrom.value; });
    quickTo.addEventListener('change',   function () { if (quickTo.value && quickTo.type === 'date')   quickFrom.max = quickTo.value; });

    applyBtn.addEventListener('click', function () {
      var col = quickColSel.value;
      var op  = quickOpSel.value;
      if (!col || !op) return;
      var val;
      if (op === 'between') {
        var from = quickFrom.value;
        var to   = quickTo.value;
        if (!from || !to) return;
        val = from + ':' + to;
      } else if (quickColType === 'date' && quickDate.style.display !== 'none') {
        val = quickDate.value;
      } else if (quickColType === 'numeric' && quickNum.style.display !== 'none') {
        val = quickNum.value;
      } else {
        val = quickVal.value;
      }
      var u = new URL(location.href);
      u.searchParams.append('f', col + ':' + op + ':' + val);
      location.href = u.toString();
    });
    quickVal.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') applyBtn.click();
    });
    quickNum.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') applyBtn.click();
    });
  }
}());

// ---------------------------------------------------------------------------
// Relative time range
//
// The named window travels in the URL as range= and rcol=, and the server
// resolves it on every request, so the view stays relative wherever it is
// carried to.  Nothing here computes a date: the resolved bounds are rendered
// into each option, and they are used for one thing only -- telling the reader
// which windows the data cannot answer, using the column's own earliest and
// latest value from /api/range.
// ---------------------------------------------------------------------------
(function () {
  var presetSel = document.getElementById('dash-range-preset');
  var colSel    = document.getElementById('dash-range-col');
  var applyBtn  = document.getElementById('dash-range-apply');
  if (!presetSel || !colSel || !applyBtn) return;

  var addPanel = document.getElementById('dash-add-filter');
  var spec     = addPanel ? addPanel.getAttribute('data-spec') : '';
  var viewQs   = addPanel ? (addPanel.getAttribute('data-range-qs') || '') : '';

  function go(name, col) {
    var u = new URL(location.href);
    if (name && col) {
      u.searchParams.set('range', name);
      u.searchParams.set('rcol', col);
    } else {
      u.searchParams.delete('range');
      u.searchParams.delete('rcol');
    }
    location.href = u.toString();
  }

  // The windows that follow the data (the first decade in it, and so on) are
  // worked out by /api/range from the column's own earliest and latest day.
  // They are applied as ordinary filters on that column, ge the start and le the
  // end, so every page, chart and export reads them as it reads any filter, and
  // a link keeps the dates it was made with.
  var anchored = {};

  function goAnchored(w, col) {
    var u = new URL(location.href);
    u.searchParams.delete('range');
    u.searchParams.delete('rcol');
    u.searchParams.delete('page');
    var keep = u.searchParams.getAll('f').filter(function (f) {
      return f.indexOf(col + ':ge:') !== 0 && f.indexOf(col + ':le:') !== 0;
    });
    u.searchParams.delete('f');
    keep.forEach(function (f) { u.searchParams.append('f', f); });
    u.searchParams.append('f', col + ':ge:' + w.lo);
    u.searchParams.append('f', col + ':le:' + w.hi);
    location.href = u.toString();
  }

  function ask(name, col) {
    if (!name)       { go('', '');  return; }
    if (!col)        { colSel.focus(); return; }
    if (name.indexOf('data_') === 0) {
      if (anchored[name]) goAnchored(anchored[name], col);
      return;
    }
    go(name, col);
  }

  // A window that ends before the column's earliest value, or starts after its
  // latest, has no rows to show.  /api/range answers from the whole dataset, so
  // the menu can say so before the reader picks it rather than after.
  function boundPresets() {
    anchored = {};
    Array.from(presetSel.options).forEach(function (o) {
      o.disabled = o.value.indexOf('data_') === 0;
      o.removeAttribute('title');
    });

    var col = colSel.value;
    if (!col || !spec) return;

    fetch('/api/range?l=' + encodeURIComponent(spec) + '&col=' + encodeURIComponent(col) + viewQs)
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (!d || !d.min || !d.max) return;
        (d.windows || []).forEach(function (w) {
          var o = Array.from(presetSel.options).find(function (x) { return x.value === w.name; });
          if (!o) return;
          anchored[w.name] = w;
          o.disabled = false;
          o.title = w.lo + ' to ' + w.hi;
        });
        var min = String(d.min).slice(0, 10);
        var max = String(d.max).slice(0, 10);
        Array.from(presetSel.options).forEach(function (o) {
          var lo = o.getAttribute('data-lo');
          var hi = o.getAttribute('data-hi');
          if (!lo || !hi) return;
          if (hi.slice(0, 10) < min || lo.slice(0, 10) > max) {
            o.disabled = true;
            o.title = 'No rows in this window: ' + col + ' runs from ' + min + ' to ' + max;
          }
        });
      })
      .catch(function () {});
  }

  // A range needs a column.  The server lists only the date and time
  // columns, so the first one is preselected: the common case is one click
  // rather than two.
  if (!colSel.value && colSel.options.length > 1) colSel.selectedIndex = 1;

  presetSel.addEventListener('change', function () {
    ask(presetSel.value, colSel.value);
  });
  colSel.addEventListener('change', boundPresets);
  applyBtn.addEventListener('click', function () {
    ask(presetSel.value, colSel.value);
  });

  var chip = document.getElementById('chip-remove-range');
  if (chip) chip.addEventListener('click', function () { go('', ''); });

  boundPresets();
}());

// Dedup button -- toggle d=1 in the URL and reload
// ---------------------------------------------------------------------------
(function () {
  var btn = document.getElementById('btn-dedup');
  if (!btn) return;
  btn.addEventListener('click', function () {
    var u = new URL(location.href);
    if (u.searchParams.get('d')) { u.searchParams.delete('d'); }
    else                         { u.searchParams.set('d', '1'); }
    location.href = u.toString();
  });
}());
