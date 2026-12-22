// ---------------------------------------------------------------------------
// Cross-row columns panel
// ---------------------------------------------------------------------------
//
// The reader picks a number column, a function, a name and the order the rows
// are read in; the script composes the one cs= spec the URL takes and submits
// the view with it.  The columns already computed stay in the form as hidden
// inputs, so adding a second one adds to the view rather than replacing it.
(function () {
  var btnOpen = document.getElementById('btn-cross-row');
  var panel   = document.getElementById('cross-row-panel');
  if (!btnOpen || !panel) return;

  var form      = document.getElementById('cross-row-form');
  var btnDo     = document.getElementById('btn-do-cross-row');
  var btnCancel = document.getElementById('btn-cancel-cross-row');
  var colSel    = document.getElementById('cross-row-col-sel');
  var fnSel     = document.getElementById('cross-row-fn-sel');
  var winField  = document.getElementById('cross-row-window-field');
  var winInp    = document.getElementById('cross-row-window-inp');
  var aliasInp  = document.getElementById('cross-row-alias-inp');
  var orderSel  = document.getElementById('cross-row-order-sel');
  var dirSel    = document.getElementById('cross-row-dir-sel');
  var bySel     = document.getElementById('cross-row-by-sel');


  var aliasTouched = false;

  function fnMeta() {
    var opt = fnSel.options[fnSel.selectedIndex];
    return {
      arg:   !!opt && opt.getAttribute('data-arg')   === '1',
      order: !!opt && opt.getAttribute('data-order') === '1'
    };
  }

  // A column name has to be usable in an expression and in a URL, and the
  // column it comes from may hold anything at all ("Unit price ($)"), so the
  // suggestion is reduced to letters, digits and underscores.
  function slug(text) {
    var s = String(text || '').toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
    if (!s) return 'value';
    if (/^[0-9]/.test(s)) s = 'c_' + s;
    return s;
  }

  function check() {
    var m = fnMeta();
    winField.hidden = !m.arg;
    winInp.required = m.arg;
    if (!aliasTouched) aliasInp.value = colSel.value ? slug(colSel.value + '_' + fnSel.value) : '';
    var ok = !!colSel.value
          && /^[A-Za-z_][A-Za-z0-9_]*$/.test(aliasInp.value)
          && (!m.arg || parseInt(winInp.value, 10) > 0)
          && (!m.order || !!orderSel.value);
    btnDo.disabled = !ok;
    btnDo.title = ok ? '' : 'Choose a number column, a function and a column name';
  }

  // The pass reads numbers, so a column of names is offered but off.  The
  // options are rendered by the server, which is what the panel has without
  // this script; the table decides which of them can be read.
  function markNumericColumns() {
    var tbl = document.querySelector('table[data-table]') || document.querySelector('table');
    if (!tbl || !tbl.tHead || !tbl.tBodies[0]) return;
    var headers = Array.from(tbl.tHead.rows[0].cells).map(function (th) { return th.textContent.trim(); });
    var rows    = Array.from(tbl.tBodies[0].rows);
    var numeric = {};
    headers.forEach(function (name, idx) {
      if (!name) return;
      var vals = rows.map(function (r) {
        return r.cells[idx] ? r.cells[idx].textContent.trim() : '';
      }).filter(function (v) { return v !== ''; });
      numeric[name] = vals.length > 0 && vals.every(function (v) {
        return !isNaN(parseAccounting(v));
      });
    });
    Array.from(colSel.options).forEach(function (opt) {
      if (opt.value) opt.disabled = !numeric[opt.value];
    });
  }

  // The panel edits parameters of the view it is open on, so its controls start
  // where the view already is: the partition and the read order it is using.
  // A partition of several columns has no matching option, so it is shown as a
  // value of its own rather than silently replaced by the first column.
  function initFromView() {
    var currentBy = bySel.getAttribute('data-current') || '';
    if (currentBy) {
      var known = Array.from(bySel.options).some(function (o) { return o.value === currentBy; });
      if (!known) {
        var extra = document.createElement('option');
        extra.value = currentBy;
        extra.textContent = currentBy + ' (current)';
        bySel.appendChild(extra);
      }
      bySel.value = currentBy;
    }

    var currentOrder = orderSel.getAttribute('data-current') || '';
    if (currentOrder) {
      var parts   = currentOrder.split(':');
      var column  = parts[0] || '';
      var matches = Array.from(orderSel.options).some(function (o) { return o.value === column; });
      // Same reason as by=: a view can be ordered by a column that is not in
      // this list -- a calculated one, say -- and reopening the panel must not
      // quietly reorder it.
      if (!matches && column) {
        var ord = document.createElement('option');
        ord.value = column;
        ord.textContent = column + ' (current)';
        orderSel.appendChild(ord);
        matches = true;
      }
      if (matches) {
        orderSel.value = column;
        dirSel.value = (parts[1] === 'desc') ? 'desc' : 'asc';
      }
    }
  }

  function addHidden(name, val) {
    var inp = document.createElement('input');
    inp.type = 'hidden';
    inp.name = name;
    inp.value = val;
    inp.setAttribute('data-cross-row-dyn', '1');
    form.appendChild(inp);
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden = !panel.hidden;
    if (!panel.hidden) {
      markNumericColumns();
      initFromView();
      check();
    }
  });

  btnCancel && btnCancel.addEventListener('click', function () {
    panel.hidden = true;
  });

  colSel.addEventListener('change', check);
  fnSel.addEventListener('change', check);
  winInp.addEventListener('input', check);
  orderSel.addEventListener('change', check);
  aliasInp.addEventListener('input', function () { aliasTouched = true; check(); });

  form.addEventListener('submit', function () {
    Array.from(form.querySelectorAll('[data-cross-row-dyn]')).forEach(function (i) { i.remove(); });

    var m    = fnMeta();
    var spec = colSel.value + ':' + fnSel.value + ':' + aliasInp.value;
    if (m.arg) spec += ':' + parseInt(winInp.value, 10);
    addHidden('cs', spec);

    if (orderSel.value) {
      addHidden('order', orderSel.value + (dirSel.value === 'desc' ? ':desc' : ''));
    }

    // "The whole table" is the absence of a partition, not an empty one, and a
    // disabled control submits nothing, so by= stays off the URL.
    bySel.disabled = !bySel.value;
  });
}());
