// ---------------------------------------------------------------------------
// Delta panel -- keep only the rows where two columns differ.  It adds
// one filter, f=<first>:differ:<second>, to this view's own link, so the table,
// charts, export and print all see the same rows.
// ---------------------------------------------------------------------------
(function () {
  var btnOpen = document.getElementById('btn-delta');
  var panel   = document.getElementById('delta-panel');
  if (!btnOpen || !panel) return;

  var btnCancel = document.getElementById('btn-cancel-delta');
  var btnDo     = document.getElementById('btn-do-delta');
  var selA      = document.getElementById('delta-a-sel');
  var selB      = document.getElementById('delta-b-sel');

  // Two different columns are needed: a column never differs from itself.
  function check() {
    btnDo.disabled = !(selA.value && selB.value && selA.value !== selB.value);
  }
  selA.addEventListener('change', check);
  selB.addEventListener('change', check);

  // Both menus get one width: that of the longest column name.  A select
  // with width auto is as wide as its longest option, so it is measured once
  // the panel is showing, and the wider of the two is given to both.
  function sameWidth() {
    selA.style.width = selB.style.width = 'auto';
    var w = Math.max(selA.offsetWidth, selB.offsetWidth);
    selA.style.width = selB.style.width = w + 'px';
  }

  btnOpen.addEventListener('click', function () {
    biClosePanels(panel);
    panel.hidden    = false;
    btnOpen.disabled = true;
    sameWidth();
    check();
  });

  btnCancel.addEventListener('click', function () {
    panel.hidden     = true;
    btnOpen.disabled = false;
    selA.value = '';
    selB.value = '';
    check();
  });

  btnDo.addEventListener('click', function () {
    if (btnDo.disabled) return;
    var u = new URL(location.href);
    u.searchParams.append('f', selA.value + ':differ:' + selB.value);
    // The rows change, so the old page number may not exist any more.
    u.searchParams.delete('page');
    location.href = u.toString();
  });
}());
