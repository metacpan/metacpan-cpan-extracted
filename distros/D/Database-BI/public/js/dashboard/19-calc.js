// ---------------------------------------------------------------------------
// Calculated columns panel
// ---------------------------------------------------------------------------
(function () {
  var btnOpen   = document.getElementById('btn-calc');
  var panel     = document.getElementById('calc-panel');
  if (!btnOpen || !panel) return;

  var nameInp   = document.getElementById('calc-name-inp');
  var exprInp   = document.getElementById('calc-expr-inp');
  var btnSave   = document.getElementById('btn-save-calc');
  var btnClose  = document.getElementById('btn-cancel-calc');
  var listEl    = document.getElementById('calc-field-list');

  var lspec     = biPageSpec();


  var NAME_RE = /^[A-Za-z_][A-Za-z0-9_]*$/;

  function checkSaveEnabled() {
    btnSave.disabled = !(NAME_RE.test(nameInp.value.trim()) && exprInp.value.trim().length > 0);
  }
  nameInp.addEventListener('input', checkSaveEnabled);
  exprInp.addEventListener('input', checkSaveEnabled);

  function renderList(fields) {
    listEl.innerHTML = '';
    if (!fields || !Object.keys(fields).length) {
      listEl.innerHTML = '<p class="graph-panel-desc" style="margin:0 0 0.4rem">No saved fields yet.</p>';
      return;
    }
    Object.keys(fields).sort().forEach(function(n) {
      var row = document.createElement('div');
      row.style.cssText = 'display:flex;align-items:center;gap:0.5rem;margin-bottom:0.3rem;font-size:0.87rem';
      var badge = document.createElement('code');
      badge.style.cssText = 'flex:0 0 auto;background:var(--badge-bg,#e8eef5);padding:0.1rem 0.4rem;border-radius:3px';
      badge.textContent = n + ' = ' + fields[n];
      var del = document.createElement('button');
      del.type = 'button'; del.className = 'btn-secondary'; del.textContent = '\u00d7';
      del.style.cssText = 'flex:0 0 auto;padding:0.1rem 0.5rem;font-size:0.8rem';
      del.title = 'Delete ' + n;
      del.addEventListener('click', function() {
        fetch('/calc/delete', {
          method:'POST',
          headers:{'Content-Type':'application/x-www-form-urlencoded'},
          body:'l=' + encodeURIComponent(lspec) + '&name=' + encodeURIComponent(n)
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
    fetch('/calc/list?l=' + encodeURIComponent(lspec))
      .then(function(r){ return r.json(); })
      .then(function(j){ renderList(j.fields || {}); })
      .catch(function(){ renderList({}); });
  }

  btnSave.addEventListener('click', function() {
    var n = nameInp.value.trim();
    var e = exprInp.value.trim();
    if (!NAME_RE.test(n) || !e) return;
    fetch('/calc/save', {
      method:'POST',
      headers:{'Content-Type':'application/x-www-form-urlencoded'},
      body:'l=' + encodeURIComponent(lspec) + '&name=' + encodeURIComponent(n) + '&expr=' + encodeURIComponent(e)
    }).then(function(r){ return r.json(); }).then(function(j){
      if (j.ok) { nameInp.value = ''; exprInp.value = ''; checkSaveEnabled(); loadList(); location.reload(); }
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
