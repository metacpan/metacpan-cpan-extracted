// A button in a note that names a toolbar panel opens it, as its toolbar button does.
document.querySelectorAll('button[data-open]').forEach(function (b) {
  b.addEventListener('click', function () {
    var target = document.getElementById(b.getAttribute('data-open'));
    if (target) { target.click(); target.scrollIntoView({ block: 'nearest' }); }
  });
});
