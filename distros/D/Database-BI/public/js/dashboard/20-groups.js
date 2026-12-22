// ---------------------------------------------------------------------------
// Group values panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-groups');
  var panel     = document.getElementById('groups-panel');
  if (!btnOpen || !panel) return;

  var colSel      = document.getElementById('groups-col-sel');
  var existingEl  = document.getElementById('groups-existing');
  var addRow      = document.getElementById('groups-add-row');
  var addBtnRow   = document.getElementById('groups-add-btn-row');
  var nameInp     = document.getElementById('groups-name-inp');
  var valsInp     = document.getElementById('groups-vals-inp');
  var btnSaveGrp  = document.getElementById('btn-save-group');
  var btnAddGrp   = document.getElementById('btn-add-group');
  var btnClose    = document.getElementById('btn-cancel-groups');

  var lspec = biPageSpec();


  function getUniqueVals(col) {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !col) return [];
    var hdrs = Array.from(tbl.tHead.rows[0].cells).map(function(th){ return th.textContent.trim(); });
    var idx  = hdrs.indexOf(col);
    if (idx < 0) return [];
    var seen = {};
    Array.from(tbl.tBodies[0].rows).forEach(function(r){
      var v = (r.cells[idx] || {}).textContent;
      if (v && v.trim()) seen[v.trim()] = 1;
    });
    return Object.keys(seen).sort();
  }

  function renderExisting(groups, col) {
    existingEl.innerHTML = '';
    if (!groups || !Object.keys(groups).length) {
      existingEl.innerHTML = '<p class="graph-panel-desc" style="margin:0 0 0.4rem">No groups defined for this column yet.</p>';
      return;
    }
    Object.keys(groups).sort().forEach(function(gname) {
      var row = document.createElement('div');
      row.style.cssText = 'display:flex;align-items:flex-start;gap:0.5rem;margin-bottom:0.4rem;font-size:0.87rem';
      var badge = document.createElement('span');
      badge.style.cssText = 'flex:1 1 auto';
      badge.innerHTML = '<strong>' + gname.replace(/&/g,'&amp;').replace(/</g,'&lt;') + '</strong>: '
        + (groups[gname]||[]).map(function(v){
            return '<code style="background:var(--badge-bg,#e8eef5);padding:0.05rem 0.3rem;border-radius:2px">'
              + v.replace(/&/g,'&amp;').replace(/</g,'&lt;') + '</code>';
          }).join(' ');
      var del = document.createElement('button');
      del.type = 'button'; del.className = 'btn-secondary'; del.textContent = '\u00d7';
      del.style.cssText = 'flex:0 0 auto;padding:0.1rem 0.5rem;font-size:0.8rem';
      del.title = 'Delete group ' + gname;
      del.addEventListener('click', function() {
        fetch('/groups/delete', {
          method:'POST',
          headers:{'Content-Type':'application/x-www-form-urlencoded'},
          body:'l=' + encodeURIComponent(lspec) + '&col=' + encodeURIComponent(col) + '&group=' + encodeURIComponent(gname)
        }).then(function(r){ return r.json(); }).then(function(j){
          if (j.ok) loadForCol(col);
          else alert('Error: ' + (j.error||'unknown'));
        });
      });
      row.appendChild(badge); row.appendChild(del);
      existingEl.appendChild(row);
    });
  }

  function loadForCol(col) {
    existingEl.innerHTML = '';
    addRow.hidden = true;
    addBtnRow.hidden = true;
    if (!col || !lspec) return;
    fetch('/groups/list?l=' + encodeURIComponent(lspec) + '&col=' + encodeURIComponent(col))
      .then(function(r){ return r.json(); })
      .then(function(j){
        renderExisting(j.groups || {}, col);
        addBtnRow.hidden = false;
      })
      .catch(function(){ renderExisting({}, col); addBtnRow.hidden = false; });
  }

  colSel.addEventListener('change', function(){ loadForCol(colSel.value); });

  btnAddGrp && btnAddGrp.addEventListener('click', function(){
    nameInp.value = ''; valsInp.value = '';
    // Suggest unique values
    var uniq = getUniqueVals(colSel.value);
    if (uniq.length && uniq.length <= 30) {
      valsInp.placeholder = uniq.slice(0,10).join('\n') + (uniq.length > 10 ? '\n...' : '');
    }
    addRow.hidden = false;
    nameInp.focus();
  });

  btnSaveGrp && btnSaveGrp.addEventListener('click', function(){
    var col   = colSel.value;
    var gname = nameInp.value.trim();
    var vals  = valsInp.value.split('\n').map(function(v){ return v.trim(); }).filter(Boolean);
    if (!col || !gname || !vals.length) return;
    fetch('/groups/save', {
      method:'POST',
      headers:{'Content-Type':'application/x-www-form-urlencoded'},
      body:'l=' + encodeURIComponent(lspec)
        + '&col='   + encodeURIComponent(col)
        + '&group=' + encodeURIComponent(gname)
        + '&values='+ encodeURIComponent(vals.join('\n'))
    }).then(function(r){ return r.json(); }).then(function(j){
      if (j.ok) { addRow.hidden = true; loadForCol(col); }
      else alert('Error: ' + (j.error||'unknown'));
    });
  });

  btnOpen.addEventListener('click', function() {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
  });

  btnClose && btnClose.addEventListener('click', function(){ panel.hidden = true; });
}());
