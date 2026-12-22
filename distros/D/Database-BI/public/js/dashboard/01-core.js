// The view's left source (l=), put on the page by the template as the data-left-spec
// of #bi-page so no script has a template value written into it.  '' when the
// view has none.
function biPageSpec() {
  var el = document.getElementById('bi-page');
  return el ? (el.getAttribute('data-left-spec') || '') : '';
}

// One toolbar panel open at a time.  BI_PANELS is the only list of them:
// opening a panel calls biClosePanels(itself), which hides every other one.
// Merge, Combine and Export disable their own button while their panel is
// open, so closing one of those from here hands its button back.
var BI_PANELS = ['ask-panel', 'join-panel', 'combine-panel', 'export-panel',
  'graph-panel', 'pie-panel', 'heatmap-panel', 'bar-panel', 'stacked-panel',
  'scatter-panel', 'combo-panel', 'treemap-panel', 'histogram-panel',
  'delta-panel', 'cross-row-panel', 'wordcloud-panel', 'folder-panel', 'pivot-panel',
  'calc-panel', 'groups-panel', 'dates-panel', 'lookups-panel',
  'extract-panel', 'save-analysis-panel', 'map-panel'];
var BI_PANEL_OPENERS = { 'join-panel': 'btn-add-db', 'combine-panel': 'btn-combine',
  'delta-panel': 'btn-delta', 'export-panel': 'btn-export-open' };
function biClosePanels(keep) {
  BI_PANELS.forEach(function (id) {
    var p = document.getElementById(id);
    if (!p || p === keep || p.hidden) return;
    p.hidden = true;
    var b = BI_PANEL_OPENERS[id] && document.getElementById(BI_PANEL_OPENERS[id]);
    if (b) b.disabled = false;
    // An open Combine panel takes over file drops; a closed one gives them back.
    if (id === 'combine-panel') {
      window.__biDropLabel    = null;
      window.__biDropCallback = null;
    }
  });
}

// parseAccounting is defined at module scope (outside any IIFE) so it is
// accessible from all script blocks on this page -- the sort block uses it for
// numeric column detection, and the graph panel's isNumericVal delegates to it.

// biViewParams() -> URLSearchParams
// The parameters that make this view, for a request that reads its rows
// (Export saves them, Print prints them).  l= comes from the join form, since
// /view/<table> has none in its URL; the rest reflect the rendered view, so
// they are read from the URL.  A new view parameter is added here.
function biViewParams() {
  var params = new URLSearchParams();
  var lInp = document.querySelector('#join-form input[name="l"]');
  if (lInp) params.set('l', lInp.value);

  var urlP = new URLSearchParams(location.search);
  urlP.getAll('j').forEach(function (v) { params.append('j', v); });
  if (urlP.get('jtype')) params.set('jtype', urlP.get('jtype'));
  urlP.getAll('c').forEach(function (v) { params.append('c', v); });
  urlP.getAll('f').forEach(function (v) { params.append('f', v); });
  if (urlP.get('d')) params.set('d', '1');
  if (urlP.get('srccol')) params.set('srccol', urlP.get('srccol'));
  // A relative range travels as itself, so the rows are the ones this view is
  // showing rather than the ones a frozen date pair would match.
  if (urlP.get('range')) params.set('range', urlP.get('range'));
  if (urlP.get('rcol'))  params.set('rcol',  urlP.get('rcol'));
  // The time bucket an aggregated view was showing travels the same way, so
  // the rows hold the bucket column the page drew rather than the raw
  // timestamps behind it.
  ['span', 'tcol', 'as'].forEach(function (k) {
    if (urlP.get(k)) params.set(k, urlP.get(k));
  });
  // A cross-row column is part of the view too, so the rows hold the column
  // the table is showing rather than the rows it was worked out from.  All
  // three repeat (several columns, one order each), so they travel as lists.
  // So is a lookup turned on or off for this view (lk=, nolk=).
  ['cs', 'order', 'by', 'lk', 'nolk'].forEach(function (k) {
    urlP.getAll(k).forEach(function (v) { params.append(k, v); });
  });
  return params;
}

// Scan the rendered rows of a named column and return {min, max} ISO dates,
// or null when the column has no parseable date values.
// Used as an instant first estimate; /api/range supplies the full-dataset answer.
function biDateRangeDOM(colName) {
  var tbl = document.getElementById('bi-table');
  if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return null;
  var headers = Array.from(tbl.tHead.rows[0].cells);
  var colIdx  = -1;
  for (var i = 0; i < headers.length; i++) {
    if (headers[i].textContent.trim() === colName) { colIdx = i; break; }
  }
  if (colIdx < 0) return null;
  var isoRE = /^(\d{4})-(\d{2})-(\d{2})$/;
  var mdyRE = /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/;
  var dates = [];
  Array.from(tbl.tBodies[0].rows).forEach(function (r) {
    var cell = r.cells[colIdx];
    if (!cell) return;
    var v = cell.textContent.trim();
    var m;
    if (isoRE.test(v)) {
      dates.push(v);
    } else if ((m = mdyRE.exec(v))) {
      dates.push(m[3] + '-' + ('0' + m[1]).slice(-2) + '-' + ('0' + m[2]).slice(-2));
    }
  });
  if (!dates.length) return null;
  dates.sort();
  return { min: dates[0], max: dates[dates.length - 1] };
}

// Apply {min, max} to an array of date inputs.
function biApplyRange(inputs, range) {
  var lo = range ? range.min : '';
  var hi = range ? range.max : '';
  inputs.forEach(function (inp) { inp.min = lo; inp.max = hi; });
}

// Type the [from, to] boxes of a between for a column of colType: two
// numbers for a number column (a range of years, say), two dates otherwise.
// Switching type drops the bounds the other type set, which mean nothing in
// the new one; a box that already has its type is left alone, value and all.
function biRangeInputs(inputs, colType) {
  var type = colType === 'numeric' ? 'number' : 'date';
  inputs.forEach(function (inp, i) {
    if (inp.type === type) return;
    inp.value = '';
    inp.removeAttribute('min');
    inp.removeAttribute('max');
    inp.type = type;
    inp.placeholder = type === 'number' ? (i ? 'to' : 'from') : '';
    inp.setAttribute('aria-label', (i ? 'To ' : 'From ') + (type === 'number' ? 'number' : 'date'));
  });
}

// Set min/max on date inputs for colName: disable inputs while fetching the
// full-dataset range from /api/range so the calendar can't open with a
// page-only estimate; re-enable (with correct min/max) when the response
// arrives.  Falls back to the DOM estimate on fetch error.
function biSetDateRange(colName, inputs) {
  var domRange = biDateRangeDOM(colName);
  var spec = (document.getElementById('dash-add-filter') || {}).dataset;
  var lSpec = spec ? (spec.spec || '') : '';
  var viewQs = spec ? (spec.rangeQs || '') : '';
  if (!lSpec || !colName) {
    biApplyRange(inputs, domRange);
    return;
  }
  inputs.forEach(function (inp) { inp.disabled = true; inp.title = 'Loading date range\u2026'; });
  fetch('/api/range?l=' + encodeURIComponent(lSpec) + '&col=' + encodeURIComponent(colName) + viewQs)
    .then(function (r) { return r.ok ? r.json() : null; })
    .then(function (d) {
      biApplyRange(inputs, (d && d.min && d.max) ? d : domRange);
      inputs.forEach(function (inp) { inp.disabled = false; inp.title = ''; });
    })
    .catch(function () {
      biApplyRange(inputs, domRange);
      inputs.forEach(function (inp) { inp.disabled = false; inp.title = ''; });
    });
}

// Detect the data type of a named column by sampling the rendered table rows.
// Returns 'date', 'numeric', or 'string'.
function biDetectColType(colName) {
  var tbl = document.getElementById('bi-table');
  if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return 'string';
  var headers = Array.from(tbl.tHead.rows[0].cells);
  var colIdx  = -1;
  for (var i = 0; i < headers.length; i++) {
    if (headers[i].textContent.trim() === colName) { colIdx = i; break; }
  }
  if (colIdx < 0) return 'string';
  var rows = Array.from(tbl.tBodies[0].rows).slice(0, 30);
  var vals = rows.map(function (r) {
    return r.cells[colIdx] ? r.cells[colIdx].textContent.trim() : '';
  }).filter(function (v) { return v !== ''; });
  if (vals.length === 0) return 'string';
  var dateCnt = vals.filter(biIsDateText).length;
  if (dateCnt / vals.length >= 0.7) return 'date';
  var numCnt  = vals.filter(function (v) { return !isNaN(parseAccounting(v)); }).length;
  if (numCnt / vals.length >= 0.7) return 'numeric';
  return 'string';
}

(function () {
  var table     = document.getElementById('bi-table');
  if (!table) return;
  var chkTotals = document.getElementById('chk-totals');

  // SEL = 1: the checkbox column we inject is always cell 0 in each row, so
  // every data-column DOM cell index = headers-array index + SEL.
  var SEL = 1;

  // Inject the checkbox selector column into every existing row.
  (function injectSelCol() {
    var theadRow = table.querySelector('thead tr');
    var selTh = document.createElement('th');
    selTh.className = 'sel-th';
    theadRow.insertBefore(selTh, theadRow.firstChild);

    Array.from(table.querySelectorAll('tbody tr')).forEach(function (tr) {
      var selTd = document.createElement('td');
      selTd.className = 'sel-td';
      var chk = document.createElement('input');
      chk.type = 'checkbox';
      chk.className = 'row-chk';
      chk.title = 'Select this row';
      selTd.appendChild(chk);
      tr.insertBefore(selTd, tr.firstChild);
    });
  }());

  var headers    = Array.from(table.querySelectorAll('thead th:not(.sel-th)'));
  var dragSrcIdx = null;
  var sortColIdx = -1;
  var sortAsc    = true;
  var STORE_KEY  = 'bi:' + (table.dataset.table || '');

  // --- Selection state ---
  var selectedRows = new Set();  // Set of <tr> elements
  var selectedCols = new Set();  // Set of header indices (into headers[])
  var btnDel = document.getElementById('btn-delete-sel');

  // --- Persistence ---

  function loadState() {
    try { return JSON.parse(localStorage.getItem(STORE_KEY)) || {}; }
    catch (e) { return {}; }
  }

  function saveState() {
    try {
      localStorage.setItem(STORE_KEY, JSON.stringify({
        columns: headers.map(function (h) { return h.textContent.trim(); }),
        sortCol: sortColIdx >= 0 ? headers[sortColIdx].textContent.trim() : null,
        sortAsc: sortAsc,
        totals:  chkTotals ? chkTotals.checked : false
      }));
    } catch (e) {}
  }

  // --- Totals row ---

  // Builds (or rebuilds) a <tfoot> row with the sum of each all-numeric column.
  // Non-numeric columns are left blank; the first non-numeric cell shows "Total".
  // moveCol() operates on table.rows (which includes tfoot), so cell reordering
  // keeps the totals aligned automatically without requiring a rebuild on drag.
  function buildTotals() {
    var tbody  = table.tBodies[0];
    var rows   = Array.from(tbody.rows);
    var tfoot  = table.tFoot || table.createTFoot();
    while (tfoot.firstChild) tfoot.removeChild(tfoot.firstChild);
    var tr = tfoot.insertRow();
    // Placeholder cell for the selector column
    tr.insertCell().className = 'sel-td';
    headers.forEach(function (h, i) {
      var td   = tr.insertCell();
      var vals = rows.map(function (r) {
        return r.cells[i + SEL] ? r.cells[i + SEL].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      var isDate = vals.length > 0 && vals.every(function (v) {
        return biIsDateText(v);
      });
      var numeric = !isDate && vals.length > 0 && vals.every(function (v) {
        return !isNaN(parseAccounting(v));
      });
      if (numeric) {
        var sum    = vals.reduce(function (acc, v) { return acc + parseAccounting(v); }, 0);
        var hasDec = vals.some(function (v) { return /\.\d+/.test(v.replace(/[^0-9.]/g, '')); });
        td.textContent = hasDec ? sum.toFixed(2) : String(Math.round(sum));
        td.className   = 'totals-sum';
      }
      // Re-apply col-selected highlight to tfoot cells when totals are rebuilt
      if (selectedCols.has(i)) td.classList.add('col-selected');
    });
  }

  function removeTotals() {
    if (table.tFoot) table.deleteTFoot();
  }

  // --- Selection helpers ---

  function updateDeleteBtn() {
    if (!btnDel) return;
    var rCount = selectedRows.size;
    var cCount = selectedCols.size;
    if (rCount + cCount === 0) {
      btnDel.hidden = true;
      return;
    }
    btnDel.hidden = false;
    var parts = [];
    if (rCount) parts.push(rCount + ' row' + (rCount > 1 ? 's' : ''));
    if (cCount) parts.push(cCount + ' column' + (cCount > 1 ? 's' : ''));
    btnDel.title = 'Remove ' + parts.join(' and ') + ' from this view';
  }

  function setColHighlight(idx, on) {
    // Apply or remove col-selected class on body/foot cells only (not the header).
    Array.from(table.querySelectorAll('tbody tr, tfoot tr')).forEach(function (row) {
      var cell = row.cells[idx + SEL];
      if (cell) on ? cell.classList.add('col-selected') : cell.classList.remove('col-selected');
    });
  }

  function toggleColSel(idx) {
    if (selectedCols.has(idx)) {
      selectedCols.delete(idx);
      setColHighlight(idx, false);
    } else {
      selectedCols.add(idx);
      setColHighlight(idx, true);
    }
    updateDeleteBtn();
  }

  // The name a column is known by, for an announcement.
  function columnName(idx) {
    return headers[idx] ? headers[idx].textContent.trim() : '';
  }

  // A header is a control now, so what it does from the keyboard is said the
  // same way the canvas grips say what they did.  It is a live region rather
  // than a title: a title is read on hover, which a keyboard reader is not
  // doing.
  function announceTable(message) {
    var live = document.getElementById('table-live');
    if (live) live.textContent = message;
  }

  // The rows on this page are one page of several: sorting them would show the
  // page's rows in order, not the first rows of the sorted table.  So the
  // server sorts every row and the page is drawn again, from page 1.
  var PAGED = table.dataset.paged === '1';

  function headerName(idx) {
    var h = headers[idx];
    if (!h) return '';
    return h.dataset.col !== undefined ? h.dataset.col : h.textContent.trim();
  }

  function serverSort(idx, asc) {
    var url = new URL(location.href);
    url.searchParams.set('sort', headerName(idx));
    url.searchParams.set('dir', asc ? 'asc' : 'desc');
    url.searchParams.delete('page');
    return url.toString();
  }

  function showSort(idx, asc) {
    headers.forEach(function (h, i) {
      h.setAttribute('aria-sort', i === idx ? (asc ? 'ascending' : 'descending') : 'none');
    });
  }

  function sortColumn(th) {
    var idx = colIndex(th);
    if (sortColIdx === idx) { sortAsc = !sortAsc; }
    else { sortColIdx = idx; sortAsc = true; }
    if (PAGED) {
      saveState();
      announceTable('Sorting by ' + columnName(idx) + (sortAsc ? ' ascending' : ' descending'));
      location.assign(serverSort(sortColIdx, sortAsc));
      return;
    }
    sortByCol(sortColIdx, sortAsc);
    saveState();
    announceTable('Sorted by ' + columnName(idx) + (sortAsc ? ' ascending' : ' descending'));
  }

  function selectColumn(th) {
    var idx = colIndex(th);
    toggleColSel(idx);
    announceTable((selectedCols.has(idx) ? 'Selected column ' : 'Deselected column ')
      + columnName(idx));
  }

  function toggleRowSel(tr, checked) {
    var chk = tr.querySelector('.row-chk');
    if (chk) chk.checked = checked;
    if (checked) {
      selectedRows.add(tr);
      tr.classList.add('row-selected');
    } else {
      selectedRows.delete(tr);
      tr.classList.remove('row-selected');
    }
    updateDeleteBtn();
  }

  function deleteSelected() {
    // Delete rows first (simpler -- just remove the <tr> from the DOM).
    selectedRows.forEach(function (tr) { tr.parentNode.removeChild(tr); });
    selectedRows.clear();

    // Delete columns in descending index order so earlier indices stay valid.
    var colsDesc = Array.from(selectedCols).sort(function (a, b) { return b - a; });
    colsDesc.forEach(function (idx) {
      // Remove the <th> from thead.
      var th = headers[idx];
      if (th && th.parentNode) th.parentNode.removeChild(th);
      headers.splice(idx, 1);

      // Adjust the sorted column index.
      if      (sortColIdx === idx)   sortColIdx = -1;
      else if (sortColIdx > idx)     sortColIdx--;

      // Remove the corresponding <td> from every tbody row and the tfoot.
      Array.from(table.querySelectorAll('tbody tr, tfoot tr')).forEach(function (row) {
        var cell = row.cells[idx + SEL];
        if (cell) row.removeChild(cell);
      });
    });
    selectedCols.clear();

    // Reset aria-sort on remaining headers.
    headers.forEach(function (h, i) {
      h.setAttribute('aria-sort', i === sortColIdx ? (sortAsc ? 'ascending' : 'descending') : 'none');
    });

    // Update only the leading text node inside .record-count (join chips follow it).
    var countEl = document.querySelector('.record-count');
    if (countEl) {
      var remaining = table.querySelectorAll('tbody tr').length;
      // Walk child nodes to find the first Text node (the "N records" part).
      var textNode = null;
      countEl.childNodes.forEach(function (n) { if (!textNode && n.nodeType === Node.TEXT_NODE) textNode = n; });
      if (textNode) textNode.textContent = remaining + ' record' + (remaining !== 1 ? 's' : '');
    }

    if (chkTotals && chkTotals.checked) buildTotals();
    saveState();
    updateDeleteBtn();
  }

  // --- Column helpers ---

  function colIndex(th) { return headers.indexOf(th); }

  function moveCol(from, to) {
    // `from` and `to` are indices into headers[] (data columns only).
    // Each data column lives at DOM cell index + SEL to account for the
    // selector checkbox column at position 0.
    Array.from(table.rows).forEach(function (row) {
      var cells  = Array.from(row.children);
      var moving = cells[from + SEL];
      var target = cells[to   + SEL];
      if (!moving || !target) return;
      row.insertBefore(moving, from < to ? target.nextSibling : target);
    });
    var moved = headers.splice(from, 1)[0];
    headers.splice(to, 0, moved);
    if      (sortColIdx === from)                                  sortColIdx = to;
    else if (from < to && sortColIdx > from && sortColIdx <= to)   sortColIdx--;
    else if (from > to && sortColIdx >= to  && sortColIdx <  from) sortColIdx++;
    // Remap selectedCols indices after the move
    var newSel = new Set();
    selectedCols.forEach(function (idx) {
      if      (idx === from)                              newSel.add(to);
      else if (from < to && idx > from && idx <= to)     newSel.add(idx - 1);
      else if (from > to && idx >= to  && idx <  from)   newSel.add(idx + 1);
      else                                                newSel.add(idx);
    });
    selectedCols = newSel;
  }

  // --- Sort ---

  function sortByCol(idx, asc) {
    var tbody = table.tBodies[0];
    var rows  = Array.from(tbody.rows);
    function text(r) { return r.cells[idx + SEL] ? r.cells[idx + SEL].textContent.trim() : ''; }
    var cmp = biValueComparator(rows.map(text), asc);
    rows.sort(function (a, b) { return cmp(text(a), text(b)); });
    rows.forEach(function (r) { tbody.appendChild(r); });
    showSort(idx, asc);
  }

  // What Print needs to lay its rows out as the table shows them: the columns
  // in their order (a deleted column is gone), and the column sorted by.
  window.biTableState = function () {
    return {
      columns: headers.map(function (h) { return h.textContent.trim(); }),
      sortCol: sortColIdx >= 0 && headers[sortColIdx] ? headers[sortColIdx].textContent.trim() : null,
      sortAsc: sortAsc
    };
  };

  // The rows this page shows right now, as text, in the columns' order: the
  // rows left after any deleted by hand, in the order the sort gave.
  window.biShownRows = function () {
    var cols = headers.map(function (h) { return h.textContent.trim(); });
    var body = table.tBodies[0];
    var rows = Array.prototype.map.call(body ? body.rows : [], function (tr) {
      return cols.map(function (c, i) {
        var cell = tr.cells[i + SEL];
        return cell ? cell.textContent.trim() : '';
      });
    });
    return { columns: cols, rows: rows };
  };

  // --- Restore saved state on load ---

  (function restore() {
    var state = loadState();

    if (state.columns && state.columns.length) {
      var currentNames = headers.map(function (h) { return h.textContent.trim(); });
      var inSaved = {};
      state.columns.forEach(function (n) { inSaved[n] = true; });
      var reconciled = state.columns.filter(function (n) {
        return currentNames.indexOf(n) !== -1;
      });
      currentNames.forEach(function (n) {
        if (!inSaved[n]) reconciled.push(n);
      });

      for (var i = 0; i < reconciled.length; i++) {
        var name = reconciled[i];
        var cur  = -1;
        headers.forEach(function (h, j) { if (h.textContent.trim() === name) cur = j; });
        if (cur !== -1 && cur !== i) moveCol(cur, i);
      }
    }

    var serverCol = table.dataset.sortCol;
    if (serverCol !== undefined) {
      // The server sorted every row before cutting this page: show that sort,
      // and remember it, but leave the rows in the order they came.
      headers.forEach(function (h, i) { if (headerName(i) === serverCol) sortColIdx = i; });
      if (sortColIdx !== -1) {
        sortAsc = table.dataset.sortDir !== 'desc';
        showSort(sortColIdx, sortAsc);
        saveState();
      }
    } else if (state.sortCol) {
      var idx = -1;
      headers.forEach(function (h, i) {
        if (h.textContent.trim() === state.sortCol) idx = i;
      });
      if (idx !== -1) {
        sortColIdx = idx;
        sortAsc    = state.sortAsc !== false;
        // A remembered sort on a table of several pages is asked of the server,
        // once: a URL that already names a sort it did not apply (a column it
        // does not have) is left as it is.
        if (PAGED) {
          if (!new URLSearchParams(location.search).has('sort')) {
            location.replace(serverSort(sortColIdx, sortAsc));
            return;
          }
          sortColIdx = -1;
        } else {
          sortByCol(sortColIdx, sortAsc);
        }
      }
    }

    if (state.totals && chkTotals) {
      chkTotals.checked = true;
      buildTotals();
    }
  }());

  if (chkTotals) {
    chkTotals.addEventListener('change', function () {
      if (chkTotals.checked) buildTotals(); else removeTotals();
      saveState();
    });
  }

  // --- Event listeners ---

  // Column header: plain click = sort; Ctrl+click = toggle column selection.
  headers.forEach(function (th) {
    th.addEventListener('click', function (e) {
      if (dragSrcIdx !== null) return;
      if (e.ctrlKey || e.metaKey) {
        // Ctrl/Cmd+click: select/deselect the column (does not sort).
        selectColumn(th);
        return;
      }
      sortColumn(th);
    });

    // The same control from the keyboard.  A columnheader is not a button, so
    // the browser does not activate it by itself: Enter and Space are handled
    // here, Shift+Left/Right is the keyboard equivalent of the drag that moves
    // the column, and the live region says which of them happened.
    th.addEventListener('keydown', function (e) {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        if (e.ctrlKey || e.metaKey) { selectColumn(th); } else { sortColumn(th); }
        return;
      }

      var delta = 0;
      if (e.shiftKey && e.key === 'ArrowLeft')  delta = -1;
      if (e.shiftKey && e.key === 'ArrowRight') delta =  1;
      if (!delta) return;

      e.preventDefault();
      var from = colIndex(th);
      var to   = from + delta;
      if (from < 0 || to < 0 || to >= headers.length) return;

      moveCol(from, to);
      saveState();
      announceTable('Moved ' + columnName(to) + ' to column ' + (to + 1)
        + ' of ' + headers.length);
    });

    th.addEventListener('dragstart', function (e) {
      dragSrcIdx = colIndex(th);
      e.dataTransfer.effectAllowed = 'move';
      setTimeout(function () { th.classList.add('dragging'); }, 0);
    });

    th.addEventListener('dragend', function () {
      th.classList.remove('dragging');
      headers.forEach(function (h) { h.classList.remove('drag-over'); });
      dragSrcIdx = null;
    });

    th.addEventListener('dragover', function (e) {
      e.preventDefault();
      e.dataTransfer.dropEffect = 'move';
      headers.forEach(function (h) { h.classList.remove('drag-over'); });
      if (colIndex(th) !== dragSrcIdx) th.classList.add('drag-over');
    });

    th.addEventListener('dragleave', function () {
      th.classList.remove('drag-over');
    });

    th.addEventListener('drop', function (e) {
      e.preventDefault();
      var toIdx = colIndex(th);
      if (dragSrcIdx !== null && dragSrcIdx !== toIdx) {
        moveCol(dragSrcIdx, toIdx);
        saveState();
      }
      headers.forEach(function (h) { h.classList.remove('drag-over'); });
    });
  });

  // Row checkboxes: toggle row selection.
  table.addEventListener('change', function (e) {
    var chk = e.target;
    if (!chk.classList.contains('row-chk')) return;
    var tr = chk.closest('tr');
    if (tr) toggleRowSel(tr, chk.checked);
  });

  // Delete button: remove selected rows and columns.
  if (btnDel) {
    btnDel.addEventListener('click', function () {
      if (selectedRows.size + selectedCols.size === 0) return;
      deleteSelected();
    });
  }

  // Delete key removes selected rows/columns without needing the button.
  document.addEventListener('keydown', function (e) {
    if (e.key !== 'Delete') return;
    if (selectedRows.size + selectedCols.size === 0) return;
    // Suppress if focus is inside a text-editable element (but not a checkbox).
    var el  = document.activeElement;
    var tag = el && el.tagName;
    if (tag === 'TEXTAREA' || tag === 'SELECT') return;
    if (tag === 'INPUT' && el.type !== 'checkbox' && el.type !== 'radio') return;
    e.preventDefault();
    deleteSelected();
  });

  // Add a title hint to data column headers: what a pointer does, and what the
  // same control does from the keyboard.
  headers.forEach(function (th) {
    th.title = (th.title ? th.title + '\n' : '') +
               'Click to sort | Ctrl+click to select column | Shift+Left/Right or click and drag to move the column';
  });
}());

// ---------------------------------------------------------------------------
// Join / filter panel
// ---------------------------------------------------------------------------
(function () {
  var btnAdd      = document.getElementById('btn-add-db');
  var panel       = document.getElementById('join-panel');
  if (!btnAdd || !panel) return;

  var btnCancel    = document.getElementById('btn-cancel-join');
  var btnDo        = document.getElementById('btn-do-join');
  var rightTblSel  = document.getElementById('right-table-sel');
  var rightPathInp = document.getElementById('right-path-inp');
  var leftKeySel   = document.getElementById('left-key-sel');
  var rightKeySel  = document.getElementById('right-key-sel');
  var joinDesc     = document.getElementById('join-desc');
  var filterRows   = document.getElementById('filter-rows');
  var joinForm     = document.getElementById('join-form');
  var currentLabel = panel.dataset.currentLabel || 'current table';

  // Column tracking -- kept in sync as right-table columns load.
  var allColumns = Array.from(leftKeySel.options)
      .slice(1).map(function (o) { return o.value; });

  var rightSpec  = '';
  var rightLabel = '';
  var joinSpec   = '';

  // Operator definitions -- three sets, chosen by column type.
  var OPS_STRING  = [['eq','equals'],['ne','not equal to'],['contains','matches'],['starts','starts with'],['empty','is empty'],['notempty','is not empty']];
  var OPS_NUMERIC = [['eq','equals'],['ne','not equals'],['lt','<'],['le','<='],['gt','>'],['ge','>='],['between','between'],['empty','is empty'],['notempty','is not empty']];
  var OPS_DATE    = [['eq','on date'],['ne','not on date'],['lt','before'],['le','on or before'],['gt','after'],['ge','on or after'],['between','date range'],['empty','is empty'],['notempty','is not empty']];
  var OPS = OPS_STRING; // default for join panel (kept for external callers)

  // --- Filter row management ---

  function populateColSelect(sel, current) {
    var prev = current !== undefined ? current : sel.value;
    sel.innerHTML = '<option value="">&mdash; column &mdash;</option>';
    allColumns.forEach(function (col) {
      var opt = document.createElement('option');
      opt.value = col; opt.textContent = col;
      sel.appendChild(opt);
    });
    sel.value = prev;
  }

  function updateFilterCols(additionalCols) {
    (additionalCols || []).forEach(function (col) {
      if (allColumns.indexOf(col) === -1) allColumns.push(col);
    });
    document.querySelectorAll('#filter-rows .filter-col-sel').forEach(function (sel) {
      populateColSelect(sel);
    });
  }

  function addFilterRow(prefill) {
    prefill = prefill || {};
    var row    = document.createElement('div');
    row.className = 'filter-row';

    var colSel = document.createElement('select');
    colSel.className = 'filter-col-sel';
    populateColSelect(colSel, prefill.col || '');

    var opSel = document.createElement('select');
    opSel.className = 'filter-op-sel';

    var rowColType = 'string';

    function rebuildRowOps(ops, keepOp) {
      opSel.innerHTML = '';
      // "is one of" is never offered, but a link (a map's unplotted rows)
      // can bring one; keep it, or reopening the panel would turn it into eq.
      if (keepOp === 'in') ops = ops.concat([['in', 'is one of']]);
      // Likewise the Delta button's "differs from", whose value is a column.
      if (keepOp === 'differ') ops = ops.concat([['differ', 'differs from']]);
      ops.forEach(function (pair) {
        var opt = document.createElement('option');
        opt.value = pair[0]; opt.textContent = pair[1];
        opSel.appendChild(opt);
      });
      opSel.value = keepOp || ops[0][0];
    }

    function applyRowDateRange(col) {
      biSetDateRange(col, [dateInp, fromInp, toInp]);
    }

    // Pre-build ops with prefill column type if known, otherwise string.
    var initialOps = OPS_STRING;
    if (prefill.col) {
      rowColType  = biDetectColType(prefill.col);
      initialOps  = rowColType === 'date' ? OPS_DATE
                  : rowColType === 'numeric' ? OPS_NUMERIC
                  : OPS_STRING;
      if (rowColType === 'date') applyRowDateRange(prefill.col);
    }
    rebuildRowOps(initialOps, prefill.op || 'eq');

    var valInp = document.createElement('input');
    valInp.type = 'text';
    valInp.className = 'filter-val-inp';
    valInp.placeholder = 'value';
    valInp.value = (prefill.op !== 'between' && (prefill.op === 'in' || (rowColType !== 'date' && rowColType !== 'numeric')) && prefill.val !== undefined) ? prefill.val : '';

    var numInp = document.createElement('input');
    numInp.type = 'number';
    numInp.className = 'filter-num-inp';
    numInp.placeholder = 'number';
    numInp.style.display = 'none';
    if (rowColType === 'numeric' && prefill.op !== 'in' && prefill.val !== undefined) numInp.value = prefill.val;

    var dateInp = document.createElement('input');
    dateInp.type = 'date';
    dateInp.className = 'filter-date-inp';
    dateInp.style.display = 'none';
    if (rowColType === 'date' && prefill.op !== 'between' && prefill.op !== 'in' && prefill.val) dateInp.value = prefill.val;

    var fromInp = document.createElement('input');
    fromInp.type = 'date';
    fromInp.className = 'filter-from-inp';
    fromInp.style.display = 'none';

    var sepSpan = document.createElement('span');
    sepSpan.textContent = '\u2014';
    sepSpan.className = 'filter-range-sep';
    sepSpan.style.cssText = 'display:none;font-size:0.82rem;color:var(--muted, #666)';

    var toInp = document.createElement('input');
    toInp.type = 'date';
    toInp.className = 'filter-to-inp';
    toInp.style.display = 'none';

    // A between on a number column takes two numbers, on a date column two
    // dates: the same pair of boxes, typed to suit.  Set before a prefill,
    // which a date box would refuse.
    biRangeInputs([fromInp, toInp], rowColType);

    if (prefill.op === 'between' && prefill.val) {
      var bparts = prefill.val.split(':');
      fromInp.value = bparts[0] || '';
      toInp.value   = bparts[1] || '';
    }

    function toggleValInp() {
      var op        = opSel.value;
      var isBetween = op === 'between';
      var isUnary   = op === 'empty' || op === 'notempty';
      var isList    = op === 'in';
      var isDate    = rowColType === 'date' && !isList;
      var isNumeric = rowColType === 'numeric' && !isList;
      var isRange   = (isDate || isNumeric) && isBetween;
      valInp.style.display  = (!isDate && !isNumeric && !isUnary) ? '' : 'none';
      numInp.style.display  = (isNumeric && !isUnary && !isBetween) ? '' : 'none';
      dateInp.style.display = (isDate && !isUnary && !isBetween)  ? '' : 'none';
      fromInp.style.display = isRange                             ? '' : 'none';
      sepSpan.style.display = isRange                             ? '' : 'none';
      toInp.style.display   = isRange                             ? '' : 'none';
      checkApply();
    }

    colSel.addEventListener('change', function () {
      rowColType = colSel.value ? biDetectColType(colSel.value) : 'string';
      var ops = rowColType === 'date' ? OPS_DATE
              : rowColType === 'numeric' ? OPS_NUMERIC
              : OPS_STRING;
      rebuildRowOps(ops, opSel.value);
      biRangeInputs([fromInp, toInp], rowColType);
      if (rowColType === 'date') applyRowDateRange(colSel.value);
      toggleValInp();
      checkApply();
    });
    opSel.addEventListener('change', toggleValInp);
    toggleValInp();
    fromInp.addEventListener('change', function () { if (fromInp.value && fromInp.type === 'date') toInp.min   = fromInp.value; });
    toInp.addEventListener('change',   function () { if (toInp.value && toInp.type === 'date')   fromInp.max = toInp.value;   });

    var rmBtn = document.createElement('button');
    rmBtn.type = 'button';
    rmBtn.className = 'btn-remove-filter';
    rmBtn.textContent = 'x';
    rmBtn.addEventListener('click', function () { row.remove(); checkApply(); });

    row.appendChild(colSel);
    row.appendChild(opSel);
    row.appendChild(valInp);
    row.appendChild(numInp);
    row.appendChild(dateInp);
    row.appendChild(fromInp);
    row.appendChild(sepSpan);
    row.appendChild(toInp);
    row.appendChild(rmBtn);
    filterRows.appendChild(row);
    checkApply();
  }

  document.getElementById('btn-add-filter').addEventListener('click', function () {
    addFilterRow();
  });

  // --- Join config ---

  function loadRightColumns(spec, label) {
    var url;
    if (spec.indexOf('table:') === 0) {
      url = '/api/columns?table=' + encodeURIComponent(spec.slice(6));
    } else if (spec.indexOf('path:') === 0) {
      url = '/api/columns?path=' + encodeURIComponent(spec.slice(5));
    } else if (spec.indexOf('redis:') === 0 || spec.indexOf('mariadb:') === 0) {
      url = '/api/columns?spec=' + encodeURIComponent(spec);
    } else { return; }

    rightSpec  = spec;
    rightLabel = label;
    rightKeySel.disabled  = true;
    rightKeySel.innerHTML = '<option value="">Loading...</option>';

    fetch(url)
      .then(function (r) { return r.json(); })
      .then(function (data) {
        var cols = data.columns || [];
        rightKeySel.innerHTML = '<option value="">&mdash; select a column &mdash;</option>';
        cols.forEach(function (col) {
          var opt = document.createElement('option');
          opt.value = col; opt.textContent = col;
          rightKeySel.appendChild(opt);
        });
        rightKeySel.disabled = cols.length === 0;
        updateFilterCols(cols);
        updateJoinDesc();
      })
      .catch(function () {
        rightKeySel.innerHTML = '<option value="">Could not load columns</option>';
      });
  }

  rightTblSel.addEventListener('change', function () {
    if (!this.value) return;
    rightPathInp.value = '';
    loadRightColumns(this.value, this.options[this.selectedIndex].textContent.trim());
  });

  var pathTimer;
  rightPathInp.addEventListener('input', function () {
    var val = this.value.trim();
    rightTblSel.value = '';
    clearTimeout(pathTimer);
    if (!val) { rightSpec = ''; rightLabel = ''; updateJoinDesc(); return; }
    pathTimer = setTimeout(function () {
      var isRedis = val.indexOf('redis:') === 0;
      var isMariadb = val.indexOf('mariadb:') === 0;
      var spec  = (isRedis || isMariadb) ? val : 'path:' + val;
      var fname = isMariadb ? val.replace(/^.*\//, '') : isRedis
        ? val.replace(/\|.*/, '').replace(/^redis:/, '')
        : (val.replace(/.*[/\\]/, '').replace(/\.[^.]+$/, '') || val);
      loadRightColumns(spec, fname);
    }, 500);
  });

  function updateJoinDesc() {
    var lk = leftKeySel.value;
    var rk = rightKeySel.value;
    if (rightSpec && lk && rk) {
      joinDesc.textContent =
        'Add columns from "' + rightLabel + '" to "' + currentLabel +
        '" by matching ' + currentLabel + '.' + lk + ' with ' + rightLabel + '.' + rk +
        '. Every row in "' + currentLabel + '" is kept; rows with no match in "' +
        rightLabel + '" will have empty values for the new columns.';
      joinDesc.hidden = false;
      joinSpec = rightSpec + '|' + lk + '|' + rk;
    } else {
      joinDesc.hidden = true;
      joinSpec = '';
    }
    checkApply();
  }

  leftKeySel.addEventListener('change',  updateJoinDesc);
  rightKeySel.addEventListener('change', updateJoinDesc);

  // --- Apply button gate ---

  function checkApply() {
    var hasJoin   = !!joinSpec;
    var hasFilter = Array.from(
      document.querySelectorAll('#filter-rows .filter-col-sel')
    ).some(function (sel) { return sel.value; });
    btnDo.disabled = !(hasJoin || hasFilter);
  }

  // --- Form submission ---

  joinForm.addEventListener('submit', function (e) {
    // Remove previously-generated dynamic inputs.
    Array.from(joinForm.querySelectorAll('[data-dyn]')).forEach(function (i) { i.remove(); });
    // Remove the preserved f inputs -- we'll re-add from filter rows below.
    Array.from(joinForm.querySelectorAll('.f-preserved')).forEach(function (i) { i.remove(); });

    // Add new join spec if valid.
    if (joinSpec) {
      var jInp = document.createElement('input');
      jInp.type = 'hidden'; jInp.name = 'j';
      jInp.setAttribute('data-dyn', '1');
      jInp.value = joinSpec;
      joinForm.appendChild(jInp);
    }

    // Collect filter rows and add f inputs.
    var hasFilter = false;
    document.querySelectorAll('#filter-rows .filter-row').forEach(function (row) {
      var col = row.querySelector('.filter-col-sel').value;
      var op  = row.querySelector('.filter-op-sel').value;
      if (!col || !op) return;
      var val;
      if (op === 'between') {
        var fromEl = row.querySelector('.filter-from-inp');
        var toEl   = row.querySelector('.filter-to-inp');
        val = (fromEl && toEl) ? fromEl.value + ':' + toEl.value : ':';
      } else {
        var numEl  = row.querySelector('.filter-num-inp');
        var dateEl = row.querySelector('.filter-date-inp');
        var txtEl  = row.querySelector('.filter-val-inp');
        if (numEl && numEl.style.display !== 'none')  { val = numEl.value;  }
        else if (dateEl && dateEl.style.display !== 'none') { val = dateEl.value; }
        else { val = (txtEl && txtEl.style.display !== 'none') ? txtEl.value : ''; }
      }
      var fInp = document.createElement('input');
      fInp.type = 'hidden'; fInp.name = 'f';
      fInp.setAttribute('data-dyn', '1');
      fInp.value = col + ':' + op + ':' + val;
      joinForm.appendChild(fInp);
      hasFilter = true;
    });

    if (!joinSpec && !hasFilter) {
      e.preventDefault();
    }
  });

  // --- Open/close ---

  btnAdd.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden    = false;
    btnAdd.disabled = true;
    // Pre-populate filter rows from server-rendered filter state.
    if (filterRows.childElementCount === 0) {
      try {
        var saved = window.__biFilters || [];
        saved.forEach(function (f) { addFilterRow(f); });
      } catch (ex) {}
    }
  });

  btnCancel.addEventListener('click', function () {
    panel.hidden    = true;
    btnAdd.disabled = false;
    resetPanel();
  });

  function resetPanel() {
    rightTblSel.value     = '';
    rightPathInp.value    = '';
    rightKeySel.innerHTML = '<option value="">&mdash; select a database first &mdash;</option>';
    rightKeySel.disabled  = true;
    leftKeySel.value      = '';
    joinDesc.hidden       = true;
    joinSpec = ''; rightSpec = ''; rightLabel = '';
    filterRows.innerHTML  = '';
    checkApply();
  }

  // --- Clear filters link ---

  var btnClear = document.getElementById('btn-clear-filters');
  if (btnClear) {
    btnClear.addEventListener('click', function (e) {
      e.preventDefault();
      var u = new URL(location.href);
      u.searchParams.delete('f');
      // A relative range is a filter of this view, so clearing the filters
      // clears it too rather than leaving an invisible window in force.
      u.searchParams.delete('range');
      u.searchParams.delete('rcol');
      location.href = u.toString();
    });
  }
}());
