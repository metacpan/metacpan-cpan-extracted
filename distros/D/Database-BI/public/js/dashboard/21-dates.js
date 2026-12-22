// ---------------------------------------------------------------------------
// Date format panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-dates');
  var panel     = document.getElementById('dates-panel');
  if (!btnOpen || !panel) return;

  var colSel   = document.getElementById('dates-col-sel');
  var patSel   = document.getElementById('dates-pat-sel');
  var timeSel  = document.getElementById('dates-time-sel');
  var btnSave  = document.getElementById('btn-save-date');
  var btnClose = document.getElementById('btn-cancel-dates');
  var listEl   = document.getElementById('dates-list');
  var btnYtd   = document.getElementById('btn-dates-ytd');
  var btnQtd   = document.getElementById('btn-dates-qtd');
  var btnMtd   = document.getElementById('btn-dates-mtd');

  var lspec = biPageSpec();


  function pad2(n) { return n < 10 ? '0' + n : '' + n; }

  function isoDate(y, m, d) {
    return y + '-' + pad2(m) + '-' + pad2(d);
  }

  function lastDayOfMonth(y, m) {
    return new Date(y, m, 0).getDate(); // day 0 of next month = last day of this month
  }

  function applyPeriodFilter(ge, le) {
    var col = colSel.value;
    if (!col) return;
    // Build a new URL from the current page, appending the two f= filters.
    var url = new URL(window.location.href);
    url.searchParams.append('f', col + ':ge:' + ge);
    url.searchParams.append('f', col + ':le:' + le);
    window.location.href = url.toString();
  }

  function checkSaveEnabled() {
    var hasCol = !!colSel.value;
    btnSave.disabled = !hasCol;
    if (btnYtd) { btnYtd.disabled = !hasCol; btnQtd.disabled = !hasCol; btnMtd.disabled = !hasCol; }
  }
  colSel.addEventListener('change', checkSaveEnabled);

  if (btnYtd) {
    btnYtd.addEventListener('click', function() {
      var now = new Date();
      var y = now.getFullYear();
      applyPeriodFilter(isoDate(y, 1, 1), isoDate(y, now.getMonth() + 1, now.getDate()));
    });
    btnQtd.addEventListener('click', function() {
      var now = new Date();
      var y = now.getFullYear(), m = now.getMonth() + 1; // 1-12
      var qstart = [1, 1, 1, 4, 4, 4, 7, 7, 7, 10, 10, 10][m - 1];
      applyPeriodFilter(isoDate(y, qstart, 1), isoDate(y, m, now.getDate()));
    });
    btnMtd.addEventListener('click', function() {
      var now = new Date();
      var y = now.getFullYear(), m = now.getMonth() + 1;
      applyPeriodFilter(isoDate(y, m, 1), isoDate(y, m, now.getDate()));
    });
  }

  // A saved pattern is either the date string it has always been or, for a
  // column with a clock time, { date, time } -- the shapes /dates/list reports.
  function patternLabel(pat) {
    if (!pat) return '';
    if (typeof pat === 'string') return pat;
    return (pat.date + ' ' + (pat.time || '')).trim();
  }

  function renderList(dates) {
    listEl.innerHTML = '';
    if (!dates || !Object.keys(dates).length) {
      listEl.innerHTML = '<p class="graph-panel-desc" style="margin:0 0 0.4rem">No formats saved yet.</p>';
      return;
    }
    Object.keys(dates).sort().forEach(function(col) {
      var row = document.createElement('div');
      row.style.cssText = 'display:flex;align-items:center;gap:0.5rem;margin-bottom:0.3rem;font-size:0.87rem';
      var badge = document.createElement('code');
      badge.style.cssText = 'flex:0 0 auto;background:var(--badge-bg,#e8eef5);padding:0.1rem 0.4rem;border-radius:3px';
      badge.textContent = col + ' \u2192 ' + patternLabel(dates[col]);
      var del = document.createElement('button');
      del.type = 'button'; del.className = 'btn-secondary'; del.textContent = '\u00d7';
      del.style.cssText = 'flex:0 0 auto;padding:0.1rem 0.5rem;font-size:0.8rem';
      del.title = 'Remove format for ' + col;
      del.addEventListener('click', function() {
        fetch('/dates/delete', {
          method:'POST',
          headers:{'Content-Type':'application/x-www-form-urlencoded'},
          body:'l=' + encodeURIComponent(lspec) + '&col=' + encodeURIComponent(col)
        }).then(function(r){ return r.json(); }).then(function(j){
          if (j.ok) { loadList(); location.reload(); }
          else alert('Error: ' + (j.error||'unknown'));
        });
      });
      row.appendChild(badge); row.appendChild(del);
      listEl.appendChild(row);
    });
  }

  function loadList() {
    if (!lspec) return;
    fetch('/dates/list?l=' + encodeURIComponent(lspec))
      .then(function(r){ return r.json(); })
      .then(function(j){ renderList(j.patterns || {}); })
      .catch(function(){ renderList({}); });
  }

  btnSave.addEventListener('click', function() {
    var col = colSel.value;
    var pat = patSel.value;
    if (!col || !pat) return;
    // time= is what makes the column a timestamp rather than a date; without it
    // the saved value is the date pattern string it has always been.
    var body = 'l=' + encodeURIComponent(lspec) + '&col=' + encodeURIComponent(col)
             + '&pattern=' + encodeURIComponent(pat);
    if (timeSel && timeSel.value) body += '&time=' + encodeURIComponent(timeSel.value);
    fetch('/dates/save', {
      method:'POST',
      headers:{'Content-Type':'application/x-www-form-urlencoded'},
      body: body
    }).then(function(r){ return r.json(); }).then(function(j){
      if (j.ok) { loadList(); location.reload(); }
      else alert('Error: ' + (j.error||'unknown'));
    });
  });

  btnOpen.addEventListener('click', function() {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
    if (!panel.hidden) loadList();
  });

  btnClose && btnClose.addEventListener('click', function(){ panel.hidden = true; });
}());
